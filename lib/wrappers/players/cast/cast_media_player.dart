import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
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
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/direct_stream.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/local_media_proxy.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.original');

/// Drives a Chromecast through Google's own receiver, which plays files as
/// they are: Matroska, HEVC, HDR, where Jellyfin's receiver has the server
/// encode them. This app picks the stream and reports the progress. The device
/// gets the film from the server itself where it can ([DirectRoute]), and else
/// through this app's own proxy; either way the sign-in stays off the device,
/// whose status anyone on the network can read.
class CastMediaPlayer extends BasePlayer implements RemotePlayer, RemoteStreamPlayer, FedPlayer, BringsPictureBack {
  CastMediaPlayer(
    this._link,
    this.deviceName, {
    required RemoteStreamBuilder streamBuilder,
    this.image,
    this.deviceHost,
    this.media,
    this.subtitleBuilder,
    this.knownDuration,
    this.onSessionEnded,
    this.route,
    Set<String?>? refusedPlaylists,
    this.sharesSignIn = false,
    RemoteStreamLadder? ladder,
    int? initialAudioStreamIndex,
    int? initialSubtitleStreamIndex,
    int? initialMaxBitrate,
    SubtitleSettingsModel subtitleStyle = const SubtitleSettingsModel(),
  }) : _streamBuilder = streamBuilder,
       _subtitleStyle = subtitleStyle,
       _refusedPlaylists = refusedPlaylists ?? {},
       _ladder = ladder ?? RemoteStreamLadder(),
       _audioStreamIndex = initialAudioStreamIndex,
       _subtitleStreamIndex = initialSubtitleStreamIndex,
       _maxBitrate = initialMaxBitrate;

  final CastMediaLink _link;

  @override
  final String deviceName;
  final RemoteStreamBuilder _streamBuilder;
  final ImageProvider? image;

  /// The device's address, where known: the proxy answers on that network.
  final String? deviceHost;
  final RemoteMedia? Function()? media;
  final RemoteSubtitleBuilder? subtitleBuilder;
  final Duration? Function()? knownDuration;
  final void Function()? onSessionEnded;

  /// The way past this app; null to pass everything on.
  final DirectRoute? route;

  final ValueNotifier<RemoteFeed?> _feed = ValueNotifier(null);

  @override
  ValueListenable<RemoteFeed?> get feed => _feed;

  /// The server's address of what the device fetches from it itself; null for
  /// what goes through this app.
  String? _direct;

  /// Whether the television may be given the sign-in, for the pieces of a
  /// playlist straight from the server.
  final bool sharesSignIn;

  /// The kinds of file the device did not play as a playlist.
  final Set<String?> _refusedPlaylists;

  /// The kinds it did play as one: when one of those never begins, that is not
  /// what is wrong.
  final Set<String?> _playedPlaylists = {};

  /// The next load is no playlist, whatever became of the last.
  bool _asOneStream = false;

  /// What the device was handed last.
  RemoteStream? _handed;

  /// The device has shown something of what it was handed last.
  bool _opened = false;

  /// The server's address of what goes through this app because the device did
  /// not get it there.
  String? _detour;

  /// How long a stream may take to begin before the next is tried.
  @visibleForTesting
  Duration startLimit = const Duration(seconds: 20);

  /// The same for a conversion, which the server has to start first.
  @visibleForTesting
  Duration conversionStartLimit = const Duration(seconds: 45);

  /// And once the device has read what is in the stream: from there the ones
  /// that play it need a few seconds.
  @visibleForTesting
  Duration openLimit = const Duration(seconds: 15);

  /// How long the device may take to get something from the server itself, as
  /// long as it never did, before it gets it from this app.
  @visibleForTesting
  Duration directLimit = const Duration(seconds: 10);
  @visibleForTesting
  Duration directConversionLimit = const Duration(seconds: 14);

  /// And to begin on a playlist whose pieces it gets from the server itself.
  @visibleForTesting
  Duration playlistLimit = const Duration(seconds: 25);

  /// A stream straight from the server that breaks off again this soon goes
  /// through this app from then on.
  static const directHolds = Duration(minutes: 1);

  /// How long the picture may stand still while the device says it plays.
  final StandstillWatch _standstill = StandstillWatch(const Duration(seconds: 10));

  /// How often the receiver may be started anew, at most.
  static const restartEvery = Duration(minutes: 10);

  /// What is left of a film that is over, at most: the credits a device skips
  /// or counts differently.
  static const endedEarly = Duration(seconds: 30);

  final LocalMediaProxy _proxy = LocalMediaProxy();
  final RemoteStreamLadder _ladder;
  final StreamController<PlayerState> _states = StreamController.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];

  int? _audioStreamIndex;
  int? _subtitleStreamIndex;
  bool _subtitlePicked = false;
  SubtitleSettingsModel _subtitleStyle;
  int? _maxBitrate;

  /// Counts loads; whatever an earlier one still does is void.
  int _load = 0;

  /// Position in the item where the stream on the device begins.
  Duration _offset = Duration.zero;
  Duration _startedAt = Duration.zero;

  /// Where the item was asked to start. A conversion can begin a little
  /// before it, and [_startedAt] is then where that is.
  Duration _askedAt = Duration.zero;
  bool _loaded = false;
  bool _began = false;
  bool _audioOnly = false;
  bool _hasSubtitleTrack = false;
  bool _wantsPlay = true;

  /// The subtitle was put off before the device had the stream it goes with.
  bool _hideOnceSettled = false;

  /// Where a seek was sent, and when: what was said before it comes later.
  Duration? _seekedTo;

  /// Where the device last said it was when it was sent there.
  Duration? _seekedFrom;
  Duration? _lastSaid;
  DateTime? _seekedAt;

  /// Play or pause was asked for while the device still loaded, when it takes
  /// neither.
  bool _askedWhileLoading = false;

  /// Where it was sent while it loaded, which it may not have heard.
  Duration? _seekOwed;

  /// The device has said that what was loaded plays or stands still.
  bool _settled = false;
  bool _ended = false;
  bool _closed = false;

  /// The device never tells of a picture, not even for what every one plays.
  bool _pictureUntold = false;
  AwakeTimer? _startWatch;

  /// The same from when the device has the stream open.
  AwakeTimer? _openWatch;

  /// Whether a stream is on its way: from [loadVideo] until the device has it.
  bool _loading = false;

  /// The device has said anything at all about what it was handed.
  bool _heard = false;

  final _retries = RemoteStreamRetries();
  Timer? _breakDelay;
  AwakeTimer? _stallWatch;

  /// The receiver being started anew, and when that was last done.
  Future<bool>? _restarting;
  DateTime? _restartedAt;

  final _still = LongStill();

  /// Resumed while the link was down: the receiver is started anew once it is
  /// back.
  bool _restartOwed = false;

  /// The device does not hear this app, now or ever again.
  bool _outOfReach = false;

  /// The next load goes through this app, which sees there whether the network
  /// and the server hold.
  bool _watchFeed = false;

  /// That was tried for this stream, with or without a way.
  bool _watchedFeed = false;

  /// Nothing has begun yet on the receiver started anew.
  bool _fresh = false;

  /// How long the device may wait for more of a stream that played.
  @visibleForTesting
  Duration stallLimit = const Duration(seconds: 45);
  Timer? _seekDelay;
  Duration? _seekTarget;

  @override
  Stream<PlayerState> get stateStream => _states.stream;

  // The receiver only fetches a stream: this app reports for it.
  @override
  bool get reportsOwnProgress => false;

  @override
  bool? get transcoding => _loaded ? _ladder.current?.transcoding : null;

  @override
  int? get remoteVolumeLevel => switch (_link.volumeLevel) {
    final level? => (level * 100).round(),
    null => null,
  };

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _link.volumeControl;

  // Straight from the server it would play on, but nothing could take it over
  // again: this app picks the streams and reports the progress.
  @override
  bool get canLeavePlaying => false;

  @override
  bool get supportsPlaybackRate => false;

  @override
  bool get canTurnAudioOff => false;

  @override
  void subtitlesRelisted({int? from, int? to}) {
    // Any other number may be of another file now.
    _textTrack = from != null && _textTrack == from ? to : null;
    if (from != null && to != null && _subtitleStreamIndex == from) _subtitleStreamIndex = to;
  }

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async {
    _subs.add(_link.status.listen(_onStatus));
    _subs.add(
      _link.linkEvents.listen((event) {
        // Asleep until now, what the device said before that is read first: that
        // the film is over, say.
        if (event.isOver) Timer.run(() => _signalEnded('the session is over'));
        _outOfReach = event == CastLinkEvent.suspended || event == CastLinkEvent.lost;
        if (event == CastLinkEvent.resumed && _restartOwed) {
          _restartOwed = false;
          if (_loaded && _wantsPlay && _link.canRestart) unawaited(_loadAnew(_seekTarget ?? lastState.position));
        }
      }),
    );
    unawaited(_link.refreshVolumeControl());
  }

  @override
  Future<void> open(BuildContext context) async {}

  void _update({bool? playing, bool? buffering, bool? completed, bool? error, Duration? position, Duration? duration}) {
    lastState = lastState.update(
      playing: playing,
      buffering: buffering,
      completed: completed,
      error: error,
      position: position,
      duration: duration,
    );
    if (!_states.isClosed) _states.add(lastState);
  }

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    if (_mayBeCovered && _link.canRestart) {
      _log.info('It stood still for long - starting the receiver on "$deviceName" anew');
      _wantsPlay = play;
      return _loadAnew(startPosition);
    }
    final load = ++_load;
    _still.commanded();
    _seekDelay?.cancel();
    _seekTarget = null;
    _stopWatches();
    _breakDelay?.cancel();
    _loaded = false;
    _loading = true;
    _heard = false;
    _began = false;
    _settled = false;
    _hideOnceSettled = false;
    _seekedTo = _seekedFrom = _lastSaid = _seekOwed = null;
    _askedWhileLoading = false;
    _wantsPlay = play;
    _startedAt = startPosition;
    _askedAt = startPosition;
    _update(buffering: true, playing: play, position: startPosition, completed: false, error: false);

    final made = await _ladder.open(
      (step) => _streamBuilder(
        audioStreamIndex: _audioStreamIndex,
        subtitleStreamIndex: _subtitleStreamIndex,
        maxBitrate: _maxBitrate,
        startPosition: startPosition,
        step: step,
        subtitlePicked: _subtitlePicked,
      ),
    );
    if (load != _load || _closed) return;
    if (made == null) {
      // Away for this app too: it was not the television's way there.
      final detour = _detour;
      _detour = null;
      if (detour != null) route?.forgive(detour);
      final away = _retries.anyBegan && !_ladder.exhausted;
      if (away && _tryAgain(startPosition, 'the server gave no stream', away: true)) return;
      return _giveUp('the server has no stream');
    }
    final watching = _watchFeed;
    final playlist = watching || _asOneStream || _refusedPlaylists.contains(made.format) ? null : made.playlist;
    _asOneStream = false;
    // From the server itself its pieces need the sign-in. Without that the
    // television gets one stream there, which needs none and lets this device
    // sleep.
    final way = watching ? null : await route?.urlFor(playlist != null && sharesSignIn ? playlist : made.url);
    if (load != _load || _closed) return;
    final listed = playlist != null && (way == null || sharesSignIn);
    final stream = listed ? made.asPlaylist() : await made.ready();
    if (load != _load || _closed) return;
    _handed = stream;
    _subtitleStreamIndex = stream.subtitleStreamIndex ?? _subtitleStreamIndex;
    final served = await _proxy.start(stream.url, rendererHost: deviceHost, rendererPort: 8009);
    if (load != _load || _closed) return;
    _watchFeed = false;
    final known = listed || stream.url == made.url || way == null && served != null;
    final direct = known ? way : await route?.urlFor(stream.url);
    if (load != _load || _closed) return;
    final film = listed
        ? served == null
              ? null
              : _playlistAt(served, stream.url, fromServer: way != null)
        : direct ?? served;
    if (film == null) return _giveUp('this device has no address on the network');

    final about = media?.call();
    final base = served == null ? null : Uri.parse(served);
    String? vttUrl;
    _proxy.subtitleUpstreamUrl = null;
    _proxy.subtitleText = null;
    final subtitle = _subtitleStreamIndex;
    if (base != null && !stream.drawsSubtitle && subtitle != null && subtitle >= 0 && subtitleBuilder != null) {
      final sidecar = await subtitleBuilder!(subtitle);
      if (load != _load || _closed) return;
      if (sidecar != null) {
        _proxy.subtitleUpstreamUrl = sidecar.url;
        _proxy.subtitleText = sidecar.text;
        _proxy.subtitleStart = stream.startOffset;
        vttUrl = _proxy.vttUrlFor(base);
      }
    }
    // With all the rest ready: a pick or a seek made meanwhile has come first.
    if (_restarting case final restarting?) {
      await restarting;
      if (load != _load || _closed) return;
    }
    _proxy.artUpstreamUrl = about?.artUrl;
    _audioOnly = about?.audio ?? false;
    _hasSubtitleTrack = vttUrl != null;
    _textTrack = vttUrl == null ? null : subtitle;
    _offset = stream.startOffset;
    _startedAt = stream.canSeek ? startPosition : stream.startOffset;
    final runtime = knownDuration?.call();
    final length = runtime == null || runtime <= stream.startOffset ? null : runtime - stream.startOffset;
    _loaded = true;
    _loading = false;
    _log.info(
      'Loading on "$deviceName" from ${startPosition.inSeconds}s: '
      '${stream.transcoding ? 'converted (${stream.step.name})' : 'the original file'}, '
      '${stream.wholeFilm ? 'a playlist' : _proxy.contentType}'
      '${direct == null ? '' : ', straight from the server'}',
    );
    _askedWhileLoading = false;
    _direct = direct == null ? null : stream.url;
    _opened = false;
    final limit = switch (stream.transcoding) {
      _ when stream.wholeFilm && direct != null => playlistLimit,
      final converted when direct != null && !route!.reached(stream.url) =>
        converted ? directConversionLimit : directLimit,
      true => conversionStartLimit,
      false => startLimit,
    };
    _startWatch = AwakeTimer(limit, () => _failed('it never began', StreamFailure.slow));
    await _link.load(
      CastMediaLoad(
        url: film,
        contentType: stream.wholeFilm ? playlistContentType : _proxy.contentType,
        title: about?.title ?? 'Chudder',
        subtitle: about?.artist,
        artUrl: about?.artUrl == null || base == null ? null : _proxy.artUrlFor(base),
        vttUrl: vttUrl,
        textStyle: vttUrl == null ? null : receiverTextTrackStyle(_subtitleStyle),
        duration: length,
        start: stream.canSeek ? startPosition : Duration.zero,
        play: _wantsPlay,
        audio: _audioOnly,
        throughApp: _direct == null,
      ),
    );
  }

  String _playlistAt(String served, String playlist, {required bool fromServer}) {
    _proxy.playlistUpstreamUrl = playlist;
    return _proxy.playlistUrlFor(Uri.parse(served), renderer: deviceHost, fromServer: fromServer);
  }

  void _onStatus(CastMediaStatus status) {
    if (!_loaded || _closed) return;
    _heard = true;
    final position = status.position == null ? null : _offset + status.position!;
    if (status.state != CastMediaState.buffering) _stallWatch?.cancel();
    if (status.state != CastMediaState.playing) _standstill.reset();
    _still.heard();
    if (status.hasPicture ?? false) {
      _opened = true;
      if (_direct case final url?) route?.markReached(url);
    }
    if (status.state == CastMediaState.playing) _still.moves();
    if (status.state == CastMediaState.paused) _still.pauses();
    final length = knownDuration?.call();
    const on = {CastMediaState.playing, CastMediaState.paused, CastMediaState.buffering};
    if (position != null && _began && on.contains(status.state)) {
      _still.placed(position, playing: status.state != CastMediaState.paused);
    }
    final state = _takePlace(status.state, position, length);
    if (_catchesUp(state, position)) return;
    _noteTheirs(state);
    final broke =
        state == CastMediaState.failed ||
        state == CastMediaState.gone ||
        state == CastMediaState.finished && length != null && length - lastState.position > endedEarly;
    if (broke && _still.silentForLong) return _signalEnded('it broke off long before this phone woke');
    switch (state) {
      case CastMediaState.failed:
        _failed('error ${status.error ?? 'unknown'}', StreamFailure.refused);
      case CastMediaState.finished:
        // A conversion the server broke off ends like a film that is over:
        // that marked it watched and put on the next episode.
        final left = length == null ? Duration.zero : length - (_seekTarget ?? lastState.position);
        if (left > endedEarly) {
          return _failed(
            'it ended ${left.inSeconds}s before the end',
            _began ? StreamFailure.feed : StreamFailure.refused,
          );
        }
        if (length != null && _wantsPlay && _still.longOver(length)) {
          return _signalEnded('it was over long before this phone woke');
        }
        _finish();
        unawaited(_ladder.conversions?.over());
      case CastMediaState.gone:
        // Fed by this app it broke off with the link; from the server itself it
        // was stopped, or it would have gone on.
        if (_direct == null) return _failed('it has nothing on any more', StreamFailure.refused);
        _signalEnded('the device has nothing on any more');
      case CastMediaState.stopped:
        // Ours are off the books before the receiver confirms them, so this
        // is the television's remote or another phone.
        _signalEnded('stopped on the device');
      case CastMediaState.playing:
        final under = position == null ? Duration.zero : position - _startedAt;
        if (under > const Duration(milliseconds: 200)) {
          _began = true;
          _fresh = false;
          if (_handed case final handed? when handed.wholeFilm) _playedPlaylists.add(handed.format);
          if (_direct case final url?) route?.markReached(url);
          _detour = null;
          _feed.value = _direct == null ? RemoteFeed.throughApp : RemoteFeed.direct;
          _startWatch?.cancel();
          _openWatch?.cancel();
        } else {
          _watchOpen(status);
        }
        if (_missesPicture(status, under)) return;
        // Past the moment a missing picture would have shown.
        if (under > const Duration(seconds: 4)) {
          _ladder.played();
          _watchedFeed = false;
        }
        _retries.played(_ladder.current?.step, under);
        final waits = _proxy.asksAgain && _seekTarget == null;
        if (waits) _standstill.reset();
        _report(status, position, playing: true, buffering: !_began || waits);
        if (!waits && _began && _seekTarget == null && position != null && _standstill.stands(position)) {
          _stoodStill(position);
        }
      case CastMediaState.paused:
        _startWatch?.cancel();
        _openWatch?.cancel();
        _report(status, position, playing: false, buffering: false);
      case CastMediaState.buffering || CastMediaState.loading:
        // A connection can die without a word: then nothing comes any more and
        // the device waits for ever.
        if (_began && !(_stallWatch?.isActive ?? false)) {
          _stallWatch = AwakeTimer(stallLimit, () => _failed('it waits for more of it', _dry));
        }
        if (!_began) _watchOpen(status);
        _report(status, position, buffering: true);
    }
  }

  /// The film went on without this phone while that slept, when the device gets
  /// it from the server itself. What it says then of having stopped, of
  /// whatever cause, is about a place further on than the last one heard of.
  /// Returns what it comes down to: nothing on any more, and time enough for
  /// the rest of the film, is a film that is over.
  CastMediaState _takePlace(CastMediaState state, Duration? position, Duration? length) {
    const over = {CastMediaState.finished, CastMediaState.stopped, CastMediaState.failed, CastMediaState.gone};
    if (!_began || _seekTarget != null || !over.contains(state)) return state;
    final unheard = _still.unheard;
    if (unheard == Duration.zero) return state;
    final last = lastState.position;
    final furthest = last + unheard + const Duration(seconds: 10);
    // The file itself has no other end than that of the film.
    final wholeFile = state == CastMediaState.finished && _direct != null && (_handed?.canSeek ?? false);
    if (wholeFile && length != null) {
      _update(position: length);
    } else if (position != null && position > last && position <= furthest) {
      _update(position: position);
    } else if ((state == CastMediaState.finished || (state == CastMediaState.gone && _wantsPlay)) &&
        length != null &&
        // Fed by this app it got nothing while that slept.
        (_direct != null || !_still.silentForLong) &&
        _still.canHaveEnded(length)) {
      // Too long ago to go on, and then the end is a guess the place is not
      // given up for.
      if (_still.longOver(length)) return CastMediaState.stopped;
      // Without a place, there was time enough for the rest of it.
      _update(position: length);
      return CastMediaState.finished;
    }
    return state;
  }

  /// A receiver can get stuck: it opens every stream, says it is loading and
  /// never begins, until it is started anew.
  void _watchOpen(CastMediaStatus status) {
    if (_openWatch != null || !(status.hasPicture ?? false)) return;
    _openWatch = AwakeTimer(
      openLimit,
      () => _failed('it has the stream open and never began', StreamFailure.slow),
      unless: () => _proxy.waitsForServer,
    );
  }

  /// A Chromecast that has run dry can go on saying that it plays.
  void _stoodStill(Duration at) {
    _standstill.reset();
    const why = 'it stands still while it says it plays';
    if (_leavesPlaylist(why, at)) return;
    if (_goesThroughApp(why, at)) return;
    if (!_tryAgain(at, why)) _failed(why, _dry);
  }

  void _finish() {
    _still.stops();
    _loaded = false;
    _loading = false;
    _stopWatches();
    final total = lastState.duration;
    _update(playing: false, buffering: false, completed: true, position: total > Duration.zero ? total : null);
  }

  void _stopWatches() {
    _startWatch?.cancel();
    _openWatch?.cancel();
    _openWatch = null;
    _stallWatch?.cancel();
    _standstill.reset();
  }

  /// Starts the receiver anew and hands it the same stream, from [from]; false
  /// when that cannot be done, or was only just.
  bool _restartReceiver(Duration from, String why) {
    final last = _restartedAt;
    if (!_link.canRestart || (last != null && time.clock.now().difference(last) < restartEvery)) return false;
    _log.info('$why - starting the receiver on "$deviceName" anew');
    _restartedAt = time.clock.now();
    unawaited(_loadAnew(from));
    return true;
  }

  /// Starts the receiver anew and hands it the film from [from], playing or
  /// paused as was asked for last. Whatever is picked meanwhile comes first.
  Future<void> _loadAnew(Duration from) {
    _fresh = true;
    onBringingBack?.call();
    _still.moves();
    _restartOwed = false;
    final restarting = _restarting = _link.restart();
    unawaited(
      restarting.whenComplete(() {
        if (identical(restarting, _restarting)) _restarting = null;
      }),
    );
    return loadVideo('', _wantsPlay, startPosition: from);
  }

  @override
  void Function()? onBringingBack;

  /// Whether a screensaver may have covered the receiver.
  bool get _mayBeCovered => _still.mayBeCovered && !(media?.call()?.audio ?? _audioOnly);

  /// When play or pause was last sent: what the device says just after may be
  /// from before it.
  DateTime? _commandedAt;

  /// Paused or resumed with the television's own remote: that is what counts
  /// from then on, or the next stream undid it.
  void _noteTheirs(CastMediaState state) {
    if (!_began || (state != CastMediaState.playing && state != CastMediaState.paused)) return;
    final sent = _commandedAt;
    if (sent != null && time.clock.now().difference(sent) < const Duration(seconds: 5)) return;
    _wantsPlay = state == CastMediaState.playing;
  }

  /// Has the device do what was asked for while it loaded, once it can.
  bool _catchesUp(CastMediaState state, Duration? position) {
    if (_settled || (state != CastMediaState.playing && state != CastMediaState.paused)) return false;
    _settled = true;
    if (_hideOnceSettled) unawaited(_link.showSubtitles(false));
    final owed = _seekOwed;
    _seekOwed = null;
    if (owed != null && position != null && (position - owed).abs() > const Duration(seconds: 10)) {
      _seekedAt = time.clock.now();
      unawaited(_link.seek(owed));
    }
    if (!_askedWhileLoading || (state == CastMediaState.playing) == _wantsPlay) return false;
    unawaited(_wantsPlay ? _link.play() : _link.pause());
    return true;
  }

  void _report(CastMediaStatus status, Duration? position, {bool? playing, required bool buffering}) {
    _lastSaid = position ?? _lastSaid;
    _update(
      playing: playing,
      buffering: buffering,
      // While a seek waits to be sent the device still says where it was.
      position: _seekTarget == null && !_beforeSeek(position) ? position : null,
      duration: knownDuration?.call() ?? (status.duration == null ? null : _offset + status.duration!),
      error: false,
    );
  }

  bool _beforeSeek(Duration? position) {
    // Put on without playing, it says it is at the start until it has the place.
    final starting = !_began && (_handed?.canSeek ?? false) && _startedAt > const Duration(seconds: 10);
    if (starting && position != null && position < const Duration(seconds: 1)) return true;
    if (_seekOwed != null) return true;
    final to = _seekedTo;
    if (to == null || position == null) return false;
    if (time.clock.now().difference(_seekedAt!) >= const Duration(seconds: 8)) return false;
    final off = (position - to).abs();
    // A step of ten seconds is told from the place before by which of the two
    // is nearer: taken for having landed, a subtitle picked right after it
    // started the film again from before the step.
    final from = _seekedFrom;
    return off > const Duration(seconds: 10) || (from != null && (position - from).abs() < off);
  }

  /// A codec the device lacks plays with its sound and a black screen, and
  /// nothing reports it - except that no picture is told of.
  bool _missesPicture(CastMediaStatus status, Duration under) {
    if (status.hasPicture ?? true) return false;
    if (_audioOnly || _pictureUntold || under < const Duration(seconds: 3)) return false;
    if (_ladder.current?.step.next == null) {
      _pictureUntold = true;
      return false;
    }
    _failed('it shows no picture', StreamFailure.format);
    return true;
  }

  /// A device that began and then moves no more: with enough on offer that is
  /// the device's doing.
  StreamFailure get _dry => _direct == null && !_feedFailed ? StreamFailure.refused : StreamFailure.feed;

  /// Whether what went through this app stopped short of the device.
  bool get _feedFailed => _proxy.upstreamBroke || _proxy.waitsForServer || !_proxy.delivered;

  void _failed(String why, StreamFailure reported) {
    if (!_loaded || _closed) return;
    _loaded = false;
    _stopWatches();
    final tried = _ladder.current;
    _log.info('"$deviceName" does not play this (${tried?.format ?? 'unknown format'}, ${tried?.step.name}): $why');
    final from = _seekTarget ?? (_began ? lastState.position : _askedAt);
    // It took the stream and never began, without a word of what is wrong with
    // it: that says nothing about the format until a receiver started anew does
    // the same.
    final late = reported == StreamFailure.slow;
    final stuck = late && _heard && !_proxy.waitsForServer;
    final known = _playedPlaylists.contains(_handed?.format);
    if (stuck && known && _handed!.wholeFilm && _restartReceiver(from, why)) return;
    if (_leavesPlaylist(why, from, itself: !_began || reported == StreamFailure.format, reported: reported)) return;
    if (_goesThroughApp(why, from)) {
      // Refused there too, it was the film.
      _ladder.onceMore(reported);
      return;
    }
    if (stuck && _restartReceiver(from, why)) return;
    final onFresh = stuck && _fresh;
    _fresh = false;
    // What has played before broke off because of the network or the server,
    // not the file; and one never heard of may not have got there.
    final can = _retries.playedStep == tried?.step || _ladder.hasPlayed;
    // A conversion that is slow to begin gets a second chance before the
    // picture pays for it.
    final slow = late && (tried?.transcoding ?? false);
    // Fetched by the device itself, nobody here saw how that went.
    final cause = switch (reported) {
      StreamFailure.format => reported,
      _ when _direct == null && _feedFailed => StreamFailure.feed,
      StreamFailure.slow when _direct != null => StreamFailure.feed,
      _ => reported,
    };
    final again = !_heard || (slow || can && late ? _retries.slowStart() : can || !late && cause == StreamFailure.feed);
    if (!onFresh && again && _tryAgain(from, why)) return;
    if (_ladder.onceMore(cause) && _tryAgain(from, why)) return;
    final unseen = cause == StreamFailure.refused && _direct != null;
    if (unseen && !can && !_watchedFeed) {
      _log.info('$why - once more through this app, to see whether it is the film');
      _watchFeed = true;
      _watchedFeed = true;
      unawaited(loadVideo('', _wantsPlay, startPosition: from));
      return;
    }
    _watchedFeed = false;
    if (_ladder.failed(unseen ? StreamFailure.feed : cause)) {
      unawaited(loadVideo('', _wantsPlay, startPosition: from));
    } else {
      _giveUp(why);
    }
  }

  /// Hands the film over as one stream when the device did not play it as a
  /// playlist, from [from]: that says nothing yet of the film, or of the way.
  /// Not for good when it had begun, as then something came between ([itself]).
  bool _leavesPlaylist(String why, Duration from, {bool itself = false, StreamFailure? reported}) {
    final handed = _handed;
    if (handed == null || !handed.wholeFilm || _held) return false;
    _log.info('$why - not as a playlist, but as one stream');
    // Slow with nothing delivered, it was the server.
    final heard = _proxy.playlistGiven && (reported != StreamFailure.slow || _direct != null || _proxy.delivered);
    if (itself && heard && !_playedPlaylists.contains(handed.format)) _refusedPlaylists.add(handed.format);
    _asOneStream = true;
    unawaited(loadVideo('', _wantsPlay, startPosition: from));
    return true;
  }

  /// Whether it has played long enough to know that it does.
  bool get _held => _began && lastState.position - _startedAt >= directHolds;

  /// Hands the film over through this app when the device did not get it from
  /// the server, from [from]. The same stream: nothing is wrong with that yet.
  bool _goesThroughApp(String why, Duration from) {
    final url = _direct;
    if (url == null) {
      // Not this way either, so there was nothing wrong with the other.
      if (_detour case final detour? when !_began) route?.forgive(detour);
      _detour = null;
      return false;
    }
    if (_began ? _held : _opened) return false;
    _log.info('$why - not from the server itself, but through this app');
    route?.refuse(url);
    _detour = url;
    unawaited(loadVideo('', _wantsPlay, startPosition: from));
    return true;
  }

  /// Hands the same stream over again from [from], sooner or later; false
  /// when that was done often enough.
  bool _tryAgain(Duration from, String why, {bool away = false}) {
    final whole = knownDuration?.call();
    // From the very end there is nothing to hand over: it is over.
    if (whole != null && whole - from < const Duration(seconds: 5)) {
      _finish();
      return true;
    }
    final delay = _retries.next(from, began: _began, away: away);
    if (delay == null) return false;
    _log.info('$why - again from ${from.inSeconds}s in ${delay.inSeconds}s');
    _loaded = false;
    _loading = true;
    _askedAt = from;
    _began = false;
    _update(buffering: true, playing: _wantsPlay, position: from);
    _breakDelay?.cancel();
    if (delay == Duration.zero) {
      unawaited(loadVideo('', _wantsPlay, startPosition: from));
    } else {
      _breakDelay = Timer(delay, () => loadVideo('', _wantsPlay, startPosition: _askedAt));
    }
    return true;
  }

  void _giveUp(String why) {
    _log.warning('Nothing "$deviceName" plays: $why');
    _still.stops();
    _loaded = false;
    _loading = false;
    _update(buffering: false, playing: false, error: true);
  }

  void _signalEnded(String why) {
    if (_ended || _closed) return;
    _ended = true;
    _load++;
    _loaded = false;
    _loading = false;
    _stopWatches();
    _breakDelay?.cancel();
    _seekDelay?.cancel();
    _log.info('Session ended: $why');
    onSessionEnded?.call();
  }

  @override
  Future<void> play() async {
    _wantsPlay = true;
    _commandedAt = time.clock.now();
    _still.commanded();
    _askedWhileLoading = !_settled;
    if (!_loaded && !_loading && lastState.error) {
      // Nothing is on the device any more: from where it was, afresh.
      _retries.tryAfresh();
      _restartedAt = null;
      return loadVideo('', true, startPosition: lastState.position);
    }
    if (_loading) _update(playing: true);
    if (!_loaded) return;
    if (_mayBeCovered) {
      if (_link.canRestart) return loadVideo('', true, startPosition: _seekTarget ?? lastState.position);
      _restartOwed = true;
    }
    _update(playing: true);
    await _link.play();
  }

  @override
  Future<void> pause() async {
    _wantsPlay = false;
    _commandedAt = time.clock.now();
    _still.commanded();
    _askedWhileLoading = !_settled;
    if (_loading) _update(playing: false);
    if (!_loaded) return;
    _update(playing: false);
    await _link.pause();
  }

  @override
  Future<void> playOrPause() => lastState.playing ? pause() : play();

  @override
  Future<void> stop() async {
    _load++;
    _still.stops();
    _stopWatches();
    _breakDelay?.cancel();
    _seekDelay?.cancel();
    final loaded = _loaded;
    _loaded = false;
    _loading = false;
    _update(playing: false, buffering: false);
    if (!loaded) return;
    final load = _load;
    unawaited(
      _link.stop().then((_) {
        // What was put on since sees to it once it plays.
        if (load == _load && !_closed && !_outOfReach) unawaited(_ladder.conversions?.over());
      }, onError: (Object error) => _log.warning('The device was not stopped: $error')),
    );
  }

  @override
  Future<void> seek(Duration position) async {
    if (!_loaded && !_loading) return;
    final target = position < Duration.zero ? Duration.zero : position;
    _seekTarget = target;
    _update(position: target, buffering: true);
    _seekDelay?.cancel();
    // A conversion is not seekable: it starts again at the target, once the
    // presses have settled.
    final converted = !(_handed?.canSeek ?? true);
    _seekDelay = Timer(Duration(milliseconds: converted ? 700 : 150), () async {
      _seekTarget = null;
      if ((!_loaded && !_loading) || _closed) return;
      if (converted || !_loaded) {
        await loadVideo('', _wantsPlay, startPosition: target);
      } else {
        _startedAt = target;
        _askedAt = target;
        _seekedTo = target;
        _seekedFrom = _lastSaid;
        _seekedAt = time.clock.now();
        _standstill.reset();
        if (!_settled) _seekOwed = target;
        await _link.seek(target);
      }
    });
  }

  @override
  Future<void> setVolume(double volume) => _link.setVolume((volume / 100).clamp(0.0, 1.0));

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> loop(bool loop) async {}

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _audioStreamIndex ?? -1;
    if (model.index != _audioStreamIndex) {
      _audioStreamIndex = model.index;
      await _reload();
    }
    return model.index;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _subtitleStreamIndex ?? -1;
    final before = _subtitleStreamIndex;
    if (model.index == before) return model.index;
    _subtitleStreamIndex = model.index;
    _subtitlePicked = true;
    // Off is the one change the device makes itself.
    if (model.index < 0 && _hasSubtitleTrack && _loaded) {
      _hideOnceSettled = !_settled;
      if (_settled) await _link.showSubtitles(false);
    } else if (await _showsLoadedText(model.index)) {
      return model.index;
    } else if (model.index >= 0 || (before ?? -1) >= 0) {
      await _reload();
    }
    return model.index;
  }

  /// The track of the text the film went out with, which the device keeps
  /// while it is off.
  int? _textTrack;

  /// Puts that text back on where it is still the one for [index]. A file
  /// corrected or replaced meanwhile takes a load.
  Future<bool> _showsLoadedText(int index) async {
    if (index < 0 || !_loaded || !_hasSubtitleTrack || _textTrack != index) return false;
    final load = _load;
    final text = await subtitleBuilder?.call(index);
    // Something picked or loaded meanwhile has the say.
    if (load != _load || _closed || _subtitleStreamIndex != index) return true;
    if (text == null || text.url != _proxy.subtitleUpstreamUrl || text.text != _proxy.subtitleText) return false;
    _hideOnceSettled = false;
    if (_settled) await _link.showSubtitles(true);
    return true;
  }

  @override
  void updateTrackSelection({int? audioStreamIndex, int? subtitleStreamIndex, int? maxBitrate}) {
    _ladder.newItem();
    _retries.newItem();
    _maxBitrate = maxBitrate;
    _audioStreamIndex = audioStreamIndex;
    _subtitleStreamIndex = subtitleStreamIndex;
    _subtitlePicked = false;
  }

  @override
  void applySubtitleSettings(SubtitleSettingsModel settings) {
    if (settings == _subtitleStyle) return;
    _subtitleStyle = settings;
    if (_loaded && _hasSubtitleTrack) unawaited(_link.styleSubtitles(receiverTextTrackStyle(settings)));
  }

  Future<void> setMaxBitrate(int? maxBitrate) async {
    if (_maxBitrate == maxBitrate) return;
    _maxBitrate = maxBitrate;
    await _reload();
  }

  Future<void> _reload() async {
    // Also while the stream before is still on its way, which has the old
    // choice in it.
    if (_loaded || _loading) await loadVideo('', _wantsPlay, startPosition: _seekTarget ?? lastState.position);
  }

  @override
  Future<Uint8List?> takeScreenshot() async => null;

  @override
  Widget? subtitles(bool showOverlay, {GlobalKey? controlsKey}) => null;

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) =>
      CastingPlaceholder(key: key, deviceName: deviceName, image: image);

  @override
  Future<void> leave() => dispose();

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _load++;
    _stopWatches();
    _breakDelay?.cancel();
    _seekDelay?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    // Not when someone else took the device: theirs would stop.
    await _link.close(stopReceiver: !_ended);
    await _proxy.stop();
    await _states.close();
    // What goes through this app ends with it; the rest may play on out there.
    final direct = _direct != null || _feed.value == RemoteFeed.direct;
    await _ladder.conversions?.over(mayPlayOn: direct && _outOfReach, close: true);
  }
}
