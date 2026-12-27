import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/material.dart';

import 'package:clock/clock.dart' as time;
import 'package:logging/logging.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/screens/video_player/components/casting_placeholder.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/cast/awake_timer.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/receiver_start_watch.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';
import 'package:chudder/wrappers/players/remote_follow.dart';

final _log = Logger('Cast.jellyfin');

/// Drives the **Jellyfin Cast receiver** (app id `F007D354` or another the
/// server lists) over its custom protocol — the receiver fetches and plays the
/// item itself, so we only hand it credentials + the item. All receiver-control
/// logic lives here; the native, desktop and web senders subclass this and
/// provide only a [CastMessageTransport] (plus, on mobile, a few
/// platform-specific timing overrides).
abstract class JellyfinReceiverPlayer extends BasePlayer implements ServerItemPlayer, BringsPictureBack {
  JellyfinReceiverPlayer(this.transport, this.context, this.deviceName, {required this.onSessionEnded}) {
    _itemStub = context.itemStub;
    _mediaSourceId = context.mediaSourceId;
    _audioStreamIndex = context.audioStreamIndex;
    _subtitleStreamIndex = context.subtitleStreamIndex;
    _chosenSubtitle = context.subtitleStreamIndex;
    _image = context.image;
    _maxBitrate = context.maxBitrate;
    _subtitleAppearance = context.subtitleAppearance;
    _upcoming = context.upcoming;
  }

  @protected
  final CastMessageTransport transport;
  @protected
  final JellyfinCastContext context;

  /// Called when the receiver session ends out from under us — the device was
  /// turned off, another sender took it over, or the transport reports an
  /// explicit end. Lets the app restore local playback. Fired at most once.
  final void Function() onSessionEnded;

  /// Called when the receiver moves to another item by itself — the next in
  /// its queue after one ended, or a skip with the TV's remote — so the app
  /// can show what is really playing. The app answers by pointing the player
  /// at the new item ([updateItem]).
  @override
  Future<void> Function(String itemId)? onReceiverChangedItem;

  @override
  final reportedTracks = ReportedTracks();

  /// Told after each PlayNow goes out: the cast provider asks the server, once,
  /// how the receiver is being served.
  VoidCallback? onItemSent;

  @override
  final String deviceName;

  // The receiver registers its own server session and reports start/progress/
  // stop itself; the phone must stay quiet to avoid a duplicate session.
  @override
  bool get reportsOwnProgress => true;

  // The receiver fetches from the server itself, so it plays on without us.
  @override
  bool get canLeavePlaying => true;

  // The receiver asks the server for its own stream.
  @override
  bool? get transcoding => null;

  final StreamController<PlayerState> _stateController = StreamController.broadcast();
  @protected
  final List<StreamSubscription> subs = [];

  /// Set once the receiver shows any sign of life, so the PlayNow retry loop
  /// stops (a live receiver restarts playback on every duplicate PlayNow).
  @protected
  bool acknowledged = false;

  Map<String, dynamic>? _playNowOptions;
  Timer? _playNowTimer;

  /// How long the item runs, from the app: the receiver gives no length for a
  /// stream the server converts.
  Duration? Function()? knownDuration;

  /// From [loadVideo] until the receiver reports the item itself. What it
  /// sends before that says nothing about this item: taking the PlayNow, it
  /// answers with a `volumechange` whose play state is empty - position zero,
  /// not paused - and read as a report, that started the clock here on an
  /// item the television had not begun, and might never begin.
  bool _awaitingStart = false;

  /// Set when a PlayNow goes out with subtitles off. The TV's Cast player
  /// switches on a subtitle track by itself when one matches its language,
  /// and the receiver's load never turns it back off for -1 (only for "no
  /// index", which the server would answer with its own pick). Its
  /// SetSubtitleStreamIndex -1 does clear every text track, so that is sent
  /// once the item has started.
  bool _clearSubtitlesOnStart = false;
  Timer? _clearSubtitlesTimer;

  /// The item the receiver moved on to by itself, whose tracks it picked by
  /// itself too: the file's flagged defaults, so a release that flags its
  /// audio-description track got that, while the app showed the track it
  /// would have chosen. See [checkReceiverTracks].
  String? _trackCheckItem;
  int? _wantedAudio;
  int? _wantedSubtitle;

  /// What the receiver last said it plays, and for which item.
  String? _reportedTracksItem;
  int? _reportedAudio;
  int? _reportedSubtitle;

  /// Gives up on a receiver that loads the item and never starts it.
  Timer? _startWatchdog;

  @visibleForTesting
  Duration get startDeadline => _starts.deadline;
  @visibleForTesting
  set startDeadline(Duration value) => _starts.deadline = value;

  /// From each PlayNow until something shows that it took hold.
  late final _starts = ReceiverStartWatch(
    ask: _askAgain,
    giveUp: _startTimedOut,
    serverAnswers: () => serverAnswers?.call(),
    linkDown: () => _linkSuspended,
  );

  /// Whether the server answers this app, which can be on another network than
  /// the television. Set by the cast provider.
  Future<bool> Function()? serverAnswers;

  bool _askAgain() {
    // A receiver that has not answered yet has a schedule of its own.
    if (_closed || _playNowOptions == null || (!acknowledged && (_playNowTimer?.isActive ?? false))) return false;
    _log.info('"$deviceName" has not started the item - asking again');
    _playNowOptions = {...?_playNowOptions, 'startPositionTicks': lastState.position.inMilliseconds * 10000};
    _sentTwice = true;
    expectReceiverStop();
    unawaited(sendCommand('PlayNow', _playNowOptions!));
    return true;
  }

  /// The last PlayNow got the receiver to load the item.
  void _tookHold() {
    if (!_starts.isActive) return;
    _starts.stop();
    if (!_awaitingStart) return;
    _startWatchdog?.cancel();
    _startWatchdog = Timer(startDeadline, _startTimedOut);
  }

  /// Something went wrong with the item at [at]. With the server away it waits
  /// for that and goes on there; [otherwise] is for all else.
  Future<void> _unlessServerAway(Duration at, void Function() otherwise) async {
    if (serverAnswers?.call() case final asked?) {
      final before = _restarts;
      final answers = await asked;
      if (_closed || _sessionEnded || _playNowOptions == null || before != _restarts) return;
      if (!answers && _starts.reached) {
        _log.info('The server is away - going on from ${at.inSeconds}s once it is back');
        return _sendItem(_wantsPlay, at, whenBack: true);
      }
    }
    otherwise();
  }

  Duration get _goesOnAt => _startingAt ?? (_itemPlayed ? lastState.position : _sentTo);

  // The receiver's last reported position, run on between its reports (see
  // [RemotePositionClock]). Session loss is detected by each transport's
  // authoritative signal (Cast SDK session events / socket close /
  // SESSION_ENDED) — there is deliberately no message-staleness watchdog,
  // matching the official clients.
  late final _position = RemotePositionClock((position) {
    final total = lastState.duration;
    // It runs on while nothing is heard, but not past the end.
    final over = total > Duration.zero && position > total;
    lastState = lastState.update(position: over ? total : position);
    _stateController.add(lastState);
    if (over) _watchEnd();
  });

  // Where the item just sent is meant to start. A receiver loading it reports
  // the very start (0:00) before it has seeked there; taken at its word, the
  // app showed 0:00 and the next track change restarted the episode from the
  // beginning. Held until the receiver reaches it, or [startHoldLimit] after
  // its first report short of it (then it really is elsewhere).
  Duration? _startingAt;
  DateTime? _startHeldSince;

  @visibleForTesting
  Duration startHoldLimit = const Duration(seconds: 20);
  bool _sessionEnded = false;
  bool _completedSignaled = false;

  /// Set once [close] has run; everything after is a no-op.
  bool _closed = false;

  /// Until this instant, a receiver `playbackstop` is one we caused (a
  /// teardown, or the Stop half of a track/quality restart) rather than a
  /// natural end or an external takeover.
  ///
  /// A deadline rather than a bool: a progress report generated before the
  /// receiver processed our Stop must not clear the expectation early — that
  /// race made a mere track switch look like an external stop — and an
  /// expectation that never cleared would swallow the next item's real finish.
  DateTime? _expectStopUntil;

  /// Until this instant, a `playbackstop` answers our `Identify`. The receiver
  /// replies to Identify during playback with its full state under that very
  /// message type — the same type as a real stop, with the same body — so only
  /// the timing tells them apart. Read as a stop, the reply to the Identify
  /// sent whenever the app came back to the foreground ended the whole cast.
  DateTime? _identifyReplyUntil;

  /// Completed by the receiver confirming a stop: its `playbackstop`, or (on
  /// mobile) an idle media status.
  Completer<void>? _stopWaiter;

  /// Opens the stop-expectation window; call just before issuing a Stop the
  /// receiver will confirm with a `playbackstop`.
  @protected
  void expectReceiverStop() => _expectStopUntil = time.clock.now().add(const Duration(seconds: 12));

  bool get _stopExpected {
    final until = _expectStopUntil;
    return until != null && time.clock.now().isBefore(until);
  }

  bool get _awaitingIdentifyReply {
    final until = _identifyReplyUntil;
    return until != null && time.clock.now().isBefore(until);
  }

  /// Ends the window for our own stop early, as if its seconds had passed.
  @visibleForTesting
  void debugExpireStopWindow() => _expectStopUntil = null;

  /// How long a new stream gets to start after a stop that came too late to
  /// be told apart from someone stopping the television.
  @visibleForTesting
  Duration lateStopWait = const Duration(seconds: 20);

  /// How long the device may take to say why it stopped.
  @visibleForTesting
  Duration stopReasonWait = const Duration(milliseconds: 1500);

  /// Ends the Identify-reply window early, as if its seconds had passed.
  @visibleForTesting
  void debugExpireIdentifyWindow() => _identifyReplyUntil = null;

  // Item/tracks currently playing — seeded from the connect-time context,
  // updated when media changes mid-cast.
  late Map<String, dynamic> _itemStub;
  String? _mediaSourceId;
  int? _audioStreamIndex;
  int? _subtitleStreamIndex;

  /// The subtitle the app asked for, -1 or null for none. Apart from
  /// [_subtitleStreamIndex], which the receiver's reports overwrite with
  /// whatever it turned on by itself - the very track the second "subtitles
  /// off" in [_clearAutoSubtitles] is there to clear, and reading it there
  /// meant that second one was never sent.
  int? _chosenSubtitle;
  ImageProvider? _image;
  int? _maxBitrate;

  /// The app's subtitle look, carried to the receiver so the TV draws them the
  /// way the phone does. Applied by the receiver whenever it turns a subtitle
  /// track on.
  Map<String, dynamic>? _subtitleAppearance;

  /// The items queued behind the current one, for the next PlayNow.
  List<Map<String, dynamic>> _upcoming = const [];

  /// The ids the receiver was last given to play, in order. It works through
  /// these by itself; empty when the receiver's list is not known (a session
  /// rejoined from an earlier run of the app).
  List<String> _receiverPlaylist = const [];

  /// Following the receiver when it moves on by itself; the items this
  /// player just moved on from are not followed back to while the receiver
  /// still reports them.
  final _follower = RemoteItemFollower();

  /// While a PlayNow is on its way, the receiver may still report whatever it
  /// played before (a TV rejoined with an earlier cast on it). Until it has
  /// reported the item just sent — or this deadline passes — other items are
  /// not something it moved on to.
  DateTime? _ignoreOtherItemsUntil;


  /// Waits for the receiver to start the next queued item after one ended.
  /// If it does not, the app carries on from its own queue.
  Timer? _advanceWatchdog;

  /// How long the receiver gets to start the next queued item.
  @visibleForTesting
  Duration advanceWait = const Duration(seconds: 20);

  String? _nowPlayingItemId;
  Completer<String>? _nowPlayingWaiter;

  /// Latest device volume the receiver reported (0–100).
  int? _volumeLevel;

  @override
  int? get remoteVolumeLevel => _volumeLevel;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => transport.volumeControl;

  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async {
    subs.add(transport.messages.listen(_onMessage));
    subs.add(transport.linkEvents.listen(_onLinkEvent));
    await onInit();
    unawaited(transport.refreshVolumeControl());
    // Handshake — a playing receiver replies with its state, an idle one
    // shows its waiting screen.
    await identify();
  }

  /// Subclass-specific init (e.g. the native media-status subscription).
  @protected
  Future<void> onInit() async {}

  /// Asks the receiver for its state. The reply to this is not a stop; see
  /// [_identifyReplyUntil].
  @protected
  Future<void> identify() async {
    _identifyReplyUntil = time.clock.now().add(const Duration(seconds: 5));
    await sendCommand('Identify', {});
  }

  void _onLinkEvent(CastLinkEvent event) {
    switch (event) {
      case CastLinkEvent.suspended:
        onConnectionSuspended();
      case CastLinkEvent.resumed:
        unawaited(onConnectionResumed());
      case CastLinkEvent.ended || CastLinkEvent.lost:
        signalSessionEnded('the transport reported the session over');
    }
  }

  @override
  Future<void> open(BuildContext context) async {}

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    // Connected without active playback (remote-control mode) — nothing to play
    // until the user starts an item (which updates the stub first).
    if (_itemStub['Id'] == null) {
      _log.info('Cast session idle — waiting for an item to play');
      return;
    }
    _itemPlayed = false;
    _sentAgain = false;
    _restartSent = false;
    await _sendItem(play, startPosition, afresh: true);
  }

  /// With [whenBack] it goes out only once the server is there.
  Future<void> _sendItem(bool play, Duration startPosition, {bool whenBack = false, bool afresh = false}) async {
    if (_startsAnew(startPosition, play: play)) return;
    // The receiver fetches the item itself; its address is not needed.
    acknowledged = false;
    _gaveUp = false;
    // New item: re-arm end-of-item detection and drop the previous item's
    // completion, so a stale flag can't re-trigger the auto-advance.
    _completedSignaled = false;
    _mediaLoading = false;
    _restarts++;
    _restarting = false;
    _sought = false;
    _seekStopTimer?.cancel();
    _want(play: play);
    _pauseOnceStarted = !play;
    _pauseSentAt = null;
    _lateStopTimer?.cancel();
    _stopReasonTimer?.cancel();
    _ignoreOtherItemsUntil = time.clock.now().add(const Duration(seconds: 30));
    _playNowOptions = _buildPlayNowOptions(startPosition);
    _position.set(startPosition);
    _syncPositionTicker(false);
    _holdStartAt(startPosition);
    lastState = lastState.update(
      buffering: true,
      playing: play,
      position: startPosition,
      duration: knownDuration?.call(),
      completed: false,
      error: false,
    );
    _stateController.add(lastState);
    _awaitingStart = true;
    _armSubtitlesOff();
    _startWatchdog?.cancel();
    _starts.stop();
    _sameItem = !afresh && !_streamPlayed;
    if (!whenBack) return beginPlayback();
    _playNowTimer?.cancel();
    acknowledged = true;
    _streamPlayed = false;
    _starts.begin(sent: false, afresh: !_sameItem);
  }

  @override
  void Function()? onBringingBack;

  /// What goes out next is for an item that is being tried already.
  bool _sameItem = false;

  final _still = LongStill();

  /// The receiver is being started anew, and the place the item goes on from
  /// then: null when it was stopped meanwhile.
  bool _startingAnew = false;
  Duration? _anewAt;

  /// Resumed while the link was down: the receiver is started anew once it is
  /// back.
  bool _anewOwed = false;

  bool get _canRestartReceiver => switch (transport) {
    final RestartsReceiver receiver => receiver.canRestart,
    _ => false,
  };

  bool get _mayBeCovered => _still.mayBeCovered && _itemStub['MediaType'] != 'Audio';

  /// Starts the receiver anew when a screensaver may have covered it, and
  /// hands it the item from [at] with whatever is picked by then. Returns
  /// whether it does, or did already: nothing else is to be sent then.
  bool _startsAnew(Duration at, {bool? play}) {
    final starts = !_startingAnew && _mayBeCovered && _canRestartReceiver;
    if (!starts && !_startingAnew) return false;
    if (play != null) _want(play: play);
    _anewAt = at;
    _completedSignaled = false;
    _position.set(at);
    _holdStartAt(at);
    _syncPositionTicker(false);
    lastState = lastState.update(
      buffering: true,
      playing: _wantsPlay,
      completed: false,
      error: false,
      position: at,
      duration: knownDuration?.call(),
    );
    _stateController.add(lastState);
    if (starts) unawaited(_startAnew());
    return true;
  }

  Future<void> _startAnew() async {
    _log.info('It stood still for long - starting the receiver on "$deviceName" anew');
    _startingAnew = true;
    onBringingBack?.call();
    _anewOwed = false;
    _restarts++;
    _restarting = false;
    _awaitingStart = false;
    _starts.stop();
    for (final timer in [
      _playNowTimer,
      _startWatchdog,
      _mediaPoll,
      _clearSubtitlesTimer,
      _advanceWatchdog,
      _lateStopTimer,
      _stopReasonTimer,
      _seekStopTimer,
      _endTimer,
      _resumeWatchdog,
    ]) {
      timer?.cancel();
    }
    // The server hears that it stopped only from the receiver itself.
    if (_playNowOptions != null) await _stopAndWait(const Duration(seconds: 2));
    final back = !_closed && await (transport as RestartsReceiver).restartReceiver();
    _startingAnew = false;
    _still.moves();
    final at = _anewAt;
    if (!back || _closed || _sessionEnded || at == null) return;
    _forgetMedia();
    receiverStartedAnew();
    _linkSuspended = false;
    await identify();
    await _sendItem(_wantsPlay, at);
  }

  /// For subclasses that keep what they know of the receiver.
  @protected
  void receiverStartedAnew() {}

  /// A track or quality change is on its way: the item has been asked for again
  /// and does not play yet.
  bool _restarting = false;

  /// Tells an earlier restart, still waiting for the receiver to stop, that a
  /// later one has taken its place.
  int _restarts = 0;

  /// The item was paused when it was asked for again, or paused since: the
  /// receiver starts every item playing, so it is told once it does.
  bool _pauseOnceStarted = false;
  DateTime? _pauseSentAt;

  /// Play or pause as last asked for, here or with the television's remote.
  /// The state alone does not say: a stop between two streams is no pause.
  bool _wantsPlay = true;
  DateTime? _commandedAt;

  void _want({required bool play}) {
    _wantsPlay = play;
    _commandedAt = time.clock.now();
    _still.commanded();
  }

  /// The PlayNow of a restart has gone out.
  bool _restartSent = false;

  /// When the last PlayNow went out, until its stream is said to start: a stop
  /// meanwhile can be that of what was on before.
  DateTime? _playNowAt;
  DateTime? _itemSentAt;

  /// The last PlayNow was one more for a receiver that had not answered.
  bool _sentTwice = false;

  Timer? _lateStopTimer;
  Timer? _stopReasonTimer;

  /// The stop to expect is that of a seek.
  bool _sought = false;
  DateTime? _seekedAt;
  Timer? _seekStopTimer;

  /// Whether a stop may still be that of the stream being replaced.
  bool get _changingStream {
    final sent = _playNowAt;
    final asked = _itemSentAt;
    return _restarting ||
        _startingAt != null ||
        // Sent twice to a receiver slow to answer, it drops the first of the two.
        (_sentTwice && asked != null && !_streamPlayed && time.clock.now().difference(asked) < const Duration(seconds: 20)) ||
        (sent != null && !_reachedEnd() && time.clock.now().difference(sent) < const Duration(seconds: 10));
  }

  /// A stop now can be that of the stream before the last change.
  bool get _justChanged {
    final changed = _changedAt;
    return changed != null && !_reachedEnd() && time.clock.now().difference(changed) < const Duration(seconds: 10);
  }

  void _restartStarted() {
    _restarting = false;
  }

  /// What the receiver last said is in its stream. Its own commands go by that,
  /// not by what the app wants.
  String? _session;
  String? _streamItem;
  bool _streamOn = false;
  int? _streamAudio;
  int _streamSubtitle = -1;

  /// The change the receiver is making by itself, see [_changeStream].
  _StreamChange? _change;

  _StreamChange? get _changing =>
      _restarting && !_closed && !_sessionEnded && _change?.run == _restarts ? _change : null;

  /// When the last of those was done.
  DateTime? _changedAt;

  /// This receiver put its idle screen over the film for one (before 1.3.2).
  bool _changesBadly = false;

  /// A stop came just after a change, and where the film was in the first
  /// report after it.
  bool _stoppedAfterChange = false;
  Duration? _afterStop;

  /// Stopped here while the receiver was fetching another stream, which it then
  /// starts all the same.
  String? _stopWhenOther;

  void _noteStream(ReceiverReport report, {required bool stopped}) {
    if (stopped) {
      _streamOn = false;
      return;
    }
    final session = report.playSessionId;
    if (session == null || report.itemId == null) return;
    // It has the text tracks of a stream unless the server named no selection
    // at all, and -1 is one.
    if (session != _session) _textThere = report.subtitleStreamIndex != null;
    _session = session;
    _streamItem = report.itemId;
    _streamOn = true;
    _streamAudio = report.audioStreamIndex;
    _streamSubtitle = report.subtitleStreamIndex ?? -1;
  }

  /// It says it plays from the moment it begins to load, and takes no pause
  /// until it does: told again until it stands still.
  void _pauseIfOwed(ReceiverReport report) {
    if (!_pauseOnceStarted) return;
    if (report.playing == false) {
      _pauseOnceStarted = false;
      return;
    }
    final sent = _pauseSentAt;
    if (sent != null && time.clock.now().difference(sent) < const Duration(seconds: 2)) return;
    _pauseSentAt = time.clock.now();
    unawaited(sendCommand('Pause', {}));
  }

  /// A stop while the stream is being replaced. A server that is slow to end
  /// the old conversion sends it long after the new one was asked for, and
  /// taking it for someone stopping the television ended the cast. Only when
  /// nothing starts after it was it a real one.
  void _awaitStartAfterStop() {
    if (_lateStopTimer?.isActive ?? false) return;
    _log.info('A stop while the stream is being changed - waiting for the new one to start');
    _lateStopTimer = Timer(lateStopWait, () {
      if (_closed || _starts.mayBeAway) return;
      // Changed in its last seconds, that was all there was left to play.
      if (_reachedEnd(within: const Duration(seconds: 5))) return _signalCompleted();
      signalSessionEnded('nothing started after the receiver stopped');
    });
  }

  /// The receiver says that it stopped before the device says why: a stream that
  /// broke or was refused looks like someone stopping the television until then.
  void _awaitReasonOfStop() {
    if (_stopReasonTimer?.isActive ?? false) return;
    _stopReasonTimer = Timer(stopReasonWait, () {
      if (!_closed) signalSessionEnded('receiver stopped playback before the end');
    });
  }

  /// The device cannot play what the receiver has the server make of the item,
  /// which begins or goes on at the given place. Unset, that is an error here.
  void Function(Duration at)? onCannotPlay;

  /// The item last sent has played for some seconds, so the device can.
  bool _itemPlayed = false;

  /// It broke off and was sent once more; not again until it has played for a
  /// while.
  bool _sentAgain = false;

  /// It will not play here: what the receiver goes on saying of it, that it
  /// plays among other things, is not so.
  bool _gaveUp = false;

  /// The load last told of, the one there was when the item was sent, and the
  /// one that broke. An error stays the answer until the next load. Each
  /// receiver counts from one: see [_forgetMedia].
  int? _mediaSession;
  int? _mediaBefore;
  int? _mediaBroken;

  /// The device has been at the item since it was sent, where loads carry no
  /// number.
  bool _mediaSeen = false;
  Timer? _mediaPoll;

  /// Another receiver answers now, and the numbers of the last one say nothing.
  void _forgetMedia() {
    _mediaSession = null;
    _mediaBefore = null;
    _mediaBroken = null;
    _mediaSeen = false;
  }

  /// The stream last sent has played for some seconds.
  bool _streamPlayed = false;

  /// Asks after the media, often until the stream plays and now and then after
  /// that: its error is told once, and that can get lost.
  void _pollMedia() {
    _mediaPoll?.cancel();
    final link = transport;
    if (link is! AsksMediaStatus) return;
    _mediaPoll = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (_closed || _gaveUp || _playNowOptions == null) return timer.cancel();
      if (_linkSuspended || (_streamPlayed && timer.tick % 5 != 0)) return;
      unawaited((link as AsksMediaStatus).askMediaStatus());
    });
  }

  /// Takes in what the Cast media session says: its [state], the number of the
  /// load where that is told, and whether it [broke] off with an error.
  @protected
  void noteMedia(String state, {int? session, bool broke = false}) {
    if (_gaveUp && state == 'PLAYING') _gaveUp = false;
    // They only go up, unless the receiver began anew without our doing.
    if (session != null && session < (_mediaSession ?? session)) _forgetMedia();
    _mediaSession = session ?? _mediaSession;
    if (!broke) {
      if (state != 'IDLE') {
        // It goes again, so the next error is a new one.
        if (session == _mediaBroken) _mediaBroken = null;
        _mediaSeen = true;
        final began = session == null ? state == 'LOADING' || state == 'BUFFERING' : session != _mediaBefore;
        if (began) _change?.began = true;
        if (session == null || session != _mediaBefore) _tookHold();
      }
      return;
    }
    final ours = session == null ? _mediaSeen : session != _mediaBefore && session != _mediaBroken;
    _mediaBroken = session ?? _mediaBroken;
    if (!ours) return;
    _mediaSeen = false;
    _mediaBroke();
  }

  void _mediaBroke() {
    // The stream being replaced, or nothing that is still wanted.
    if (_closed || _sessionEnded || _completedSignaled || _gaveUp || _playNowOptions == null) return;
    _stopReasonTimer?.cancel();
    if (_changing != null) {
      // The next one is the one more try it gets.
      _sentAgain = true;
      return _changeFailed('the new stream broke off');
    }
    if (_restarting && !_restartSent) return confirmReceiverStopped();
    if (_itemPlayed && _reachedEnd(within: const Duration(seconds: 5))) return _signalCompleted();
    if (_still.silentForLong) return signalSessionEnded('it broke off long before this phone woke');
    final at = _goesOnAt;
    if (_onceMore(at)) return;
    unawaited(_unlessServerAway(at, () => _cannotPlay(at)));
  }

  /// Sends an item that did play out again from [at]; false when that was only
  /// just done.
  bool _onceMore(Duration at) {
    if ((!_itemPlayed && !_restartSent) || _sentAgain) return false;
    _log.warning('"$deviceName" broke off with an error - once more from ${at.inSeconds}s');
    _sentAgain = true;
    unawaited(_sendItem(_wantsPlay, at));
    return true;
  }

  void _cannotPlay(Duration at) {
    _log.warning('"$deviceName" cannot play what the server makes of this for Jellyfin\'s receiver');
    _gaveUp = true;
    _starts.stop();
    _awaitingStart = false;
    _restarting = false;
    _startWatchdog?.cancel();
    _playNowTimer?.cancel();
    _lateStopTimer?.cancel();
    _stopReasonTimer?.cancel();
    _seekStopTimer?.cancel();
    _endTimer?.cancel();
    _position.set(at);
    _syncPositionTicker(false);
    final handled = onCannotPlay;
    lastState = handled == null
        ? lastState.update(buffering: false, playing: false, error: true, position: at)
        : lastState.update(buffering: true, position: at);
    _stateController.add(lastState);
    handled?.call(at);
  }

  /// The item was given up on without a word from the receiver.
  bool _neverArrived = false;

  void _startTimedOut() {
    if (_closed || (!_awaitingStart && !_restarting)) return;
    _awaitingStart = false;
    _restarting = false;
    _neverArrived = !acknowledged;
    _playNowTimer?.cancel();
    _log.warning('"$deviceName" took the item and never started it - it may not be able to reach the server');
    lastState = lastState.update(buffering: false, playing: false, error: true);
    _stateController.add(lastState);
    _syncPositionTicker(false);
  }

  /// How to deliver the first PlayNow. Default retries until acknowledged; the
  /// native player overrides to stop a live (rejoined) receiver first.
  @protected
  Future<void> beginPlayback() async => startPlayNowAttempts();

  @protected
  Map<String, dynamic>? get playNowOptions => _playNowOptions;

  /// Sends PlayNow, retrying on a wide schedule until the receiver acknowledges
  /// (its web app registers its listener a beat after connect, so the first
  /// sends can be silently dropped). Retries are spaced wide because a landed
  /// PlayNow's first ack only arrives after the receiver's PlaybackInfo
  /// round-trip — retrying inside that window stacks duplicate loads.
  @protected
  void startPlayNowAttempts() {
    _playNowTimer?.cancel();
    const retryDelays = [Duration(seconds: 5), Duration(seconds: 12), Duration(seconds: 18)];
    var attempts = 0;
    _sentTwice = false;

    Future<void> attempt() async {
      final options = _playNowOptions;
      if (acknowledged || options == null) return;
      _sentTwice = ++attempts > 1;
      _log.info('PlayNow → "$deviceName" (attempt $attempts, item ${_itemStub['Id']})');
      await sendCommand('PlayNow', options);
    }

    void scheduleNext(int index) {
      if (index >= retryDelays.length) return;
      _playNowTimer = Timer(retryDelays[index], () {
        if (acknowledged) return;
        if (index == retryDelays.length - 1) {
          _log.warning('Receiver still silent — final PlayNow attempt');
        }
        attempt();
        scheduleNext(index + 1);
      });
    }

    attempt();
    scheduleNext(0);
  }

  /// Marks the receiver acknowledged (stops the retry loop). Idempotent; the
  /// native player overrides to also flag the receiver as live.
  @protected
  void markAcknowledged(String via) {
    if (acknowledged) return;
    acknowledged = true;
    _playNowTimer?.cancel();
    _log.info('Receiver acknowledged ($via) — playback handed off');
  }

  @override
  Future<void> play() async {
    // Nothing is on the receiver after an error, so there is nothing to resume:
    // from where it was, afresh.
    if (lastState.error && _itemStub['Id'] != null) {
      return loadVideo('', true, startPosition: lastState.position);
    }
    if (_startsAnew(_startingAt ?? lastState.position, play: true)) return;
    if (_mayBeCovered && transport is RestartsReceiver) _anewOwed = true;
    _want(play: true);
    _pauseOnceStarted = false;
    // Optimistic; the receiver confirms via playstatechange.
    _position.set(lastState.position);
    lastState = lastState.update(playing: true);
    _stateController.add(lastState);
    _syncPositionTicker(!_awaitingStart && !_restarting && _startingAt == null);
    await sendCommand('Unpause', {});
  }

  @override
  Future<void> pause() async {
    if (_startingAnew) {
      _want(play: false);
      lastState = lastState.update(playing: false);
      _stateController.add(lastState);
      return;
    }
    // One that still loads does not take a pause; it gets it again then.
    _want(play: false);
    _pauseOnceStarted = true;
    _pauseSentAt = _restarting || _awaitingStart || _startingAt != null ? null : time.clock.now();
    _position.set(lastState.position);
    lastState = lastState.update(playing: false);
    _stateController.add(lastState);
    _syncPositionTicker(false);
    await sendCommand('Pause', {});
  }

  @override
  Future<void> playOrPause() async => lastState.playing ? pause() : play();

  /// Stops what the receiver is playing but stays connected (the app's stop
  /// button while casting). Ending the session is [dispose] / [leave].
  @override
  Future<void> stop() async {
    _anewAt = null;
    _anewOwed = false;
    _still.stops();
    _playNowTimer?.cancel();
    _startWatchdog?.cancel();
    _starts.stop();
    _awaitingStart = false;
    _position.stop();
    _stopWhenOther = _changing?.loaded == false ? _session : null;
    _playNowOptions = null;
    _sought = false;
    _seekStopTimer?.cancel();
    _endTimer?.cancel();
    _restarts++;
    _restarting = false;
    _lateStopTimer?.cancel();
    _stopReasonTimer?.cancel();
    // We are tearing down — the resulting playbackstop is ours, not an
    // end-of-item.
    expectReceiverStop();
    await sendCommand('Stop', {});
  }

  @override
  Future<void> seek(Duration position) async {
    if (_playNowOptions != null && _startsAnew(position)) return;
    // A seek restarts the stream on the receiver (transcodes begin again at the
    // new position), and it reports the old one stopped. That stop is ours.
    // And like any start it plays, with whatever subtitle the television likes.
    _pauseOnceStarted = !_wantsPlay;
    _pauseSentAt = null;
    // The stream being made begins where the receiver was: from there it goes
    // on to this place, once it plays.
    if (_changing case final change?) {
      change
        ..goTo = position
        ..sought = false;
      _noteOptions(position);
      _position.set(position);
      _holdStartAt(position);
      lastState = lastState.update(position: position);
      _stateController.add(lastState);
      return;
    }
    // Between the stop and the start of another stream: that one goes there.
    if (_restarting && !_restartSent) {
      _playNowOptions = {...?_playNowOptions, 'startPositionTicks': position.inMilliseconds * 10000};
      _position.set(position);
      _holdStartAt(position);
      lastState = lastState.update(position: position);
      _stateController.add(lastState);
      return;
    }
    if (!_awaitingStart) _clearSubtitlesOnStart = (_chosenSubtitle ?? -1) == -1;
    expectReceiverStop();
    _sought = true;
    _seekedAt = time.clock.now();
    await sendCommand('Seek', {'position': position.inSeconds});
    _position.set(position);
    _syncPositionTicker(false);
    _holdStartAt(position);
    lastState = lastState.update(position: position);
    _stateController.add(lastState);
  }

  Map<String, dynamic> _buildPlayNowOptions(Duration startPosition) {
    final options = buildPlayNowOptions(
      itemStub: _itemStub,
      startPosition: startPosition,
      upcoming: _upcoming,
      mediaSourceId: _mediaSourceId,
      audioStreamIndex: _audioStreamIndex,
      subtitleStreamIndex: _subtitleStreamIndex,
    );
    _rememberTracks();
    _receiverPlaylist = [for (final item in options['items'] as List) (item as Map)['Id'] as String];
    _follower.queueChanged = false;
    return options;
  }

  @override
  Future<void> Function()? onQueueOutdated;

  @override
  void updateUpcoming(List<Map<String, dynamic>> upcoming) {
    List<Object?> ids(List<Map<String, dynamic>> items) => [for (final item in items) item['Id']];
    if (listEquals(ids(upcoming), ids(_upcoming))) return;
    _upcoming = upcoming;
    _follower.queueChanged = true;
  }

  /// The next stream plays, and the server may still be converting for the one
  /// of this play session: the receiver only ends that when it stops.
  void Function(String session)? onStreamReplaced;

  /// The subtitle tracks of what plays, as the app lists them now.
  List<SubStreamModel>? Function()? subtitleTracks;

  /// That list as it was when the item went out. The receiver keeps the
  /// tracks of that moment, by number: a subtitle downloaded since moves the
  /// numbers up, and the receiver would show another one than was picked.
  List<SubStreamModel>? _sentTracks;

  /// Whether the text tracks are known to be in the receiver: it says that a
  /// track is on even when it has none by that number.
  bool _textThere = false;

  void _rememberTracks() {
    _sentTracks = [...?subtitleTracks?.call()];
    _textThere = _besidePicture(_sentTracks, _subtitleStreamIndex);
  }

  /// Whether the receiver shows track [index] of [tracks] beside the picture.
  /// It takes VTT and nothing else, which the server makes of plain text; a
  /// styled or a picture subtitle it draws into the picture.
  static bool _besidePicture(List<SubStreamModel>? tracks, int? index) =>
      index != null &&
      index >= 0 &&
      (tracks?.any((track) =>
              track.index == index &&
              const {'srt', 'subrip', 'mov_text', 'vtt', 'webvtt'}.contains(track.codec.toLowerCase())) ??
          false);

  /// Whether the receiver can go to [wanted] while the film plays on: from a
  /// text subtitle beside the picture (or none) to another, or to none. One
  /// drawn into the picture only leaves it with another stream.
  bool _switchesInPlace(SubStreamModel wanted) {
    if (_awaitingStart || _restarting || _startingAt != null || _trackCheckItem != null) return false;
    final shown = _subtitleStreamIndex ?? -1;
    if (wanted.index == -1) return _besidePicture(_sentTracks ?? subtitleTracks?.call(), shown);
    if (!_textThere || (shown != -1 && !_besidePicture(_sentTracks, shown))) return false;
    return _besidePicture(_sentTracks, wanted.index) && _sameTracks;
  }

  bool get _sameTracks {
    String told(SubStreamModel track) => '${track.index} ${track.codec} ${track.language} ${track.title}';
    return listEquals(_sentTracks?.map(told).toList(), [...?subtitleTracks?.call()?.map(told)]);
  }

  /// Whether the receiver has track [index] drawn into the picture; null when
  /// the track is not known.
  bool? _drawnIn(int index) {
    if (index == -1) return false;
    final tracks = _sentTracks ?? subtitleTracks?.call();
    if (!(tracks?.any((track) => track.index == index) ?? false)) return null;
    return !_besidePicture(tracks, index);
  }

  Future<void> _switchTextSubtitle(int index) async {
    _clearSubtitlesTimer?.cancel();
    if (index == -1) return _clearAutoSubtitles();
    _log.info('Showing subtitle $index without a restart');
    await sendCommand('SetSubtitleStreamIndex', {'index': index});
  }

  /// Changes what is in the stream while the film stays on: the receiver's own
  /// commands have it ask for another stream and put that in place of the
  /// running one, without its idle screen in between. Those before 1.3.2 did
  /// show that; one that does, or that does not come with the stream, gets the
  /// item anew instead ([_restartAtCurrentPosition]).
  Future<void> _changeStream(String reason) async {
    if (_completedSignaled) return;
    // Goes into the stream after the one being made: see [_streamRuns].
    if (_changing != null) return _noteOptions(lastState.position);
    if (_startsAnew(_startingAt ?? lastState.position)) return;
    if (!_canChangeStream) return _restartAtCurrentPosition(reason);
    final at = lastState.position;
    final seekedAt = _seekedAt;
    final seeking = _startingAt != null ||
        (seekedAt != null && time.clock.now().difference(seekedAt) < const Duration(seconds: 6));
    _restarts++;
    _pauseOnceStarted = !_wantsPlay;
    _pauseSentAt = null;
    _sought = false;
    _seekStopTimer?.cancel();
    _lateStopTimer?.cancel();
    _restarting = true;
    _sameItem = false;
    _starts.stop();
    // Off is said again once the new stream is there: said to one with a
    // subtitle drawn in, it would ask for yet another.
    _clearSubtitlesTimer?.cancel();
    _clearSubtitlesOnStart = false;
    _noteOptions(at);
    _sentTracks ??= [...?subtitleTracks?.call()];
    _change?.timer?.cancel();
    final change = _change = _StreamChange(_restarts, goTo: seeking ? at : null);
    change.timer = Timer.periodic(const Duration(seconds: 1), (_) => _changeTick(change));
    _log.info('Changing the stream on "$deviceName" ($reason, at ${at.inSeconds}s)');
    await _nextStream(change);
  }

  bool get _canChangeStream =>
      !_changesBadly &&
      !_awaitingStart &&
      !_restarting &&
      !_linkSuspended &&
      !lastState.error &&
      _streamOn &&
      _streamItem == _itemStub['Id'] &&
      _streamAudio != null &&
      !_reachedEnd(within: const Duration(seconds: 15)) &&
      // A subtitle downloaded since moved the numbers.
      (_sentTracks == null || _sameTracks) &&
      _drawnIn(_streamSubtitle) != null &&
      _drawnIn(_subtitleStreamIndex ?? -1) != null;

  /// What a PlayNow would carry now, for when one is needed after all. What the
  /// receiver was given stays what it is.
  void _noteOptions(Duration at) {
    final (playlist, tracks, text, queue) = (_receiverPlaylist, _sentTracks, _textThere, _follower.queueChanged);
    _playNowOptions = _buildPlayNowOptions(at);
    _receiverPlaylist = playlist;
    _follower.queueChanged = queue;
    _sentTracks = tracks;
    _textThere = text;
  }

  /// Has the receiver ask for a stream with what is wanted now.
  Future<void> _nextStream(_StreamChange change) async {
    final audio = _audioStreamIndex ?? _streamAudio;
    final subtitle = _subtitleStreamIndex ?? -1;
    final drawn = _drawnIn(_streamSubtitle);
    final draw = _drawnIn(subtitle);
    if (drawn == null || draw == null || audio == null) return _changeFailed('a track it does not know');
    final other = subtitle != _streamSubtitle;
    // Its command for a subtitle makes a new stream only for these. From one
    // drawn in to another subtitle it merely takes note of the number, and the
    // command for the sound then has the stream made with that.
    final alone = other && (drawn ? subtitle == -1 : draw);
    change
      ..session = _session
      ..loaded = false
      ..began = false
      ..waited = 0
      ..audio = alone ? _streamAudio ?? audio : audio
      ..subtitle = subtitle
      ..maxBitrate = _maxBitrate;
    _restartSent = false;
    _sentTwice = false;
    _streamPlayed = false;
    _mediaBefore = _mediaSession;
    _mediaSeen = false;
    _syncPositionTicker(false);
    _position.set(lastState.position);
    _holdStartAt(lastState.position);
    lastState = lastState.update(buffering: true);
    _stateController.add(lastState);
    _pollMedia();
    if (other) await sendCommand('SetSubtitleStreamIndex', {'index': subtitle});
    if (!alone && identical(change, _changing)) await sendCommand('SetAudioStreamIndex', {'index': audio});
  }

  void _changeTick(_StreamChange change) {
    if (!identical(change, _changing)) return change.timer?.cancel();
    // Coming back, the link has the item sent anew.
    if (_linkSuspended) return;
    if (++change.waited < (!change.stopped && (change.loaded || change.began) ? 45 : 20)) return;
    if (change.stopped) return signalSessionEnded('stopped while the stream was being changed');
    _changeFailed(change.loaded ? 'the new stream does not start' : 'no new stream came');
  }

  void _changeFailed(String why) {
    _change?.timer?.cancel();
    _change = null;
    _restarting = false;
    unawaited(_restartAtCurrentPosition('$why, so the item goes out anew'));
  }

  /// Takes in what the receiver says while it changes the stream. False when
  /// there is nothing more to it.
  bool _noteChange(_StreamChange change, ReceiverReport report, {required bool stopped}) {
    if (stopped) {
      // Someone stops the television, or it is one that says so of the new
      // stream and has its idle screen over that: known once the film plays.
      change
        ..stopped = true
        ..waited = 0
        ..covered = report.playSessionId != change.session;
      return false;
    }
    if (report.itemId != _itemStub['Id'] || report.playSessionId == null) return true;
    if (!change.loaded) {
      if (report.playSessionId == change.session) return true;
      change.loaded = _restartSent = true;
      if ((_streamAudio ?? change.audio) != change.audio || !_subtitleHolds(change.subtitle)) {
        _changeFailed('it came with other tracks');
        return false;
      }
    }
    final goTo = change.goTo;
    final position = report.position;
    if (goTo == null || position == null || !_runs(report)) return true;
    change.goTo = null;
    if ((position - goTo).abs() <= const Duration(seconds: 3)) return true;
    change.sought = true;
    _seekedAt = time.clock.now();
    unawaited(sendCommand('Seek', {'position': goTo.inSeconds}));
    return true;
  }

  /// One that still loads says that it is at the very start.
  bool _runs(ReceiverReport report) =>
      report.type == 'playbackstart' ||
      report.type == 'playstatechange' ||
      (report.position ?? Duration.zero) > Duration.zero;

  /// One the television turned on by itself is only turned off again.
  bool _subtitleHolds(int wanted) =>
      wanted == _streamSubtitle || (wanted == -1 && _drawnIn(_streamSubtitle) == false);

  /// The new stream plays. What was picked while it was being made comes next;
  /// asked for sooner, the receiver would have made it from the tracks and the
  /// place of the old one.
  void _streamRuns(_StreamChange change) {
    if (change.covered) {
      _changesBadly = true;
      return _changeFailed('its idle screen is over the film');
    }
    change.stopped = false;
    final replaced = change.session;
    if (replaced != null && _session != null && replaced != _session) onStreamReplaced?.call(replaced);
    final subtitle = _subtitleStreamIndex ?? -1;
    final sameSound = (_audioStreamIndex ?? _streamAudio) == _streamAudio && change.maxBitrate == _maxBitrate;
    final track = subtitleTracks?.call()?.where((track) => track.index == subtitle).firstOrNull;
    _restarting = false;
    final inPlace = track != null && _streamShows(track);
    if (!sameSound || (!_subtitleHolds(subtitle) && !inPlace)) {
      _restarting = true;
      if (!_sameTracks) return _changeFailed('the tracks have other numbers now');
      unawaited(_nextStream(change));
      return;
    }
    change.timer?.cancel();
    _change = null;
    _changedAt = _itemSentAt = time.clock.now();
    _stoppedAfterChange = false;
    if (subtitle == -1) {
      _clearAutoSubtitles();
    } else if (subtitle != _streamSubtitle) {
      unawaited(_switchTextSubtitle(subtitle));
    }
    onItemSent?.call();
  }

  /// Whether the stream just come can go to [wanted] as it is.
  bool _streamShows(SubStreamModel wanted) =>
      _textThere && _drawnIn(_streamSubtitle) == false && _besidePicture(_sentTracks, wanted.index) && _sameTracks;

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _audioStreamIndex ?? -1;
    _audioStreamIndex = model.index;
    reportedTracks.sent();
    await _changeStream('audio track ${model.index}');
    return model.index;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _subtitleStreamIndex ?? -1;
    final inPlace = _switchesInPlace(model);
    _subtitleStreamIndex = model.index;
    _chosenSubtitle = model.index;
    reportedTracks.sent();
    if (inPlace) {
      await _switchTextSubtitle(model.index);
    } else {
      await _changeStream('subtitle track ${model.index}');
    }
    return model.index;
  }

  @override
  void subtitlesRelisted({int? from, int? to}) {
    if (from == null || to == null) return;
    if (_subtitleStreamIndex == from) _subtitleStreamIndex = to;
    if (_chosenSubtitle == from) _chosenSubtitle = to;
  }

  /// Carries the app's subtitle look to the receiver. It takes effect the next
  /// time the receiver turns a subtitle on (every load and track switch);
  /// restyling mid-item would mean restarting the stream.
  @override
  void applySubtitleSettings(SubtitleSettingsModel settings) {
    _subtitleAppearance = receiverSubtitleAppearance(settings);
  }

  /// Caps the receiver's stream quality (bits/s; null = auto), with a new
  /// stream. Every command carries it, so the one for the sound does.
  Future<void> setMaxBitrate(int? bitrate) async {
    if (_maxBitrate == bitrate) return;
    _maxBitrate = bitrate;
    await _changeStream('quality ${bitrate == null ? 'auto' : '${(bitrate / 1000000).round()}Mbps'}');
  }

  /// Points the player at a new item: the user started different media
  /// mid-cast, or the receiver moved on and the app is catching up. The
  /// [upcoming] queue is what the next PlayNow (a track or quality change, or
  /// the next item started from here) hands the receiver to carry on with.
  @override
  void updateItem({
    required Map<String, dynamic> itemStub,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxBitrate,
    ImageProvider? image,
    List<Map<String, dynamic>> upcoming = const [],
  }) {
    if (_changing != null && _itemStub['Id'] != itemStub['Id']) _restarting = false;
    _follower.pointedAt(_itemStub['Id'], itemStub['Id']);
    _advanceWatchdog?.cancel();
    _upcoming = upcoming;
    _itemStub = itemStub;
    _mediaSourceId = mediaSourceId;
    _audioStreamIndex = audioStreamIndex;
    _subtitleStreamIndex = subtitleStreamIndex;
    _chosenSubtitle = subtitleStreamIndex;
    // Of an item the receiver began by itself nothing is known.
    _sentTracks = null;
    _textThere = false;
    _maxBitrate = maxBitrate;
    _image = image;
  }

  /// Stops the item and hands it over anew with what is wanted now. The
  /// television shows its idle screen in between.
  Future<void> _restartAtCurrentPosition(String reason) async {
    // The film is over and the next one is on its way.
    if (_completedSignaled || _startsAnew(_startingAt ?? lastState.position)) return;
    final resumeAt = lastState.position;
    final restart = ++_restarts;
    _pauseOnceStarted = !_wantsPlay && !lastState.error && !lastState.completed;
    _pauseSentAt = null;
    _sought = false;
    _restarting = true;
    _restartSent = false;
    _sameItem = false;
    _starts.stop();
    _syncPositionTicker(false);
    // This restart's Stop is ours; don't read its playbackstop as an
    // end-of-item.
    expectReceiverStop();
    _ignoreOtherItemsUntil = time.clock.now().add(const Duration(seconds: 30));
    _playNowOptions = _buildPlayNowOptions(resumeAt);
    _position.set(resumeAt);
    _holdStartAt(resumeAt);
    lastState = lastState.update(buffering: true, completed: false, error: false);
    _stateController.add(lastState);
    _log.info('Restarting on "$deviceName" ($reason, resume at ${resumeAt.inSeconds}s)');
    // Stop and let the receiver settle before PlayNow, else the old stream's
    // late stop event flips the receiver UI onto the new video.
    await stopReceiverAndWait(const Duration(seconds: 5));
    // Picked again meanwhile, or stopped: a second PlayNow would start the
    // item on top of itself.
    final options = _playNowOptions;
    if (restart != _restarts || options == null) return;
    _armSubtitlesOff();
    expectReceiverStop();
    _restartSent = true;
    await sendCommand('PlayNow', options);
  }

  /// The receiver started the current item by itself and the app has worked
  /// out the tracks it would have played it with - remembered languages, no
  /// audio description unless chosen. Once the receiver says what it plays,
  /// a difference is put right with one change; the app's track list must
  /// not say one thing while the TV plays another.
  @override
  void checkReceiverTracks() {
    _trackCheckItem = '${_itemStub['Id']}';
    _wantedAudio = _audioStreamIndex;
    _wantedSubtitle = _subtitleStreamIndex;
    _matchReceiverTracks();
  }

  void _matchReceiverTracks() {
    final item = _trackCheckItem;
    if (item == null || _closed || _reportedTracksItem != item || _itemStub['Id'] != item) return;
    _trackCheckItem = null;
    final audioWrong = _wantedAudio != null && _wantedAudio != _reportedAudio;
    final wantedSubtitle = _wantedSubtitle ?? -1;
    final reportedSubtitle = _reportedSubtitle ?? -1;
    final subtitleWrong = _wantedSubtitle != null && wantedSubtitle != reportedSubtitle;
    if (!audioWrong && !subtitleWrong) {
      // One the television turned on by itself is not in what the receiver says.
      if (_wantedSubtitle == -1) _clearAutoSubtitles();
      return;
    }
    _log.info('Receiver picked audio $_reportedAudio / subtitle $_reportedSubtitle for the item it moved on to; '
        'the app plays it with $_wantedAudio / $_wantedSubtitle');
    _audioStreamIndex = _wantedAudio ?? _audioStreamIndex;
    _subtitleStreamIndex = _wantedSubtitle ?? _subtitleStreamIndex;
    _chosenSubtitle = _subtitleStreamIndex;
    unawaited(_changeStream('tracks the receiver picked by itself'));
  }

  void _armSubtitlesOff() {
    _clearSubtitlesTimer?.cancel();
    _clearSubtitlesOnStart = _playNowOptions?['subtitleStreamIndex'] == -1;
  }

  /// The item with subtitles off has started: make the TV drop any subtitle
  /// track it turned on by itself, and once more a little later in case it
  /// picks one only after the first frames.
  void _clearAutoSubtitles() {
    _clearSubtitlesOnStart = false;
    Future<void> send() async {
      if (_closed || (_chosenSubtitle ?? -1) != -1) return;
      _log.info('Turning subtitles off on the receiver, without a restart');
      await sendCommand('SetSubtitleStreamIndex', {'index': -1});
    }

    unawaited(send());
    _clearSubtitlesTimer?.cancel();
    _clearSubtitlesTimer = Timer(const Duration(seconds: 4), () => unawaited(send()));
  }

  /// Sends Stop and waits until the receiver confirms the stream stopped, or
  /// [timeout], then gives its stop UI a moment to land before anything new is
  /// loaded on top. The resulting `playbackstop` is ours, not an end-of-item.
  @protected
  Future<void> stopReceiverAndWait(Duration timeout) async {
    if (_closed) return;
    await _stopAndWait(timeout);
    await _waitForServerStop();
  }

  /// Whether the server still lists the receiver named [deviceName] as playing
  /// something. Set by the cast provider; unset, a stop is taken at the
  /// receiver's word.
  Future<bool> Function(String deviceName)? serverStillPlaying;

  /// How long a stop may take to reach the server before the next item is
  /// sent anyway.
  @visibleForTesting
  Duration serverStopWait = const Duration(seconds: 4);

  /// The receiver tells the app it stopped before it tells the server, and
  /// puts up its idle screen only once the server has answered - which takes
  /// seconds when a transcode has to wind down. A PlayNow sent meanwhile got
  /// its idle screen on top: the next episode played behind the screensaver.
  Future<void> _waitForServerStop() async {
    final check = serverStillPlaying;
    if (check == null || _closed) return;
    final started = time.clock.now();
    var waited = false;
    try {
      while (await check(deviceName)) {
        waited = true;
        if (_closed) return;
        if (time.clock.now().difference(started) >= serverStopWait) {
          _log.info('The server still lists "$deviceName" as playing after ${serverStopWait.inSeconds}s - going on');
          return;
        }
        await Future.delayed(const Duration(milliseconds: 250));
      }
    } catch (error) {
      _log.fine('Could not ask the server whether the stop arrived: $error');
      return;
    }
    if (!waited) return;
    _log.info('The stop reached the server after ${time.clock.now().difference(started).inMilliseconds}ms');
    // Its idle screen goes up as the server's answer comes in.
    await Future.delayed(const Duration(milliseconds: 400));
  }

  Future<void> _stopAndWait(Duration timeout) async {
    // Armed before the Stop goes out: a quick confirmation must not arrive
    // before anything is listening for it.
    final waiter = _stopWaiter = Completer<void>();
    expectReceiverStop();
    await _send('Stop', {});
    try {
      await waiter.future.timeout(timeout);
    } on TimeoutException {
      _log.fine('Receiver did not confirm the stop within ${timeout.inSeconds}s — continuing');
    } finally {
      if (identical(_stopWaiter, waiter)) _stopWaiter = null;
    }
    await Future.delayed(const Duration(milliseconds: 400));
  }

  /// For subclasses with another signal that the receiver stopped (the Cast
  /// SDK's idle media status).
  @protected
  void confirmReceiverStopped() {
    final waiter = _stopWaiter;
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

  /// The item the receiver reports it's playing — null while idle (used by
  /// remote-control adopt).
  @override
  Future<String?> waitForNowPlayingItem(Duration timeout) async {
    if (_nowPlayingItemId != null) return _nowPlayingItemId;
    final waiter = _nowPlayingWaiter = Completer<String>();
    try {
      return await waiter.future.timeout(timeout);
    } on TimeoutException {
      return null;
    } finally {
      _nowPlayingWaiter = null;
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    final normalized = (volume / 100).clamp(0.0, 1.0);
    try {
      await transport.setVolume(normalized);
    } catch (error) {
      _log.fine('Failed to set device volume: $error');
    }
  }

  // The receiver owns playback rate (no protocol command exists).
  @override
  bool get supportsPlaybackRate => false;

  @override
  bool get canTurnAudioOff => false;

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> loop(bool loop) async {}

  @override
  Future<Uint8List?> takeScreenshot() async => null;

  @override
  Widget? subtitles(bool showOverlay, {GlobalKey? controlsKey}) => null;

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) =>
      CastingPlaceholder(key: key, deviceName: deviceName, image: _image);

  /// Ends the cast: the user stopped casting, or switched to another device.
  /// A session that already ended elsewhere is only left — the receiver may
  /// be someone else's by now.
  @override
  Future<void> dispose() => close(stopReceiver: !_sessionEnded);

  /// Disconnects and leaves the TV playing (the app is closing, or the user
  /// chose to keep watching there).
  @override
  Future<void> leave() => close(stopReceiver: false);

  /// Whether connecting started the receiver app on the device, rather than
  /// joining one that already ran there. Unknown counts as joined: a cast is
  /// never stopped on a guess.
  bool get launchedReceiver => false;

  /// Tears the session down, stopping the receiver first when [stopReceiver].
  ///
  /// The Stop goes out and is confirmed before the session closes: the
  /// receiver reports its playback stopped to the server only from its own
  /// stop handling, so closing the app under it left a "playing" session on
  /// the server for minutes.
  @protected
  Future<void> close({required bool stopReceiver}) async {
    _resumeWatchdog?.cancel();
    _mediaPoll?.cancel();
    if (_closed) return;
    _closed = true;
    _playNowTimer?.cancel();
    _clearSubtitlesTimer?.cancel();
    _startWatchdog?.cancel();
    _starts.stop();
    _position.stop();
    _advanceWatchdog?.cancel();
    _lateStopTimer?.cancel();
    _stopReasonTimer?.cancel();
    _seekStopTimer?.cancel();
    _endTimer?.cancel();
    _change?.timer?.cancel();
    _follower.dispose();
    if (stopReceiver) await _stopAndWait(const Duration(seconds: 2));
    for (final sub in subs) {
      unawaited(sub.cancel());
    }
    subs.clear();
    await transport.close(stopReceiver: stopReceiver);
    if (!_stateController.isClosed) await _stateController.close();
    _log.info(stopReceiver ? 'Stopped casting to "$deviceName"' : 'Left "$deviceName" playing');
  }

  /// Builds the credentials+command envelope and sends it on the Jellyfin
  /// namespace via the [transport].
  @protected
  Future<void> sendCommand(String command, Map<String, dynamic> options) async {
    // A left or stopped session takes no more commands: a late Stop would
    // otherwise reach a TV that was deliberately left playing.
    if (_closed) return;
    await _send(command, options);
  }

  Future<void> _send(String command, Map<String, dynamic> options) async {
    final message = buildJellyfinEnvelope(
      command: command,
      options: options,
      context: context,
      receiverName: deviceName,
      maxBitrate: _maxBitrate,
      subtitleAppearance: _subtitleAppearance,
    );
    // Commands are user/group actions (a few per session) — log them all so
    // the cast log shows both sides of the conversation.
    _log.info('→ $command${command == 'Seek' ? ' ${options['position']}s' : ''}');
    if (command == 'PlayNow') _starts.isActive ? _starts.sent() : _starts.begin(afresh: !_sameItem);
    try {
      await transport.sendMessage(message);
      if (command != 'PlayNow') return;
      _mediaBefore = _mediaSession;
      _mediaSeen = false;
      _streamPlayed = false;
      _pollMedia();
      _playNowAt = _itemSentAt = time.clock.now();
      onItemSent?.call();
    } catch (error) {
      _log.warning('Failed to send $command: $error');
    }
  }

  /// Subclass hook to react to each parsed report.
  @protected
  void onReport(ReceiverReport report) {}

  void _onMessage(String raw) {
    // Any message is a sign of life — stop the retry loop.
    _log.finer('Receiver raw: ${raw.length > 700 ? raw.substring(0, 700) : raw}');
    _linkSuspended = false;
    final report = parseReceiverMessage(raw);
    // The last words of the receiver that is stopped.
    if (_startingAnew) {
      if (report?.type == 'playbackstop') confirmReceiverStopped();
      return;
    }
    // A receiver with nothing on answers Identify too, naming no item.
    final emptyReply = report?.type == 'playbackstop' && report?.itemId == null && _awaitingIdentifyReply;
    // Nor does the answer to a question of ours that there is no media.
    final noMedia = report?.type == 'MEDIA_STATUS' && (report?.mediaPlayerState ?? 'IDLE') == 'IDLE';
    // It has nothing on: the PlayNow did not get there.
    if (!emptyReply && !noMedia) {
      markAcknowledged('receiver message');
      _heard = true;
    }
    if (report == null) return;
    if (report.type == 'playbackstart') {
      _playNowAt = null;
      // The new stream of a seek or a change made while paused; what the one
      // before said about standing still does not count for it.
      final ours = _startHeldAt;
      if (!_wantsPlay &&
          report.itemId == _itemStub['Id'] &&
          ours != null &&
          time.clock.now().difference(ours) < const Duration(minutes: 1)) {
        _pauseOnceStarted = true;
        _pauseSentAt = null;
      }
    }
    onReport(report);
    _still.heard();
    _noteMediaState(report.mediaPlayerState);
    if (report.mediaPlayerState case final state?) {
      noteMedia(state, session: report.mediaSession, broke: state == 'IDLE' && report.mediaIdleReason == 'ERROR');
    }
    // That there is no media says nothing of the item, least of all that an
    // error with it is over.
    if (_gaveUp || (noMedia && (lastState.error || report.mediaPlayerState == null))) return;

    if (report.isError) {
      _log.warning('Receiver reports ${report.type}${report.message != null ? ': ${report.message}' : ''}');
      // A connection error means the TV cannot reach the server; a playback
      // error that the item cannot be played. Either way nothing is coming,
      // so stop showing a spinner.
      if (report.type != 'error') {
        if (_changing != null) return _changeFailed('${report.type} for the new stream');
        final wanted = _playNowOptions != null && !_completedSignaled && !_sessionEnded;
        if (wanted && (!_restarting || _restartSent) && _onceMore(_goesOnAt)) return;
        unawaited(
          _unlessServerAway(_goesOnAt, () {
            _starts.stop();
            _restarting = false;
            lastState = lastState.update(buffering: false, playing: false, error: true);
            _stateController.add(lastState);
            _syncPositionTicker(false);
          }),
        );
      }
      return;
    }

    final identifyReply = report.type == 'playbackstop' && _awaitingIdentifyReply;
    if (identifyReply) {
      _identifyReplyUntil = null;
      _log.info('Receiver state after Identify: pos=${report.position?.inSeconds}s playing=${report.playing}');
    }
    // What is on while an item is on its way is what was on before it: taken for
    // the item, its place was reached before it had begun.
    if (identifyReply && _awaitingStart) return;
    if (emptyReply) {
      // Whatever was said just before it.
      if (_resumeWatchdog?.isActive ?? false) _heard = false;
      return;
    }
    final stopped = report.type == 'playbackstop' && !identifyReply;
    if (stopped) confirmReceiverStopped();
    if (!stopped && !identifyReply && report.itemId != null && report.itemId == _itemStub['Id']) _tookHold();

    // Nothing about the item yet (see [_awaitingStart]): its volume is real,
    // its play state is not.
    if (_awaitingStart) {
      // A stop before the item has started is not the item being stopped. A
      // receiver slow to answer is sent the PlayNow again, drops the load it
      // had begun for the first one - saying so with a stop - and starts the
      // second. Read as someone stopping the TV, that ended the cast here
      // seconds before the film came up on the television, which then played
      // on with nothing in the app to control it.
      if (stopped) {
        _log.info('Receiver dropped a load before the item started - still waiting for it');
        return;
      }
      if (report.itemId == null) {
        if (report.volumeLevel != null && report.volumeLevel != _volumeLevel) {
          _volumeLevel = report.volumeLevel;
          _stateController.add(lastState);
        }
        _log.fine('Receiver ${report.type} before the item started: media=${report.mediaPlayerState}');
        return;
      }
      _awaitingStart = false;
      _startWatchdog?.cancel();
    }

    _noteStream(report, stopped: stopped);
    if (_changing case final change? when !identifyReply) {
      if (!_noteChange(change, report, stopped: stopped)) return;
    }
    if (_stopWhenOther case final session?) {
      if (_playNowOptions != null) {
        _stopWhenOther = null;
      } else if (!stopped && report.playSessionId != null && report.playSessionId != session) {
        _stopWhenOther = null;
        expectReceiverStop();
        unawaited(sendCommand('Stop', {}));
      }
    }

    final reportedItem = report.itemId;
    if (_clearSubtitlesOnStart && reportedItem != null && !stopped && !identifyReply) _clearAutoSubtitles();
    if (reportedItem != null) {
      _nowPlayingItemId = reportedItem;
      if (_nowPlayingWaiter?.isCompleted == false) _nowPlayingWaiter!.complete(reportedItem);
      // A stop names the item that just ended, not the one that comes next.
      if (!stopped) _followReceiverTo(reportedItem);
    }
    // Not from the stream that is being replaced: a second pick right after
    // the first one took the old track along again.
    if (!stopped && !_restarting) {
      _audioStreamIndex = report.audioStreamIndex ?? _audioStreamIndex;
      // Nor one the television turned on by itself just now, which is being
      // turned off again: a change of sound or quality kept it on.
      final sent = _itemSentAt;
      final justStarted = sent != null && time.clock.now().difference(sent) < const Duration(seconds: 15);
      // By the numbers the item went out with, which the app may have others
      // for by now.
      final numbered = _sentTracks == null || _sameTracks;
      if (!justStarted && !(_clearSubtitlesTimer?.isActive ?? false) && numbered) {
        _subtitleStreamIndex = report.subtitleStreamIndex ?? _subtitleStreamIndex;
        final audio = report.audioStreamIndex;
        if (reportedItem != null && audio != null && !identifyReply && _trackCheckItem == null) {
          reportedTracks.reported((
            itemId: reportedItem,
            mediaSourceId: null,
            audio: audio,
            subtitle: report.subtitleStreamIndex,
          ));
        }
      }
    }
    if (!stopped && !identifyReply && reportedItem != null && report.audioStreamIndex != null) {
      _reportedTracksItem = reportedItem;
      _reportedAudio = report.audioStreamIndex;
      _reportedSubtitle = report.subtitleStreamIndex;
      _matchReceiverTracks();
    }
    if (report.volumeLevel != null) _volumeLevel = report.volumeLevel;
    if (stopped) {
      _still.stops();
    } else if (reportedItem != null && report.playing != null) {
      report.playing! ? _still.moves() : _still.pauses();
    }

    // The receiver's report is the authoritative position — re-anchor to it.
    // Except in a stop: that one carries no position (zero), and taking it
    // made the end of every episode look like someone stopping the TV halfway.
    // And one that names no item says nothing about where this one is.
    final placeless = stopped && (report.position ?? Duration.zero) <= Duration.zero;
    var position = placeless || reportedItem == null ? null : report.position;
    // Well past the place just gone back to: that was said before it.
    final wentBackAt = _wentBackAt;
    if (position != null &&
        wentBackAt != null &&
        reportedItem == _itemStub['Id'] &&
        position > _sentTo + const Duration(seconds: 30) &&
        time.clock.now().difference(wentBackAt) < const Duration(seconds: 6)) {
      position = null;
    }
    // Of several seeks in a row it tells of each: only the last one counts.
    final seekedAt = _seekedAt;
    if (position != null &&
        seekedAt != null &&
        reportedItem == _itemStub['Id'] &&
        (position - _sentTo).abs() > const Duration(seconds: 12) &&
        time.clock.now().difference(seekedAt) < const Duration(seconds: 6)) {
      position = null;
    }
    // The stream before was still where the new one is to begin, and its last
    // report ended the wait for it: now this 0:00 is the new one loading.
    final startedFrom = _startedFrom;
    if (position != null &&
        !stopped &&
        _startingAt == null &&
        startedFrom != null &&
        position < const Duration(seconds: 10) &&
        lastState.position > const Duration(seconds: 20) &&
        time.clock.now().difference(_startHeldAt!) < const Duration(minutes: 1)) {
      _holdStartAt(startedFrom);
    }
    // The stop of the stream being replaced says nothing about the new one.
    if (position != null && _startingAt != null && (stopped || _stillStarting(position, reportedItem))) position = null;
    if (position != null) _position.set(position);
    if (position != null) _still.placed(position, playing: report.playing ?? _wantsPlay);
    if (position != null && !stopped && reportedItem == _itemStub['Id']) {
      final played = position - _sentTo;
      if (played > const Duration(seconds: 5)) _itemPlayed = _streamPlayed = true;
      if (played > const Duration(minutes: 1)) _sentAgain = false;
    }
    // `playbackstop` carries no live state, so without this the ticker keeps
    // dead-reckoning a stream that no longer exists — the phone "finishes"
    // the episode on its own clock and auto-advance then queues the next one
    // onto a receiver someone else may be using (ghost playback).
    if (stopped) _log.info('Receiver reports playback stopped — halting local clock');
    // The stop of a stream that is being replaced is no pause: said to be one,
    // the button to pause did nothing until the new stream was there.
    final replaced = stopped && (_restarting || (_sought && _stopExpected && !_reachedEnd()));
    final change = _changing;
    final buffering =
        replaced || (!stopped && _stillLoading(report)) || (change != null && (!change.loaded || !_runs(report)));
    if (!stopped && _startingAt == null) {
      if (!_stoppedAfterChange) {
        _lateStopTimer?.cancel();
      } else if (report.position case final position?) {
        // It says where it was for a moment after a real stop too. One that
        // moves on or is paused has a film, with its idle screen over it.
        if (report.playing == false || position - (_afterStop ??= position) > const Duration(seconds: 1)) {
          _lateStopTimer?.cancel();
          _stoppedAfterChange = false;
          _changesBadly = true;
          unawaited(_restartAtCurrentPosition('its idle screen is over the film'));
          return;
        }
      }
    }
    if (!stopped) _stopReasonTimer?.cancel();
    lastState = lastState.update(
      playing: replaced
          ? _wantsPlay
          : stopped || _pauseOnceStarted
          ? false
          : report.playing,
      buffering: buffering,
      position: position,
      duration: report.duration ?? knownDuration?.call(),
      error: false,
    );
    _stateController.add(lastState);
    // Resync the local ticker to the receiver's authoritative position/state.
    // It stands still while the receiver is not yet at the place it was sent
    // to, or the next change would start from a place never reached.
    _syncPositionTicker(!stopped && !buffering && _startingAt == null && lastState.playing);
    final started = !stopped && !identifyReply && !buffering && _startingAt == null && reportedItem == _itemStub['Id'];
    if (started) {
      if (change == null) {
        if (_restarting) _restartStarted();
      } else if (!change.sought || ((report.position ?? _sentTo) - _sentTo).abs() < const Duration(seconds: 12)) {
        _streamRuns(change);
      }
      _pauseIfOwed(report);
      final commanded = _commandedAt;
      // A new stream says it plays as it begins: nobody pressed play for that.
      if (!_pauseOnceStarted &&
          !_changingStream &&
          report.playing != null &&
          (commanded == null || time.clock.now().difference(commanded) > const Duration(seconds: 4))) {
        _wantsPlay = report.playing!;
      }
    }
    _log.fine('Receiver ${report.type}: pos=${report.position?.inSeconds}s playing=${report.playing} '
        'audio=${report.audioStreamIndex} sub=${report.subtitleStreamIndex} '
        'media=${report.mediaPlayerState} t=${report.mediaCurrentTime?.inSeconds}');

    // The receiver stopped. Inside the expectation window it is confirming a
    // Stop we sent (teardown / track-quality restart) — ignore it. Otherwise,
    // near the end it is a natural finish → advance; anywhere else someone
    // stopped it from the TV or another sender took over → restore local
    // playback. Watched-state needs no client action either way: the receiver
    // reports its own stop position and the server applies its resume rules.
    if (!stopped && reportedItem != null) _seekStopTimer?.cancel();
    if (reportedItem != null && !stopped) _endTimer?.cancel();
    if (stopped && _stopExpected && !_sought && (!_restarting || _restartSent)) _watchEnd();
    if (stopped && _stopExpected && _sought && !_restarting) {
      // Near the end the film can be over before the seek gets there: that stop
      // was its end, and nothing starts after it.
      _seekStopTimer?.cancel();
      _seekStopTimer = Timer(lateStopWait, () {
        if (_closed || _sessionEnded || _restarting || _awaitingStart) return;
        _log.info('Nothing started after a seek - handing the item over again');
        unawaited(loadVideo('', _wantsPlay, startPosition: _sentTo));
      });
    }
    if (stopped && !_stopExpected && !_completedSignaled && !_sessionEnded) {
      if (_changingStream || _justChanged) {
        _stoppedAfterChange = _justChanged && !_restarting;
        _afterStop = null;
        _awaitStartAfterStop();
      } else if (!_reachedEnd() && !_endedUnheard) {
        _awaitReasonOfStop();
      } else if (_receiverHasQueuedNext) {
        _awaitReceiverAdvance();
      } else {
        _signalCompleted();
      }
    }
  }

  /// Whether the picture is still to come, although the receiver's own reports
  /// say "playing" from the moment it begins to load: taken at their word, the
  /// app's clock ran on for as long as the television showed a spinner. The
  /// Cast media status knows; a position that moves is proof enough without it.
  bool _stillLoading(ReceiverReport report) {
    if (!_mediaLoading) return false;
    final position = report.position;
    if (position != null) {
      final from = _loadingFrom ??= position;
      final moved = position - from;
      if (moved > const Duration(seconds: 1) && moved < const Duration(seconds: 10)) _mediaLoading = false;
      if (moved.abs() >= const Duration(seconds: 10)) _loadingFrom = position;
    }
    return _mediaLoading;
  }

  /// Takes in the Cast media state. IDLE counts too: that is what it is while
  /// the receiver fetches the item, already reporting it as playing.
  void _noteMediaState(String? media) {
    if (media == null) return;
    final loading = const {'IDLE', 'LOADING', 'BUFFERING'}.contains(media) && !_completedSignaled && !_sessionEnded;
    if (loading && !_mediaLoading) _loadingFrom = null;
    _mediaLoading = loading;
  }

  bool _mediaLoading = false;

  /// The first position reported since the media went into buffering.
  Duration? _loadingFrom;

  /// Whether the receiver has another item lined up behind the current one.
  bool get _receiverHasQueuedNext {
    final index = _receiverPlaylist.indexOf('${_itemStub['Id']}');
    if (index >= 0) return index < _receiverPlaylist.length - 1;
    // A list this player did not send (a rejoined session): the receiver
    // built its own, which follows the same order as the app's queue.
    return _upcoming.isNotEmpty;
  }

  /// The current item ended and the receiver has a next one queued: it starts
  /// that by itself, so this player must not — starting it from here as well
  /// restarted it. If it does not begin within a while (the queue was not what
  /// was thought), the app carries on from its own queue.
  void _awaitReceiverAdvance() {
    _log.info('Receiver finished an item and has more queued — waiting for it to move on');
    lastState = lastState.update(buffering: true);
    _stateController.add(lastState);
    _advanceWatchdog?.cancel();
    _advanceWatchdog = Timer(advanceWait, () {
      if (_closed || _sessionEnded || _completedSignaled) return;
      _log.warning('Receiver did not move on to the next item — continuing from the app\'s queue');
      _signalCompleted();
    });
  }

  /// The receiver reports [itemId] as playing. When that is not what the app
  /// thinks is playing, the receiver moved on by itself — the next in its
  /// queue, or a skip on the TV's remote — and the app follows.
  void _followReceiverTo(String itemId) {
    final current = _itemStub['Id'];
    if (itemId == current) {
      // The item just sent is playing: whatever comes next is the receiver's.
      _ignoreOtherItemsUntil = null;
      return;
    }
    if (current == null || !_follower.wants(itemId)) return;
    final ignoreUntil = _ignoreOtherItemsUntil;
    if (ignoreUntil != null && time.clock.now().isBefore(ignoreUntil)) return;
    final follow = onReceiverChangedItem;
    if (follow == null) return;

    final outdated = _follower.isOutdated(
      itemId,
      current: current,
      sent: _receiverPlaylist,
      next: _upcoming.firstOrNull?['Id'],
    );
    final goOn = outdated ? onQueueOutdated : null;
    _log.info('Receiver moved on to item $itemId — ${goOn == null ? 'following' : 'the queue here says otherwise'}');
    _advanceWatchdog?.cancel();
    _completedSignaled = false;
    _follower.follow(
      itemId,
      goOn == null ? follow : (_) => goOn(),
      onError: (error) => _log.warning('Could not follow the receiver to $itemId: $error'),
      closed: () => _closed,
    );
  }

  /// True when the receiver's last known position is at (or very near) the end
  /// of the item — used to tell a natural finish from an external stop.
  ///
  /// Deliberately a tight absolute window (matching the local player's ~30s
  /// next-up window) with no percentage branch: someone stopping the TV at,
  /// say, 92% must get local playback back, not the next episode pushed onto
  /// the TV they just stopped — and watched-state does not depend on this
  /// either way, since the receiver reports its own stop position and the
  /// server applies its resume threshold.
  bool _reachedEnd({Duration unheard = Duration.zero, Duration within = const Duration(seconds: 30)}) {
    final total = lastState.duration;
    if (total <= Duration.zero) return false;
    final position = lastState.position;
    if (position <= Duration.zero) return false;
    return (total - position - unheard) <= within;
  }

  /// Whether a stop that comes after a silence, the phone asleep, can be the
  /// end of the film: it played on meanwhile, long enough to get there.
  bool get _endedUnheard => _wantsPlay && _still.canHaveEnded(lastState.duration);

  /// The end can come within the moment a stop of our own is expected, or not
  /// be told at all: at the end with nothing more heard of it, it is over.
  void _watchEnd() {
    if (!_reachedEnd(within: const Duration(seconds: 5)) || (_endTimer?.isActive ?? false)) return;
    _endTimer = Timer(const Duration(seconds: 15), () {
      if (_closed || (_restarting && !_restartSent) || _linkSuspended || !_reachedEnd()) return;
      _signalCompleted();
    });
  }

  Timer? _endTimer;

  /// Signals a natural end of the item once, so the wrapper rolls on to the
  /// next episode. Mutually exclusive with [signalSessionEnded] — a finish must
  /// never look like an external takeover.
  void _signalCompleted() {
    if (_completedSignaled || _sessionEnded) return;
    if (_wantsPlay && _still.longOver(lastState.duration)) {
      return signalSessionEnded('it was over long before this phone woke');
    }
    _completedSignaled = true;
    _still.stops();
    _position.stop();
    _log.info('Receiver reached the end of the item — signaling completion');
    // The end itself: a phone that slept knows an earlier place, and an end far
    // from the length is taken for a break.
    final total = lastState.duration;
    lastState = lastState.update(
      playing: false,
      buffering: false,
      completed: true,
      position: total > Duration.zero ? total : null,
    );
    _stateController.add(lastState);
  }

  /// Fires [onSessionEnded] once, on an authoritative session end (transport
  /// link event, or the receiver stopped by someone else). A completion
  /// deliberately does not latch this out: after a natural finish, an explicit
  /// session end (the TV powering off) must still tear the cast state down.
  @protected
  void signalSessionEnded(String why) {
    if (_sessionEnded || _closed) return;
    _sessionEnded = true;
    _log.info('Receiver session ended ($why)');
    onSessionEnded();
  }

  /// The link dropped for a moment and the transport is getting it back.
  /// Freeze the position clock and show buffering; nothing is torn down.
  void onConnectionSuspended() {
    _linkSuspended = true;
    _position.stop();
    _position.set(lastState.position);
    lastState = lastState.update(buffering: true);
    _stateController.add(lastState);
    _log.info('Cast link suspended — waiting for it to come back');
  }

  /// The link is back (or the app returned from the background). Ask the
  /// receiver where it is — its reply re-anchors position, clears buffering,
  /// and restarts the ticker via [_onMessage].
  Future<void> onConnectionResumed() async {
    if (_closed || _sessionEnded) return;
    _log.info('Cast link resumed — resyncing with the receiver');
    unawaited(transport.refreshVolumeControl());
    _resumeWatchdog?.cancel();
    // What came in until now can be from before this phone slept.
    _heard = false;
    if (_anewOwed && _wantsPlay && _startsAnew(_startingAt ?? lastState.position)) return;
    _anewOwed = false;
    // What was sent meanwhile is lost, and [_startWatchdog] watches this one.
    if (_awaitingStart) {
      if (!acknowledged) startPlayNowAttempts();
      return identify();
    }
    if (_restarting) return _restartAtCurrentPosition('the link was down');
    if (_neverArrived && lastState.error) return loadVideo('', _wantsPlay, startPosition: lastState.position);
    // A receiver that went idle while the link was down never answers. Without
    // this the phone shows a spinner, or counts on past the end, forever.
    _resumeWatchdog = Timer(resumeAnswerWait, () {
      if (_closed || _sessionEnded) return;
      if (_heard) return;
      lastState = lastState.update(buffering: false, playing: false);
      _stateController.add(lastState);
      _syncPositionTicker(false);
      // It came to the end meanwhile, and that is why it has nothing on.
      // Counted from the last place told, and not from where this phone's own
      // clock got to: that ran on for as long as the phone slept.
      if (_still.told case final told?) {
        final since = _wantsPlay ? time.clock.now().difference(told.at) : Duration.zero;
        lastState = lastState.update(position: told.place);
        _stateController.add(lastState);
        final long = LongStill.endedLongAgo(told.place, lastState.duration, since);
        if (_reachedEnd(unheard: since) && !long) return _signalCompleted();
      }
      signalSessionEnded('the receiver did not answer after the link came back');
    });
    await identify();
  }

  /// Whether the link to the receiver is down right now. The receiver itself
  /// is not stalled then, so this must not read as buffering to a SyncPlay
  /// group - the group would pause for a phone that merely changed network.
  bool get linkSuspended => _linkSuspended;
  bool _linkSuspended = false;

  /// The receiver has said something since the link came back.
  bool _heard = false;
  Timer? _resumeWatchdog;

  /// How long the receiver gets to answer the Identify sent when the link
  /// came back.
  @visibleForTesting
  Duration resumeAnswerWait = const Duration(seconds: 8);

  void _holdStartAt(Duration position) {
    // Near the start there is nothing to tell apart from the receiver's 0:00.
    _startingAt = position > const Duration(seconds: 10) ? position : null;
    _startedFrom = _startingAt;
    _sentTo = position;
    _still.placed(position, playing: _wantsPlay);
    final now = _startHeldAt = time.clock.now();
    // A second seek right after one back, on ahead a little, is still back from
    // where the receiver last said it was.
    final justBack = _wentBackAt != null && now.difference(_wentBackAt!) < const Duration(seconds: 6);
    _wentBackAt = justBack || position < lastState.position - const Duration(seconds: 30) ? now : null;
    _startHeldSince = null;
    _startHeldFrom = null;
    _putBack = false;
  }

  /// What [_startingAt] last was, and when it was set.
  Duration? _startedFrom;
  DateTime? _startHeldAt;
  DateTime? _wentBackAt;
  Duration _sentTo = Duration.zero;

  /// The first position reported while held at [_startingAt].
  Duration? _startHeldFrom;

  /// Whether the receiver has already been sent back to [_startingAt].
  bool _putBack = false;

  /// Whether [position] is the receiver still on its way to [_startingAt].
  bool _stillStarting(Duration position, String? reportedItem) {
    final target = _startingAt;
    if (target == null) return false;
    // Still the stream before.
    if (_restarting && !_restartSent) return true;
    // Another item (the next in the queue) starts where it starts.
    final current = _itemStub['Id'];
    if (reportedItem != null && current != null && reportedItem != current) {
      _startingAt = null;
      return false;
    }
    if (position >= target - const Duration(seconds: 10)) {
      _startingAt = null;
      return false;
    }
    final since = _startHeldSince ??= time.clock.now();
    final from = _startHeldFrom ??= position;
    // One that stands still is loading, however long that takes: over a slow
    // connection its 0:00 was taken for the place, and the film began again.
    final moved = (position - from).abs() > const Duration(seconds: 1);
    if (moved && time.clock.now().difference(since) >= startHoldLimit) {
      // Playing from the start of the film: it lost the place it was given.
      if (!_putBack && from < const Duration(seconds: 10) && position < const Duration(minutes: 2)) {
        _putBack = true;
        _startHeldSince = null;
        _startHeldFrom = null;
        _log.info('Receiver plays from the start instead of ${target.inSeconds}s - sending it there');
        expectReceiverStop();
        unawaited(sendCommand('Seek', {'position': target.inSeconds}));
        return true;
      }
      _log.info('Receiver stayed at ${position.inSeconds}s instead of ${target.inSeconds}s - taking its position');
      _startingAt = null;
      return false;
    }
    _log.fine('Receiver at ${position.inSeconds}s on its way to ${target.inSeconds}s - keeping the start position');
    return true;
  }

  /// Runs a 1s UI clock while playing, so the scrubber moves smoothly between
  /// the receiver's periodic reports.
  void _syncPositionTicker(bool playing) => _position.run(playing && !_closed);
}

/// A change of the stream that the receiver makes by itself.
class _StreamChange {
  _StreamChange(this.run, {this.goTo});

  /// The count of restarts it belongs to: a later one takes its place.
  final int run;
  Timer? timer;

  /// Seconds waited for the stream asked for last. Counted, as a phone that
  /// slept has heard nothing meanwhile.
  int waited = 0;

  /// The stream that is to be replaced, and what the next is to carry.
  String? session;
  int audio = -1;
  int subtitle = -1;
  int? maxBitrate;

  /// The device has begun on another stream, and the receiver has told of it.
  bool began = false;
  bool loaded = false;

  /// The receiver said that it stopped, and that of the new stream.
  bool stopped = false;
  bool covered = false;

  /// A place gone to meanwhile, or just before; and whether it was sent there.
  Duration? goTo;
  bool sought = false;
}
