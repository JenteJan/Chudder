import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier, listEquals, visibleForTesting;
import 'package:flutter/material.dart';

import 'package:clock/clock.dart';
import 'package:logging/logging.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/screens/video_player/components/casting_placeholder.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/jellyfin_session_target.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';
import 'package:chudder/wrappers/players/remote_follow.dart';

final _log = Logger('Cast.session');

/// How this app talks to another Jellyfin app through the server: the
/// commands go out over REST, and what that app plays comes back as the
/// server sees its session.
abstract class JellyfinSessionLink {
  /// The target's session each time the server says something about it; null
  /// once the server no longer lists it (the app signed out or went away).
  Stream<SessionInfoDto?> get updates;

  /// `PlayNow` with [itemIds], from [startIndex] at [startPosition].
  Future<void> play({
    required List<String> itemIds,
    int startIndex = 0,
    Duration startPosition = Duration.zero,
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
  });

  /// A play-state command: `Pause`, `Unpause`, `Stop`, `Seek` (with [seekTo]),
  /// `NextTrack`, `PreviousTrack`.
  Future<void> playstate(PlaystateCommand command, {Duration? seekTo});

  /// A general command (`SetVolume`, `SetAudioStreamIndex`, ...) with its
  /// arguments, which the server carries as strings.
  Future<void> command(GeneralCommandType command, [Map<String, String> arguments = const {}]);

  /// Stops listening; nothing is sent to the target.
  Future<void> close();
}

/// Plays on another Jellyfin app of the account - a computer, a phone, a
/// browser, a television, another Chudder - by remote control through the
/// server, behind the same controls as a cast.
///
/// That app plays the item from the server itself and reports its own
/// progress, so this one stays quiet ([reportsOwnProgress]) and can leave it
/// playing. What it plays is followed from its session on the server.
class JellyfinSessionPlayer extends BasePlayer implements ServerItemPlayer, StepsVolume {
  JellyfinSessionPlayer(this.link, this.target, {required this.onSessionEnded}) {
    _noteCommands(target);
  }

  final JellyfinSessionLink link;
  final JellyfinSessionTarget target;

  /// Called once when the session ends without this app asking: the app there
  /// stopped what it played before the end, or went away.
  final void Function() onSessionEnded;

  @override
  Future<void> Function(String itemId)? onReceiverChangedItem;

  @override
  final reportedTracks = ReportedTracks();

  @override
  String get deviceName => target.deviceName;

  @override
  bool get reportsOwnProgress => true;

  @override
  bool get canLeavePlaying => true;

  @override
  bool? get transcoding => null;

  final _volumeControl = ValueNotifier(RemoteVolumeControl.unknown);

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _volumeControl;

  /// The commands the app there says it takes now. It may say otherwise while
  /// it plays: a television passing surround sound on as it is has no volume
  /// to set until the film is over.
  void _noteCommands(JellyfinSessionTarget now) {
    _takes = now;
    _volumeControl.value = now.supports(GeneralCommandType.setvolume)
        ? RemoteVolumeControl.adjustable
        : now.supports(GeneralCommandType.volumeup) && now.supports(GeneralCommandType.volumedown)
        ? RemoteVolumeControl.steps
        : RemoteVolumeControl.fixed;
  }

  late JellyfinSessionTarget _takes;

  int? _volumeLevel;

  @override
  int? get remoteVolumeLevel => _volumeLevel;

  final StreamController<PlayerState> _stateController = StreamController.broadcast();
  StreamSubscription<SessionInfoDto?>? _updates;

  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  // What is to play, from [updateItem].
  Map<String, dynamic> _itemStub = const {};
  String? _mediaSourceId;
  int? _audioStreamIndex;
  int? _subtitleStreamIndex;
  ImageProvider? _image;
  List<String> _upcoming = const [];

  /// The ids last sent, in order: the app there works through them itself.
  List<String> _sentPlaylist = const [];

  /// From a PlayNow until the app reports that item: what it says before then
  /// is about whatever it played before.
  bool _awaitingStart = false;
  Timer? _startWatchdog;

  /// How long the app gets to start what it was sent.
  @visibleForTesting
  Duration startDeadline = const Duration(seconds: 40);

  String? _nowPlayingItemId;
  Completer<String?>? _nowPlayingWaiter;
  bool _seenFirstUpdate = false;

  /// Whether it has played anything since being picked: before that, playing
  /// nothing is just how it is, not a stop.
  bool _sawPlaying = false;

  /// Whether the server's last word had the app on its list at all.
  bool _listed = true;

  /// How long it has to stay without an item (or off the server's list)
  /// before that counts as stopped there. An app going on to the next item
  /// can report the stop of the one it left after the start of the new one,
  /// and the server then has it playing nothing until its next progress
  /// report, some ten seconds later.
  @visibleForTesting
  Duration stopGrace = const Duration(seconds: 12);
  Timer? _stoppedThere;

  /// The same at the end of an item with more behind it: loading the next one
  /// may take the app there a while.
  @visibleForTesting
  Duration nextItemGrace = const Duration(seconds: 30);

  /// Following the app there when it moves on to another item by itself.
  final _follower = RemoteItemFollower();

  // Tracks the app here would have played an item with that the app there
  // started by itself, to check against what it reports (see
  // [checkReceiverTracks]).
  String? _trackCheckItem;
  int? _wantedAudio;
  int? _wantedSubtitle;

  // The same clock as the cast receiver's: the session says where it is
  // every second or two, and the clock runs on between.
  late final _position = RemotePositionClock((position) {
    lastState = lastState.update(position: position);
    _emit();
  });

  /// Until then the session's own position is not taken: a seek sent from
  /// here takes a report or two to show there.
  DateTime? _holdPositionUntil;

  /// Paused or played from here, and until when what the session says
  /// otherwise is not taken: it repeats the app's last report, from before the
  /// press, and the button flipped back for a moment.
  bool? _wantedPlaying;
  DateTime? _holdPlayingUntil;

  void _holdPlaying(bool playing) {
    _wantedPlaying = playing;
    _holdPlayingUntil = clock.now().add(const Duration(seconds: 3));
  }

  bool _sessionEnded = false;
  bool _completedSignaled = false;
  bool _closed = false;

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async {
    _updates = link.updates.listen(_onUpdate);
  }

  @override
  Future<void> open(BuildContext context) async {}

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
    _follower.pointedAt(_itemStub['Id'], itemStub['Id']);
    _itemStub = itemStub;
    _mediaSourceId = mediaSourceId;
    _audioStreamIndex = audioStreamIndex;
    _subtitleStreamIndex = subtitleStreamIndex;
    _image = image;
    _upcoming = _idsOf(upcoming);
  }

  static List<String> _idsOf(List<Map<String, dynamic>> items) => [
    for (final item in items)
      if (item['Id'] is String) item['Id'] as String,
  ];

  @override
  Future<void> Function()? onQueueOutdated;

  @override
  void updateUpcoming(List<Map<String, dynamic>> upcoming) {
    final ids = _idsOf(upcoming);
    if (listEquals(ids, _upcoming)) return;
    _upcoming = ids;
    _follower.queueChanged = true;
  }

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    final id = _itemStub['Id'];
    // Connected with nothing to play: the controls follow what it plays.
    if (id is! String) return;
    _completedSignaled = false;
    _awaitingStart = true;
    _wantedPlaying = null;
    _position.set(startPosition);
    lastState = lastState.update(
      playing: play,
      buffering: true,
      position: startPosition,
      completed: false,
      error: false,
    );
    _emit();
    _awaitStart();
    await _sendPlayNow(id, startPosition);
  }

  /// A PlayNow is on its way: what the app reports is about the item it
  /// played before until it reports this one, or until [startDeadline].
  void _awaitStart() {
    _awaitingStart = true;
    _startWatchdog?.cancel();
    _startWatchdog = Timer(startDeadline, _startTimedOut);
  }

  Future<void> _sendPlayNow(String id, Duration startPosition) async {
    reportedTracks.sent();
    _sentPlaylist = [id, ..._upcoming.where((upcoming) => upcoming != id)];
    _follower.queueChanged = false;
    _log.info('PlayNow → "$deviceName" (item $id at ${startPosition.inSeconds}s, ${_sentPlaylist.length - 1} queued)');
    await _guard(
      'PlayNow',
      () => link.play(
        itemIds: _sentPlaylist,
        startPosition: startPosition,
        mediaSourceId: _mediaSourceId,
        audioStreamIndex: _audioStreamIndex,
        subtitleStreamIndex: _subtitleStreamIndex ?? -1,
      ),
    );
  }

  void _startTimedOut() {
    if (!_awaitingStart || _closed) return;
    _awaitingStart = false;
    _log.warning('"$deviceName" never started what it was sent');
    lastState = lastState.update(buffering: false, playing: false, error: true);
    _emit();
    _syncTicker();
  }

  @override
  Future<void> play() async {
    _position.set(lastState.position);
    lastState = lastState.update(playing: true);
    _emit();
    _syncTicker();
    // A PlayNow on its way starts it anyway; an Unpause then is noise.
    if (_awaitingStart) return;
    _holdPlaying(true);
    await _guard('Unpause', () => link.playstate(PlaystateCommand.unpause));
  }

  @override
  Future<void> pause() async {
    _position.set(lastState.position);
    lastState = lastState.update(playing: false);
    _emit();
    _syncTicker();
    _holdPlaying(false);
    await _guard('Pause', () => link.playstate(PlaystateCommand.pause));
  }

  @override
  Future<void> playOrPause() => lastState.playing ? pause() : play();

  /// Stops what plays there; the controls stay connected.
  @override
  Future<void> stop() async {
    _awaitingStart = false;
    _startWatchdog?.cancel();
    _position.stop();
    _completedSignaled = true;
    await _guard('Stop', () => link.playstate(PlaystateCommand.stop));
  }

  @override
  Future<void> seek(Duration position) async {
    _position.set(position);
    _holdPositionUntil = DateTime.now().add(const Duration(seconds: 4));
    lastState = lastState.update(position: position);
    _emit();
    await _guard('Seek', () => link.playstate(PlaystateCommand.seek, seekTo: position));
  }

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _audioStreamIndex ?? -1;
    _audioStreamIndex = model.index;
    await _switchTrack(GeneralCommandType.setaudiostreamindex, model.index);
    return model.index;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _subtitleStreamIndex ?? -1;
    _subtitleStreamIndex = model.index;
    await _switchTrack(GeneralCommandType.setsubtitlestreamindex, model.index);
    return model.index;
  }

  /// Switches a track in place where the app takes the command, and otherwise
  /// starts the item again where it is with the new choice.
  Future<void> _switchTrack(GeneralCommandType command, int index) async {
    if (_takes.supports(command)) {
      reportedTracks.sent();
      await _guard(command.value!, () => link.command(command, {'Index': '$index'}));
      return;
    }
    final id = _itemStub['Id'];
    if (id is! String) return;
    _log.info('"$deviceName" takes no ${command.value}; starting the item again with it');
    // Loading until it reports the item again, and no longer than a first
    // start may take: the controls could otherwise stay on loading for good.
    _awaitStart();
    _holdPositionUntil = null;
    await _sendPlayNow(id, lastState.position);
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_volumeControl.value != RemoteVolumeControl.adjustable) return;
    final level = volume.round().clamp(0, 100);
    _volumeLevel = level;
    _volumeToSend = level;
    if (_sendingVolume) return;
    _sendingVolume = true;
    try {
      while (_volumeToSend != null) {
        final next = _volumeToSend;
        _volumeToSend = null;
        await _guard('SetVolume', () => link.command(GeneralCommandType.setvolume, {'Volume': '$next'}));
      }
    } finally {
      _sendingVolume = false;
    }
  }

  /// One volume on its way at a time, then the latest: a drag of the slider
  /// sent a request every few milliseconds, which could arrive in any order,
  /// and an earlier level had the last word.
  int? _volumeToSend;
  bool _sendingVolume = false;

  /// Steps still to send, up or down: one at a time, as a key held down asks
  /// for them faster than they go over. No more than [_mostSteps] wait, or the
  /// volume went on moving long after the key was let go.
  int _stepsToSend = 0;
  bool _sendingSteps = false;
  static const _mostSteps = 3;

  @override
  Future<void> stepVolume({required bool up}) async {
    if (_volumeControl.value != RemoteVolumeControl.steps) return;
    // The other way: what was still to come is taken back.
    if (_stepsToSend != 0 && up != _stepsToSend > 0) _stepsToSend = 0;
    _stepsToSend = (_stepsToSend + (up ? 1 : -1)).clamp(-_mostSteps, _mostSteps);
    if (_sendingSteps) return;
    _sendingSteps = true;
    try {
      while (_stepsToSend != 0 && !_closed) {
        final command = _stepsToSend > 0 ? GeneralCommandType.volumeup : GeneralCommandType.volumedown;
        _stepsToSend -= _stepsToSend.sign;
        await _guard(command.value!, () => link.command(command));
      }
    } finally {
      _sendingSteps = false;
    }
  }

  // Nothing to say the speed with.
  @override
  bool get supportsPlaybackRate => false;

  @override
  bool get takesQuality => false;

  @override
  bool get canTurnAudioOff => _takes.supports(GeneralCommandType.setaudiostreamindex);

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

  @override
  void checkReceiverTracks() {
    _trackCheckItem = '${_itemStub['Id']}';
    _wantedAudio = _audioStreamIndex;
    _wantedSubtitle = _subtitleStreamIndex;
  }

  /// The app there picked its own tracks for an item it moved on to; where
  /// it takes the commands, it is given the ones this app shows instead.
  void _matchTracks(PlayerStateInfo playState) {
    _trackCheckItem = null;
    reportedTracks.sent();
    final audio = _wantedAudio;
    if (audio != null &&
        audio != playState.audioStreamIndex &&
        _takes.supports(GeneralCommandType.setaudiostreamindex)) {
      unawaited(
        _guard('SetAudioStreamIndex', () => link.command(GeneralCommandType.setaudiostreamindex, {'Index': '$audio'})),
      );
    }
    final subtitle = _wantedSubtitle ?? -1;
    if (_wantedSubtitle != null &&
        subtitle != (playState.subtitleStreamIndex ?? -1) &&
        _takes.supports(GeneralCommandType.setsubtitlestreamindex)) {
      unawaited(
        _guard(
          'SetSubtitleStreamIndex',
          () => link.command(GeneralCommandType.setsubtitlestreamindex, {'Index': '$subtitle'}),
        ),
      );
    }
  }

  @override
  Future<String?> waitForNowPlayingItem(Duration timeout) async {
    if (_seenFirstUpdate) return _nowPlayingItemId;
    final waiter = _nowPlayingWaiter ??= Completer<String?>();
    try {
      return await waiter.future.timeout(timeout);
    } on TimeoutException {
      return null;
    }
  }

  void _onUpdate(SessionInfoDto? session) {
    if (_closed) return;
    if (session == null) {
      _nowPlayingItemId = null;
      _listed = false;
      _endUnlessBack();
      return;
    }
    _listed = true;
    if (session.supportedCommands != null) _noteCommands(JellyfinSessionTarget.fromSession(session));
    final itemId = session.nowPlayingItem?.id;
    if (itemId != null) {
      _sawPlaying = true;
      _stoppedThere?.cancel();
      _stoppedThere = null;
    }
    final playState = session.playState;
    final volume = playState?.volumeLevel;
    if (volume != null) _volumeLevel = playState?.isMuted == true ? 0 : volume.clamp(0, 100);

    final firstUpdate = !_seenFirstUpdate;
    _seenFirstUpdate = true;
    _nowPlayingItemId = itemId;
    final waiter = _nowPlayingWaiter;
    if (waiter != null && !waiter.isCompleted) waiter.complete(itemId);

    if (itemId == null) {
      _onNothingPlaying(firstUpdate);
      return;
    }

    final current = _itemStub['Id'];
    if (_awaitingStart) {
      // Still on whatever it played before the PlayNow landed.
      if (itemId != current) {
        _emitVolumeOnly();
        return;
      }
      _awaitingStart = false;
      _startWatchdog?.cancel();
      reportedTracks.sent();
    }
    if (itemId != current) {
      _follow(itemId);
      return;
    }

    if (_trackCheckItem == itemId && playState?.audioStreamIndex != null) _matchTracks(playState!);
    if (playState?.audioStreamIndex != null) _audioStreamIndex = playState!.audioStreamIndex;
    if (playState?.subtitleStreamIndex != null) _subtitleStreamIndex = playState!.subtitleStreamIndex;

    if (_trackCheckItem == null && playState != null) {
      reportedTracks.reported((
        itemId: itemId,
        mediaSourceId: playState.mediaSourceId,
        audio: playState.audioStreamIndex,
        subtitle: playState.subtitleStreamIndex,
      ));
    }

    final hold = _holdPositionUntil;
    final holding = hold != null && DateTime.now().isBefore(hold);
    final ticks = playState?.positionTicks;
    var position = !holding && ticks != null ? Duration(microseconds: ticks ~/ 10) : null;
    // A playing app reports every few seconds, and older servers repeat its
    // last report meanwhile: within a few seconds of the clock here, the
    // clock runs on rather than jumping back and forth.
    var playing = !(playState?.isPaused ?? false);
    if (_wantedPlaying case final wanted?) {
      if (playing == wanted || !clock.now().isBefore(_holdPlayingUntil!)) {
        _wantedPlaying = null;
      } else {
        playing = wanted;
        position = null;
      }
    }
    if (position != null &&
        playing &&
        lastState.playing &&
        !lastState.buffering &&
        (position - _clock).abs() < const Duration(seconds: 4)) {
      position = null;
    }
    if (position != null) _position.set(position);
    final runtime = session.nowPlayingItem?.runTimeTicks;
    lastState = lastState.update(
      playing: playing,
      buffering: false,
      error: false,
      position: position,
      duration: runtime != null && runtime > 0 ? Duration(microseconds: runtime ~/ 10) : null,
    );
    _emit();
    _syncTicker();
  }

  /// The session plays nothing. Right after connecting that is just how it
  /// is; after playing it means the item ended or was stopped there.
  void _onNothingPlaying(bool firstUpdate) {
    if (firstUpdate || !_sawPlaying || _awaitingStart || _completedSignaled || _sessionEnded) {
      _emitVolumeOnly();
      return;
    }
    if (!_reachedEnd()) {
      _endUnlessBack();
      return;
    }
    _position.stop();
    final index = _sentPlaylist.indexOf('${_itemStub['Id']}');
    final queued = index >= 0 && index < _sentPlaylist.length - 1;
    if (queued) {
      // It moves on to the next one itself; following that happens on its
      // report. Shown as loading meanwhile.
      lastState = lastState.update(buffering: true);
      _emit();
      _endUnlessBack(after: nextItemGrace);
      return;
    }
    _completedSignaled = true;
    _log.info('"$deviceName" reached the end of the item');
    lastState = lastState.update(playing: false, buffering: false, completed: true);
    _emit();
  }

  /// Ends the control once the app has stayed off the server's list, or
  /// without the item it was playing, for [after] - unless something
  /// here started it again meanwhile.
  void _endUnlessBack({Duration? after}) {
    if (_stoppedThere != null || _sessionEnded || _closed) return;
    _stoppedThere = Timer(after ?? stopGrace, () {
      _stoppedThere = null;
      if (_closed) return;
      final stoppedThere = _sawPlaying && _nowPlayingItemId == null && !_awaitingStart && !_completedSignaled;
      final why = !_listed ? 'the app went away' : (stoppedThere ? 'playback was stopped there' : null);
      if (why == null) return;
      _position.stop();
      lastState = lastState.update(playing: false, buffering: false);
      _emit();
      _signalSessionEnded(why);
    });
  }

  void _follow(String itemId) {
    if (!_follower.wants(itemId)) return;
    final follow = onReceiverChangedItem;
    if (follow == null) return;
    final outdated = _follower.isOutdated(
      itemId,
      current: _itemStub['Id'],
      sent: _sentPlaylist,
      next: _upcoming.firstOrNull,
    );
    final goOn = outdated ? onQueueOutdated : null;
    _log.info('"$deviceName" moved on to item $itemId - ${goOn == null ? 'following' : 'the queue here says otherwise'}');
    _completedSignaled = false;
    _wantedPlaying = null;
    _follower.follow(
      itemId,
      goOn == null ? follow : (_) => goOn(),
      onError: (error) => _log.warning('Could not follow "$deviceName" to $itemId: $error'),
      closed: () => _closed,
    );
  }

  bool _reachedEnd() {
    final total = lastState.duration;
    final position = lastState.position;
    if (total <= Duration.zero || position <= Duration.zero) return false;
    return (total - position) <= const Duration(seconds: 30);
  }

  void _signalSessionEnded(String why) {
    if (_sessionEnded || _closed) return;
    _sessionEnded = true;
    _log.info('Remote control of "$deviceName" ended ($why)');
    onSessionEnded();
  }

  void _emitVolumeOnly() {
    lastState = lastState.update();
    _emit();
  }

  void _emit() {
    if (!_stateController.isClosed) _stateController.add(lastState);
  }

  /// Where the clock here has it now.
  Duration get _clock => _position.now(playing: lastState.playing);

  void _syncTicker() => _position.run(lastState.playing && !_closed && !_awaitingStart);

  Future<void> _guard(String what, Future<void> Function() send) async {
    if (_closed) return;
    _log.info('→ $what "$deviceName"');
    try {
      await send();
    } catch (error) {
      _log.warning('Could not send $what to "$deviceName": $error');
    }
  }

  /// Stops it there, unless it already ended there by itself.
  @override
  Future<void> dispose() => _close(stopThere: !_sessionEnded && !_completedSignaled);

  /// Lets go of it and leaves it playing.
  @override
  Future<void> leave() => _close(stopThere: false);

  Future<void> _close({required bool stopThere}) async {
    if (_closed) return;
    if (stopThere && (_nowPlayingItemId != null || _awaitingStart)) {
      await _guard('Stop', () => link.playstate(PlaystateCommand.stop));
    }
    _closed = true;
    _startWatchdog?.cancel();
    _stoppedThere?.cancel();
    _position.stop();
    _follower.dispose();
    await _updates?.cancel();
    await link.close();
    if (!_stateController.isClosed) await _stateController.close();
    _log.info(stopThere ? 'Stopped "$deviceName"' : 'Left "$deviceName" playing');
  }
}
