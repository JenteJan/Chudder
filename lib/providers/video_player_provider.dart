import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'package:clock/clock.dart';

import 'package:chudder/providers/adaptive_quality_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/watched_languages_provider.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/next_item_prepare.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/sleep_timer_provider.dart';
import 'package:chudder/providers/stream_return.dart';
import 'package:chudder/providers/sync/download_hold_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/src/video_player_helper.g.dart' show PlaybackChangeSource, SyncPlayCommandType;
import 'package:chudder/util/media_keys.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/screen_rate_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart' as logging;
import 'package:path/path.dart' as p;

final mediaPlaybackProvider = StateProvider<MediaPlaybackModel>((ref) => MediaPlaybackModel());

final playBackModel = StateProvider<PlaybackModel?>((ref) => null);

/// Whether an item that is opening has played, by the player's report
/// [value]: playing, no longer buffering and of a known length - or, should a
/// report of that be missed, a second of it played since [firstPosition],
/// the first position reported after the open.
bool openingHasPlayed(PlayerState value, Duration firstPosition) {
  if (!value.playing) return false;
  if (!value.buffering && value.duration > Duration.zero) return true;
  return value.position - firstPosition >= const Duration(seconds: 1);
}

final isVideoPlayerRouteOpenProvider = StateProvider<bool>((ref) => false);

/// A player page opened before what it is for could be loaded: the page
/// comes up at once, its artwork and a spinner standing in for a loading
/// card over the page it was picked from.
class PlayerOpening {
  const PlayerOpening(this.item, {this.replacing});

  /// What is on its way; null when that is not known yet (the first of a
  /// shuffled library).
  final ItemBaseModel? item;

  /// What was playing when the page opened, minimized, and plays on (paused)
  /// until what is coming is ready to take its place.
  final PlaybackModel? replacing;
}

/// What the player page was opened for before it could be loaded.
final playerOpeningProvider = StateProvider<PlayerOpening?>((ref) => null);

/// Whether the player page stands open ahead of what it was opened for: an
/// opening whose model has not replaced what played before (or nothing).
final playerWaitingProvider = Provider<bool>((ref) {
  final opening = ref.watch(playerOpeningProvider);
  if (opening == null) return false;
  final model = ref.watch(playBackModel);
  return model == null || identical(model, opening.replacing);
});

/// Whether the full-screen player's picture is on its way - growing out of a
/// minimized surface or shrinking back into one. The surfaces sit above the
/// player's route, so the one the picture is heading for keeps its place but
/// draws nothing until it lands; a second copy of the picture over the one in
/// flight gave the whole thing away.
final videoPictureInFlightProvider = StateProvider<bool>((ref) => false);

/// Action the next-up card offers while it is on screen, registered by the
/// video player overlay so a hardware media button can start the next item
/// instead of toggling playback.
final nextUpPlayNowProvider = StateProvider<VoidCallback?>((ref) => null);

enum ScreenshotResult {
  saved,

  /// No download folder to keep it in has been chosen.
  noFolder,
  failed,
}

/// Lands in the diagnostics file beside the SyncPlay traces.
final _playbackLog = logging.Logger('Playback');

final videoPlayerProvider = StateNotifierProvider<VideoPlayerNotifier, MediaControlsWrapper>((ref) {
  final videoPlayer = VideoPlayerNotifier(ref);
  videoPlayer.init();
  // Tallies the languages of what plays, for the language pickers.
  ref.read(watchedLanguagesProvider);
  // Steps a stalling stream's quality down and back up.
  ref.read(adaptiveQualityProvider);
  // Has the downloads wait while a film runs short.
  ref.read(downloadHoldProvider);
  // Notes the presses "Are you still watching?" goes by.
  ref.read(viewerPresenceProvider);
  // Holds the film's rate on the screen for the session, not per file.
  ref.read(screenRateSessionProvider);
  return videoPlayer;
});

class VideoPlayerNotifier extends StateNotifier<MediaControlsWrapper> {
  /// How long the player takes to advance after being told to play, as an
  /// estimate that follows what it measures. Starts at a typical cold start;
  /// each measured start moves it a third of the way to the new value. Too
  /// high costs more than too low: a desktop starts in some 50 ms, and 300
  /// here brought every early resume out a quarter of a second ahead.
  int _startLatencyMs = 150;
  DateTime? _playRequestedAt;
  Duration _positionAtPlayRequest = Duration.zero;

  void _measureStartLatency(bool playing, Duration position) {
    final requestedAt = _playRequestedAt;
    if (requestedAt == null) return;
    final since = clock.now().difference(requestedAt);
    if (playing && position > _positionAtPlayRequest + const Duration(milliseconds: 40)) {
      _playRequestedAt = null;
      // Next to nothing is not a start: it is a position that was stale when
      // play was asked for and caught up at once. mpv on a desktop really does
      // start in under 20 ms, though. And nothing that is only a start takes
      // a second; that was a seek.
      // Less the 40 ms of film it had to play to be seen moving.
      final latency = since.inMilliseconds - 40;
      if (latency < 5 || latency > 1000) return;
      _startLatencyMs = (_startLatencyMs * 2 + latency) ~/ 3;
      _playbackLog.info('start latency ${latency}ms; estimate now ${_startLatencyMs}ms');
    } else if (since > const Duration(seconds: 3)) {
      _playRequestedAt = null;
    }
  }

  VideoPlayerNotifier(this.ref) : super(MediaControlsWrapper(ref: ref)) {
    state.attachOwner(this);
  }

  bool _playerSwapped = false;

  /// The wrapper has another player behind it now: this device's in place of
  /// a television's, or the other way round. It is still the same wrapper, so
  /// nothing on screen would hear of it: a cast that ended by itself left its
  /// page up over a film that was back here, paused.
  void playerSwapped() {
    if (!mounted) return;
    _playerSwapped = true;
    state = state;
    _playerSwapped = false;
  }

  @override
  bool updateShouldNotify(MediaControlsWrapper old, MediaControlsWrapper current) =>
      _playerSwapped || super.updateShouldNotify(old, current);

  /// Every wrapper this holds knows it, so it never reads its own provider.
  @override
  set state(MediaControlsWrapper value) {
    value.attachOwner(this);
    super.state = value;
  }

  final Ref ref;

  List<StreamSubscription> subscriptions = [];

  /// Plays on through the server when the player could not play a file as
  /// it is; see [_onPlaybackFailure].
  late final PlaybackRecovery recovery = PlaybackRecovery(
    reload: (attempt) => ref.read(playbackModelHelper).recoverPlayback(attempt),
    onStep: (_) => _showRecoveryNotice(),
    onSettled: _onRecoverySettled,
  );

  /// Gets a film back whose connection broke; see [_onBrokeOff].
  late final StreamReturn _streamReturn = StreamReturn(
    attempt: _bringBack,
    onGivenUp: () {
      final failure = _brokeOff;
      if (failure != null) _showPlaybackError(failure.asGivenUp());
    },
  );

  /// The break being seen to, and the item it was in.
  PlaybackFailure? _brokeOff;
  String? _brokeOffItem;

  /// The server did not answer since it broke off.
  bool _awayInBreak = false;

  /// How often a return ended in each kind of failure (see [_mayPass]).
  final Map<PlaybackFailureKind, int> _failedReturns = {};

  /// The load that is to get it back has not played yet.
  bool _returning = false;

  /// The connection of a film that was playing broke: it is asked of the
  /// server again, as it was, from where it stands. Not a step down of
  /// [recovery]: nothing is wrong with the file.
  void _onBrokeOff(PlaybackModel model, PlaybackFailure failure) {
    final position = failure.position ?? playbackState.position;
    final mayComeBack = _streamReturn.isBreak(model.item.id, position, cleanEnd: failure.cleanEnd);
    if (state.brokenOff && !mayComeBack) {
      _playbackLog.info('the file ends at $position, short of its length');
      state.endAtBreak();
      return;
    }
    _loadStart = position;
    _brokeOff = failure;
    _brokeOffItem = model.item.id;
    unawaited(_streamReturn.start());
  }

  /// What a server that is only just back says of a film that played before,
  /// and how often that is waited out: what keeps coming is the film's, and
  /// each try can start a conversion. The network has the tries of
  /// [_streamReturn].
  static const _mayPass = {
    PlaybackFailureKind.network: StreamReturn.maxTries,
    PlaybackFailureKind.serverError: 10,
    PlaybackFailureKind.unknown: 4,
  };

  bool _waitedOut(PlaybackFailureKind kind) {
    final times = _failedReturns.update(kind, (times) => times + 1, ifAbsent: () => 1);
    return times <= (_mayPass[kind] ?? 0);
  }

  Future<ReturnTry> _bringBack() async {
    // As it stood before this try, which itself is no reason for it.
    final returning = _returning;
    bool stillBroken() {
      if (!mounted || state.isCasting || ref.read(playBackModel)?.item.id != _brokeOffItem) return false;
      // Dead without an end: mpv waits on it yet, and may play on after all.
      return state.brokenOff || returning || (playbackState.buffering && !playbackState.awaitingFirstFrame);
    }

    if (!stillBroken()) return ReturnTry.over;
    // Loading it again plays it. In a group the load waits for the group.
    if (!playbackState.playing && !_isSyncPlayActive) return ReturnTry.held;
    // Asked first, as that says no within seconds. Asked for the film, a
    // network that is gone without a word is waited on by the system, for
    // two minutes and more: well after it was back.
    if (!await ref.read(connectivityStatusProvider.notifier).serverAnswers()) {
      _awayInBreak = true;
      return ReturnTry.notYet;
    }
    if (_awayInBreak) {
      // The connections kept from before are dead, and would be waited on.
      _awayInBreak = false;
      ConnectivityStatus.retireConnections();
    }
    if (!stillBroken()) return ReturnTry.over;
    // A return that did not open reads 0:00.
    final stands = state.lastState?.position ?? Duration.zero;
    final position = returning && stands < const Duration(seconds: 1) ? _loadStart : stands;
    _loadStart = position;
    _returning = true;
    var went = RecoveryOutcome.unavailable;
    try {
      went = await ref
          .read(playbackModelHelper)
          .playOn(position, isCurrent: () => stillBroken() && (_isSyncPlayActive || playbackState.playing));
    } finally {
      // Nothing was loaded: it stands as it stood.
      if (went != RecoveryOutcome.reloaded) _returning = returning;
    }
    return switch (went) {
      RecoveryOutcome.reloaded => ReturnTry.back,
      RecoveryOutcome.cancelled => stillBroken() ? ReturnTry.held : ReturnTry.over,
      _ => ReturnTry.notYet,
    };
  }

  /// Where the item loading now was opened: where a failure that never got
  /// as far as playing stood.
  Duration _loadStart = Duration.zero;

  /// A new item starts at the normal speed, on the player as on the screen.
  void _normalSpeed() {
    ref.read(playbackRateProvider.notifier).state = 1.0;
    unawaited(state.setSpeed(1.0));
  }

  /// Whether the open of the item loading now has been handed to the player,
  /// so what it reports is about this item (see [_noteFirstFrame]), and the
  /// first position it reported then.
  bool _watchFirstFrame = false;
  Duration? _firstFramePosition;

  late final mediaState = ref.read(mediaPlaybackProvider.notifier);

  MediaPlaybackModel get playbackState => ref.read(mediaPlaybackProvider);

  /// How many SyncPlay-driven actions are on the player right now. A count,
  /// not a flag: the callbacks overlap - a seek is still awaiting while the
  /// pause before it reports its position - and the first to finish used to
  /// clear it for the others.
  int _syncPlayActions = 0;

  bool get _syncPlayAction => _syncPlayActions > 0;

  /// Whether what is being done to the player right now comes from the group
  /// itself. Anything else that pauses or plays it while a group is active -
  /// a headset, a media key, the notification - is somebody's own doing.
  bool get syncPlayActionInFlight => _syncPlayAction;

  Future<T> _asSyncPlay<T>(Future<T> Function() action) async {
    _syncPlayActions++;
    try {
      return await action();
    } finally {
      _syncPlayActions--;
    }
  }

  /// Guards against a media session delivering one press as two events; a
  /// press this close behind the last is treated as a repeat of it.
  ///
  /// Deliberately short. An earlier, longer window existed to absorb Windows
  /// sending the same key through both SMTC and the focused window, but the
  /// two can arrive further apart than any sane debounce - the in-app key
  /// handler was dropped instead, so only genuine duplicates land here.
  static const _mediaButtonDebounce = Duration(milliseconds: 120);

  DateTime? _lastMediaButtonPress;

  /// Too little of a segment left for skipping it to mean anything. Also
  /// absorbs a seek landing slightly short of the end on a keyframe.
  static const _segmentSkipFloor = Duration(seconds: 2);

  /// True while [loadPlaybackItem] is loading new media on behalf of a
  /// SyncPlay-driven flow (initial play or queue change). The buffering
  /// listener must not auto-report Ready/Buffering during this window:
  /// media-kit on web doesn't reliably emit `playing=true` synchronously
  /// with `buffering=false`, and the listener would race [loadPlaybackItem]
  /// with a stale `isPlaying: false` Ready that overrides the explicit
  /// `Ready(isPlaying: true)` we send when the load is complete.
  bool _isLoadingForSyncPlay = false;

  /// Cooldown period after SyncPlay command during which we don't auto-report ready
  static const _syncPlayCooldown = Duration(milliseconds: 500);

  /// Debounce before a spontaneous buffering blip is reported to the group.
  /// Reporting `Buffering` puts the whole group into `Waiting` and pauses
  /// everyone (spec behavior), so a sub-second stall on one peer's link
  /// shouldn't ripple out. Genuine stalls last longer than this and still
  /// pause the group; only brief blips are absorbed locally.
  static const _bufferReportDebounce = Duration(milliseconds: 400);
  Timer? _bufferReportDebounceTimer;
  bool _bufferingReportedToGroup = false;

  /// Check if SyncPlay is active
  bool get _isSyncPlayActive => ref.read(isSyncPlayActiveProvider);

  /// SyncPlay's state as of now. The provider's copy arrives through a stream,
  /// a turn later: read straight after a change, it still says what was.
  SyncPlayState get _groupNow => ref.read(syncPlayProvider.notifier).controller.state;

  /// True while a corrective SkipToSync seek is in progress. The seek forces a
  /// fresh buffer fill (expensive on a remote/transcoded stream); reporting
  /// that rebuffer would pause the whole group, so we suppress it â€” SyncPlay's
  /// own cooldown re-enables correction once the seek settles.
  bool get _isCorrectionSeekActive => _groupNow.correctionState.activeStrategy == SyncCorrectionStrategy.skipToSync;

  /// Whether player is reloading/buffering from SyncPlay perspective.
  bool get _isReloading => _groupNow.correctionState.playerIsBuffering;

  /// A reload of the item is under way, see [setReloading]. Not the same as
  /// [_isReloading], which a plain stall sets as well: going by that, a stall
  /// ended up reading as a reload at the very moment it had to be reported or
  /// the group released from it.
  bool _reloadInProgress = false;

  /// How many set-ups of what plays next are under way; see [whilePreparing].
  int _preparing = 0;

  /// Runs [setUp] - what is asked of the server before the player has what
  /// plays next: the next episode, a channel, a recovery step - as
  /// [MediaPlaybackModel.preparing], so every play button shows it loading
  /// rather than a pause it was never asked for. A load it starts takes over
  /// as the opening (MediaPlaybackModel.awaitingFirstFrame) before it ends.
  Future<T> whilePreparing<T>(Future<T> Function() setUp) async {
    if (_preparing++ == 0) mediaState.update((state) => state.copyWith(preparing: true));
    try {
      return await setUp();
    } finally {
      if (--_preparing == 0) mediaState.update((state) => state.copyWith(preparing: false));
    }
  }

  /// Check if we're in the SyncPlay cooldown period
  bool get _inSyncPlayCooldown {
    final lastCommandTime = _groupNow.lastCommandTime;
    if (lastCommandTime == null) {
      return false;
    }
    return clock.now().toUtc().difference(lastCommandTime) < _syncPlayCooldown;
  }

  /// The [init] under way, so that a load that comes meanwhile waits for it
  /// ([loadPlaybackItem]): a file opened with the app closed was loaded into
  /// no player at all, and never started.
  Future<void>? _settingUp;

  Future<void> init() {
    final settingUp = _init();
    _settingUp = settingUp;
    void done() {
      if (identical(_settingUp, settingUp)) _settingUp = null;
    }

    settingUp.then((_) => done(), onError: (_) => done());
    return settingUp;
  }

  Future<void> _init() async {
    // A play from the start: nothing of a recovery under way carries on, and
    // the file is tried as it is again.
    recovery.reset();
    // While casting, the app acts as a remote control: keep the cast player
    // alive and let loadPlaybackItem route the new item to the receiver
    // instead of resetting to a local player. SyncPlay must stay wired
    // through this (a group-driven item start calls init() too): re-register
    // its callbacks â€” idempotent â€” and make sure the state-stream feed
    // exists, which it won't be when the cast session was adopted without a
    // local playback ever having run.
    if (state.isCasting) {
      if (subscriptions.isEmpty) _subscribeToPlayerStream();
      _registerSyncPlayCallbacks();
      return;
    }

    final setupTimer = clock.stopwatch()..start();
    await state.stop();
    // The mpv context survives the teardown when it is what the next item
    // will use anyway; the wrapper's own subscriptions are still reset.
    await state.dispose(releasePlayer: !state.canReusePlayer);
    await state.init();
    _playbackLog.info('player set up in ${setupTimer.elapsedMilliseconds}ms');

    for (final s in subscriptions) {
      s.cancel();
    }
    subscriptions.clear();

    _bufferReportDebounceTimer?.cancel();
    _bufferReportDebounceTimer = null;
    _bufferingReportedToGroup = false;

    _subscribeToPlayerStream();

    // Register player callbacks with SyncPlay
    _registerSyncPlayCallbacks();

    // Listen to SyncPlay state changes for native player overlay
    _setupSyncPlayStateListener();
  }

  void _subscribeToPlayerStream() {
    final subscription = state.stateStream.listen((value) {
      // Infer SyncPlay user actions from native player state stream (reviewer request).
      if (value.changeSource == PlaybackChangeSource.user) {
        final prev = playbackState;
        // The jump first: a seek makes the player wait for film, and read as
        // a pause it stopped the group instead of taking it along.
        if ((value.position - prev.position).inSeconds.abs() > 2) {
          // It is there already. The group is told, and, for the server, a
          // paused film.
          if (_isSyncPlayActive || !value.playing) userSeek(value.position);
        } else if (value.playing != prev.playing) {
          if (value.playing) {
            userPlay();
          } else {
            userPause();
          }
        }
      }
      updateBuffering(value.buffering);
      updateBuffer(value.buffer);
      _measureStartLatency(value.playing, value.position);
      _noteFirstFrame(value);
      // Before the pause that comes with it, which is no pause then.
      if (value.completed != playbackState.completed) {
        mediaState.update((state) => state.copyWith(completed: value.completed));
      }
      updatePlaying(value.playing);
      updatePosition(value.position);
      updateDuration(value.duration);
      _noteEndOfFile(value.completed);
      _prepareNextNearTheEnd(value.position, value.duration);
    });

    subscriptions.add(subscription);
    subscriptions.add(state.failureStream.listen(_onPlaybackFailure));
  }

  /// The item opening has played: its controls may go (see
  /// [MediaPlaybackModel.awaitingFirstFrame] and [openingHasPlayed]).
  void _noteFirstFrame(PlayerState value) {
    if (!_watchFirstFrame || !playbackState.awaitingFirstFrame || !value.playing) return;
    final from = _firstFramePosition ??= value.position;
    if (!openingHasPlayed(value, from)) return;
    _watchFirstFrame = false;
    _returning = false;
    _failedReturns.clear();
    mediaState.update((state) => state.copyWith(awaitingFirstFrame: false));
  }

  /// A failure the player put a name to: a step down to the server's stream
  /// when that can help (see PlaybackRecovery), for a film or episode from
  /// the server played here. Not for music, a downloaded or local file, live
  /// TV, or while casting: when such a failure ends playback, the error
  /// shows at once (see [_showPlaybackError]), as it does once the server
  /// has nothing more to offer.
  void _onPlaybackFailure(PlaybackFailure failure) {
    final model = ref.read(playBackModel);
    if (model == null || state.isCasting || model.isAudioPlayback) return;
    if (failure.streamBroke) {
      _onBrokeOff(model, failure);
      return;
    }
    // The server answers again, but its stream does not open yet: still the
    // same break, and no end of it.
    if (_returning &&
        model.item.id == _brokeOffItem &&
        failure.endsPlayback &&
        _waitedOut(failure.kind)) {
      _onBrokeOff(model, PlaybackFailure.brokeOff(position: _loadStart, detail: failure.detail));
      return;
    }
    if (failure.kind == PlaybackFailureKind.videoOutput) {
      unawaited(_openAnotherWay(model, failure));
      return;
    }
    if (model is! DirectPlaybackModel && model is! TranscodePlaybackModel) {
      if (failureShowsError(failure, serverCanHelp: false)) _showPlaybackError(failure);
      return;
    }
    // How it ends is told to [_onRecoverySettled]: a failure that comes
    // while a step is loading waits for that step, and is seen to after it.
    unawaited(recovery.onFailure(
      failure,
      itemId: model.item.id,
      throughServer: model is TranscodePlaybackModel,
      startedAt: _loadStart,
    ));
  }

  /// The picture could not be drawn where the player tried (see
  /// PlaybackFailureKind.videoOutput): a player that draws the other way, and
  /// the film asked for anew, as what it can show may differ too.
  Future<void> _openAnotherWay(PlaybackModel model, PlaybackFailure failure) async {
    _playbackLog.warning('opening the film again with another video output: $failure');
    final position = failure.position;
    if (position != null && position > _loadStart) _loadStart = position;
    final start = _loadStart;
    await state.replaceLocalPlayer();
    if (ref.read(playBackModel)?.item.id != model.item.id) return;
    // In a group the film stays the group's: only the player changes.
    final opened = canRetryAfterError ? await retryAfterError() : await loadPlaybackItem(model, start);
    if (!opened) _showPlaybackError(failure);
  }

  /// A failure of a server item has been seen to: the error, once the
  /// recovery loaded nothing more and the failure ends playback.
  void _onRecoverySettled(PlaybackFailure failure, RecoveryOutcome? outcome) {
    _playbackLog.info('recovery after $failure: ${outcome?.name ?? 'no step'}');
    if (failureShowsError(failure, serverCanHelp: true, outcome: outcome)) _showPlaybackError(failure);
  }

  /// The item could not be played, and nothing more will be tried: the
  /// player says so, with a way back and another try, instead of loading on
  /// for ever.
  void _showPlaybackError(PlaybackFailure failure) {
    if (ref.read(playBackModel) == null) return;
    _playbackLog.warning('playback error shown: $failure');
    _watchFirstFrame = false;
    _returning = false;
    state.giveUpLoading();
    mediaState.update((value) => value.copyWith(errorPlaying: true, buffering: false, awaitingFirstFrame: false));
  }

  /// Whether [retryAfterError] can be offered: not in a group, whose loads
  /// the group makes, nor while casting.
  /// Nor for live TV, whose stream the stop of the failed one closes on the
  /// server: it is started again from the guide.
  bool get canRetryAfterError {
    final model = ref.read(playBackModel);
    return model != null && model is! TvPlaybackModel && !state.isCasting && !_isSyncPlayActive;
  }

  /// Whether what the cast device would not play can be sent to it once more.
  bool get canRetryOnCast {
    final model = ref.read(playBackModel);
    return model != null && model is! TvPlaybackModel && state.isCasting && !_isSyncPlayActive;
  }

  /// Sends the item to the cast device once more, from where it had got to.
  Future<void> retryOnCast() async {
    final model = ref.read(playBackModel);
    if (model == null || !canRetryOnCast) return;
    mediaState.update((value) => value.copyWith(errorPlaying: false, buffering: true));
    await state.loadVideo(model, state.lastState?.position ?? Duration.zero, true);
  }

  /// Plays the item that could not be played once more, from where it was to
  /// start, as a fresh start: the file as it is first, then the server's
  /// steps again. A local file is opened anew, a server item asked for anew.
  Future<bool> retryAfterError() async {
    final model = ref.read(playBackModel);
    if (model == null || !canRetryAfterError) return false;
    final start = _loadStart;
    recovery.reset();
    mediaState.update((value) => value.copyWith(errorPlaying: false, buffering: true, awaitingFirstFrame: true));
    PlaybackModel? next = model;
    try {
      if (model is LocalPlaybackModel) {
        // As kept now: picked again meanwhile, it has a new bookmark.
        final entry = ref.read(localMediaProvider).byId(model.entry.id) ?? model.entry;
        next = await ref.read(localPlaybackHelper).build(entry, oldModel: model);
      } else if (model is DirectPlaybackModel || model is TranscodePlaybackModel) {
        next = await ref.read(playbackModelHelper).createPlaybackModel(
              null,
              model.item,
              oldModel: model,
              startPosition: start,
            );
      }
    } catch (error) {
      _playbackLog.warning('try again: the item could not be set up: $error');
      next = null;
    }
    if (next == null) {
      mediaState.update((value) => value.copyWith(errorPlaying: true, buffering: false, awaitingFirstFrame: false));
      return false;
    }
    final loaded = await loadPlaybackItem(next, start);
    if (loaded && next is LocalPlaybackModel) unawaited(ref.read(localPlaybackHelper).fillTracks(next));
    return loaded;
  }

  /// Not over Android's own player: its screen is an activity on top of the
  /// app's, so the notice would only wait there, stale, for the way back.
  void _showRecoveryNotice() {
    if (state.isNativePlayerActive) return;
    final context = getNavigatorKey(ref)?.currentContext;
    if (context == null || !context.mounted) return;
    FladderSnack.show(context.localized.playbackRetryingViaServer);
  }

  /// Sets the next item up near the end of this one, so going on to it is
  /// quick (see [PlaybackModelHelper.prepareNext], and in a group
  /// [SyncPlayController.prepareNext]). Not while casting, nor for music,
  /// which has its own queue.
  void _prepareNextNearTheEnd(Duration position, Duration duration) {
    final model = ref.read(playBackModel);
    if (model == null || model.isAudioPlayback) return;
    final due = nextItemIsDue(
      position: position,
      duration: duration,
      creditsStart: model.mediaSegments?.outro?.start,
    );
    if (!due || state.isCasting) return;
    if (_isSyncPlayActive) return ref.read(syncPlayProvider.notifier).prepareNext();
    if (model.nextVideo == null) return;
    ref.read(playbackModelHelper).prepareNext(model);
  }

  bool _atEndOfFile = false;

  /// How long a group's item is left at its end before the group moves on, so
  /// a member a moment behind sees the last of it.
  static const _groupEndGrace = Duration(seconds: 1);

  /// The file has ended here, in a group. The server has no idea: its position
  /// runs on past the end, and nothing but a member's next-up countdown ever
  /// moved a group on. So the end itself does, on every member; the first step
  /// to arrive is the one that counts, and the second no longer names the
  /// item playing. With nothing after it, the group stays where it is.
  void _noteEndOfFile(bool completed) {
    if (completed == _atEndOfFile) return;
    _atEndOfFile = completed;
    if (!completed || !_isSyncPlayActive) return;
    final model = ref.read(playBackModel);
    if (model == null) return;
    final itemId = model.item.id;
    Timer(_groupEndGrace, () {
      final current = ref.read(playBackModel);
      if (!_isSyncPlayActive || current?.item.id != itemId) return;
      // A leftover flag from the file before this one is no end.
      if (playbackState.duration - playbackState.position > const Duration(seconds: 10)) return;
      final next = current?.nextVideo;
      final queued = ref.read(syncPlayProvider.notifier).nextQueuedItemId != null;
      if (next == null && !queued) {
        _playbackLog.info('group: reached the end of the queue');
        return;
      }
      unawaited(_groupGoesOn(itemId, next));
    });
  }

  /// Steps the group on from [itemId] - unless the sleep timer ends it here,
  /// or nobody answers "Are you still watching?". Either takes this player
  /// out of the group, and the others carry on.
  Future<void> _groupGoesOn(String itemId, ItemBaseModel? next) async {
    if (!await ref.read(autoAdvanceGateProvider).mayGoOn()) return;
    // The question can take a while, and the group may have gone on meanwhile.
    if (!_isSyncPlayActive || ref.read(playBackModel)?.item.id != itemId) return;
    if (next != null) {
      _playbackLog.info('group: end of the file; going on to ${next.name}');
      unawaited(ref.read(playbackModelHelper).loadNewVideo(next, finishedCurrent: true));
    } else {
      // The group's queue goes on where this player's own does not know of it.
      _playbackLog.info('group: end of the file; stepping on through the queue of the group');
      unawaited(ref.read(syncPlayProvider.notifier).requestNextItem());
    }
  }

  ProviderSubscription<SyncPlayState>? _syncPlayStateListener;

  /// Set up listener to forward SyncPlay command state to native player. Once:
  /// every [init] comes by here, and each one more told that player again.
  void _setupSyncPlayStateListener() {
    if (_syncPlayStateListener != null) return;
    // Through the container, not `ref.listen`: that would make this provider
    // depend on SyncPlay, and SyncPlay's controller reads this provider back -
    // a loop that Riverpod's debug check reported as an unhandled
    // CircularDependencyError on every position tick. A container listener
    // registers no dependency; the subscription is closed with the provider.
    final subscription = _syncPlayStateListener = ref.container.listen<SyncPlayState>(
      syncPlayProvider,
      (previous, next) {
        // Only forward to native player if it's active
        if (state.isNativePlayerActive) {
          // Check if the relevant state changed
          if (previous?.isProcessingCommand != next.isProcessingCommand ||
              previous?.processingCommandType != next.processingCommandType) {
            state.updateSyncPlayCommandState(
              next.isProcessingCommand,
              _toSyncPlayCommandType(next.processingCommandType),
            );
          }
        }
      },
    );
    ref.onDispose(subscription.close);
  }

  SyncPlayCommandType _toSyncPlayCommandType(SyncPlayCommand? commandType) {
    return switch (commandType) {
      SyncPlayCommand.pause => SyncPlayCommandType.pause,
      SyncPlayCommand.unpause => SyncPlayCommandType.unpause,
      SyncPlayCommand.seek => SyncPlayCommandType.seek,
      SyncPlayCommand.stop => SyncPlayCommandType.stop,
      null => SyncPlayCommandType.none,
    };
  }

  /// Manually set the reloading state (e.g. before fetching new PlaybackInfo)
  void setReloading(
    bool value, {
    bool reportToSyncPlay = true,
  }) {
    _reloadInProgress = value;
    ref.read(syncPlayProvider.notifier).setPlayerBufferingState(value);
    if (value && _isSyncPlayActive && reportToSyncPlay) {
      ref.read(syncPlayProvider.notifier).reportBuffering();
    }
  }

  /// Register player callbacks with SyncPlay controller
  void _registerSyncPlayCallbacks() {
    ref.read(syncPlayProvider.notifier).registerPlayer(
          onPlay: () => _asSyncPlay(() async {
            // Nothing loaded: this member closed its player and stayed in the
            // group. Playing "nothing" still took the audio focus and kept
            // the screen awake on every resume of the group.
            if (ref.read(playBackModel) == null) return;
            // Left behind with the app off screen; it rejoins the group when
            // the app comes back.
            if (state.awayInBackground) return;
            ref.read(syncPlayProvider.notifier).markCommandExecuted();
            _playRequestedAt = clock.now();
            _positionAtPlayRequest = playbackState.position;
            _groupStartedPlayingAt = clock.now();
            await state.play();
          }),
          onPause: () => _asSyncPlay(() async {
            if (ref.read(playBackModel) == null) return;
            ref.read(syncPlayProvider.notifier).markCommandExecuted();
            await _pauseWhereItStands();
          }),
          onSeek: (positionTicks) => _asSyncPlay(() async {
            if (ref.read(playBackModel) == null) return;
            ref.read(syncPlayProvider.notifier).markCommandExecuted();
            final position = Duration(microseconds: positionTicks ~/ 10);
            await state.seek(position);
            // Position updates are dropped while paused, so a seek in a
            // paused group left this reading where the player had been - and
            // it is what the next Ready and the next "do I need to seek"
            // are answered from.
            mediaState.update((value) => value.copyWith(position: position, lastPosition: position));
          }),
          onStop: () => _asSyncPlay(() async {
            ref.read(syncPlayProvider.notifier).markCommandExecuted();
            await state.stop();
            ref.read(syncPlayProvider.notifier).resetCorrectionState(
                  reason: 'stop_command',
                );
          }),
          onSetSpeed: (speed) async {
            await state.setSpeed(speed);
          },
          getPositionTicks: () {
            // The player's own reading while it runs: the state here moves
            // in steps of a second, and a Ready or a resume timed from that
            // was up to a second out. Paused, the player can go on reading
            // where it was before a seek, and the state is what is right.
            final live = playbackState.playing ? state.lastState?.position : null;
            return secondsToTicks((live ?? playbackState.position).inMilliseconds / 1000);
          },
          getDurationTicks: () => secondsToTicks(playbackState.duration.inMilliseconds / 1000),
          getStartLatencyMs: () => _startLatencyMs,
          waitUntilPlayable: () => state.waitUntilPlayable(),
          isPlaying: () => playbackState.playing,
          isBuffering: () => _isReloading || playbackState.buffering,
          // Local players (ExoPlayer/mpv) support setPlaybackSpeed; surfacing
          // it lets SyncPlay drift correction pick SpeedToSync (rate nudge,
          // no buffering) instead of falling back to SkipToSync, which on
          // ExoPlayer triggers STATE_BUFFERING and amplifies into a
          // post-Unpause buffer-cycle on Android-TV. Remote players without a
          // rate command (Jellyfin Cast receiver, DLNA) report false â€”
          // otherwise correction loops on a silent no-op and never seeks.
          hasPlaybackRate: () => state.playbackRateSupported,
        );
  }

  /// Pause the player and hold on to where it stopped. Position updates are
  /// dropped while paused, so the state would otherwise stay up to a second
  /// behind for as long as the pause lasts - and it is what the Ready and the
  /// timing of the next resume are taken from.
  Future<void> _pauseWhereItStands() async {
    final wasRunning = playbackState.playing;
    await state.pause();
    final live = state.lastState?.position;
    if (wasRunning && live != null && live > Duration.zero) {
      mediaState.update((value) => value.copyWith(position: live));
    }
  }

  /// True while a SyncPlay command is being scheduled/executed. The
  /// command handler owns the Ready in that window, and a report from here
  /// would name a position the command is about to change.
  bool get _isSyncPlayCommandInFlight => _groupNow.isProcessingCommand;

  /// Whether a stall can be put to the group right now, rather than being the
  /// work of a command or a load that has its own report to make.
  bool get _stallIsReportable =>
      _isSyncPlayActive &&
      !_syncPlayAction &&
      !_inSyncPlayCooldown &&
      !_reloadInProgress &&
      !_isSyncPlayCommandInFlight &&
      !_isLoadingForSyncPlay &&
      !_isCorrectionSeekActive &&
      // A dropped link to the TV is not the TV stalling: it plays on, and
      // the group must not pause for a phone that changed network.
      !state.castLinkSuspended;

  /// Tell the group of a stall that has outlasted the debounce. Asked again
  /// for as long as it lasts: one that began beside a command, or while a
  /// paused player was only being told to play, used to go unreported for
  /// good, and that member fell behind while the group played on.
  void _armBufferReport() {
    _bufferReportDebounceTimer?.cancel();
    _bufferReportDebounceTimer = Timer(_bufferReportDebounce, () {
      if (!_isSyncPlayActive || !playbackState.buffering) return;
      if (!playbackState.playing || !_stallIsReportable) {
        _armBufferReport();
        return;
      }
      _bufferingReportedToGroup = true;
      ref.read(syncPlayProvider.notifier).reportBuffering();
    });
  }

  /// Release the group from a stall of ours. A command that holds the Ready
  /// just now gets a moment; past that the watchdog says it.
  void _releaseGroupFromStall({bool retry = true}) {
    if (!_isSyncPlayActive || playbackState.buffering) return;
    final blocked = _syncPlayAction ||
        _inSyncPlayCooldown ||
        _reloadInProgress ||
        _isSyncPlayCommandInFlight ||
        _isLoadingForSyncPlay;
    if (!blocked) {
      ref.read(syncPlayProvider.notifier).reportReady(isPlaying: playbackState.playing);
    } else if (retry) {
      Timer(_syncPlayCooldown + const Duration(milliseconds: 100), () => _releaseGroupFromStall(retry: false));
    }
  }

  Future<void> updateBuffering(bool event) async {
    final oldState = playbackState;
    if (oldState.buffering == event) {
      return;
    }

    mediaState.update((state) => state.copyWith(buffering: event));
    if (_isSyncPlayActive) {
      ref.read(syncPlayProvider.notifier).setPlayerBufferingState(event);
    }

    // Report buffering state to SyncPlay if active.
    // Skip if we're in the cooldown period after a SyncPlay command to prevent
    // feedback loops; if we're currently reloading (we'll report manually when
    // done); while a command is being processed (the command handler owns the
    // Ready signal then); and while a corrective SkipToSync seek is settling
    // (its rebuffer must not pause the group).
    if (event) {
      // Debounce: only tell the group we're buffering if the stall outlasts
      // the debounce window, so brief blips don't pause everyone.
      if (_isSyncPlayActive) _armBufferReport();
    } else {
      // Buffering finished. Cancel any pending (not-yet-sent) report. If we
      // already told the group we were buffering, release it with Ready.
      _bufferReportDebounceTimer?.cancel();
      _bufferReportDebounceTimer = null;
      if (_isSyncPlayActive && _bufferingReportedToGroup) {
        _bufferingReportedToGroup = false;
        _releaseGroupFromStall();
      }
    }
  }

  Future<void> updateBuffer(Duration buffer) async {
    mediaState.update(
      (state) => (state.buffer - buffer).inSeconds.abs() < 1
          ? state
          : state.copyWith(
              buffer: buffer,
            ),
    );
  }

  Future<void> updateDuration(Duration duration) async {
    mediaState.update((state) {
      return (state.duration - duration).inSeconds.abs() < 1
          ? state
          : state.copyWith(
              duration: duration,
            );
    });
  }

  /// Where what is being opened starts, until the player has it open. What
  /// the player reads until then may still be the film before: under the next
  /// episode's name, the end of the last one marked it watched before it
  /// had started. Not over a cast, whose device is the one that knows.
  Duration? _openingAt;

  Future<void> updatePlaying(bool event) async {
    final currentState = playbackState;
    if (!state.hasPlayer || currentState.playing == event) return;
    if (currentState.state == VideoPlayerState.disposed) return;
    mediaState.update(
      (state) => state.copyWith(playing: event),
    );
    if (!state.remoteReportsProgress) {
      // `currentState` was captured before the mediaState update above, so
      // report `event` â€” its `playing` still holds the superseded value.
      // Not the 0:00 of a stream just loaded; see [MediaControlsWrapper.reloadPosition].
      final position = _openingAt ?? state.reloadPosition(currentState.position);
      ref.read(playBackModel)?.updatePlaybackPosition(position, event, ref);
    }
  }

  /// The app's volume, for the player that just loaded. A cast device keeps
  /// its own: a phone's player stands at 100 under the system's volume, and
  /// sent along, every next episode put the television at full.
  Future<void> _volumeForLoad() async {
    if (state.isCasting) return;
    await state.setVolume(ref.read(videoPlayerSettingsProvider).volume);
  }

  /// Tells the server how it stands here right now, between the reports that
  /// go with the position: another app that set the volume shows the last one
  /// reported, and put its slider back until the next came.
  void reportNow() {
    if (!state.hasPlayer || state.remoteReportsProgress) return;
    final current = playbackState;
    if (current.state == VideoPlayerState.disposed) return;
    final position = _openingAt ?? state.reloadPosition(current.position);
    ref.read(playBackModel)?.updatePlaybackPosition(position, current.playing, ref);
  }

  Future<void> updatePosition(Duration event) async {
    if (!state.hasPlayer) return;
    // The local player can emit stale/jittery positions while paused, so ignore
    // them. Remote players report an authoritative position even while paused
    // (e.g. adopting a paused cast session), so let those through â€” otherwise
    // the scrubber sticks at 0:00 until the first play (#6).
    if (playbackState.playing == false && !state.isCasting) return;
    final currentState = playbackState;
    if (currentState.state == VideoPlayerState.disposed) return;
    if (_openingAt != null) return;
    final currentPosition = currentState.position;

    if ((currentPosition - event).inSeconds.abs() < 1) {
      return;
    }

    final position = event;

    final lastPosition = currentState.lastPosition;
    final diff = (position.inMilliseconds - lastPosition.inMilliseconds).abs();

    final loading = state.reloadPosition(position);
    final justLoaded = loading != position;
    if (justLoaded) {
      // The 0:00 a stream reads right after a load, before the player is at
      // where it was loaded: not shown, not reported. Shown, a film put back at
      // where a cast had ended read 0:00 for as long as it took to load, as if
      // the place was lost. Reported, it put the
      // session at 0:00 - for a transcode whose job had not started yet, as
      // a direct play - and the way back was another jump to report.
      mediaState.update((value) => value.copyWith(position: loading));
    } else if (diff > const Duration(seconds: 10).inMilliseconds) {
      mediaState.update((value) => value.copyWith(
            position: event,
            lastPosition: position,
          ));
      if (!state.remoteReportsProgress) {
        ref.read(playBackModel)?.updatePlaybackPosition(position, playbackState.playing, ref);
      }
    } else {
      mediaState.update((value) => value.copyWith(
            position: event,
          ));
    }

    // Feed time updates into SyncPlay drift estimation.
    if (_isSyncPlayActive) {
      ref.read(syncPlayProvider.notifier).updatePlaybackDrift(
            currentPositionTicks: secondsToTicks(
              event.inMilliseconds / 1000,
            ),
            at: clock.now().toUtc(),
          );
    }
  }

  /// Does for [left] - the item a SyncPlay group moved away from - what its
  /// stop report would have, since a group sends none (the server would
  /// pause everyone over it): watched far enough, it is marked played;
  /// otherwise where it was left is saved as the place to resume.
  ///
  /// Every member does this for its own account, whoever moved the group
  /// on. The mark comes a few seconds late on purpose, to be the last word
  /// over a stop another client on the same account reports as it steps.
  void settleLeftGroupItem(PlaybackModel left, {bool finished = false}) {
    final playback = ref.read(mediaPlaybackProvider);
    final position = playback.position;
    final duration = playback.duration;
    final watched = finished ||
        (left.mediaSegments?.creditsReached(position, duration) ?? false) ||
        // The server's own line for "played" (MaxResumePct).
        (duration > Duration.zero && position.inMilliseconds >= duration.inMilliseconds * 0.9);
    final itemId = left.item.id;
    _playbackLog.info('SyncPlay: left ${left.item.name} at $position of $duration - '
        '${watched ? 'marking it played' : 'keeping the place'}');
    if (watched) {
      unawaited(Future<void>.delayed(const Duration(seconds: 3))
          .then((_) => ref.read(userProvider.notifier).markAsPlayed(true, itemId))
          .catchError((_) => null));
    } else if (position > Duration.zero) {
      // A progress report, not a stop: the group carries on undisturbed.
      unawaited(left.updatePlaybackPosition(position, false, ref).catchError((_) => null));
    }
  }

  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool waitForSyncPlayCommand = true,

    /// Set by the paths that go on to open the player route: a play the user
    /// asked for. The minimized surfaces' own loads - the next episode from
    /// the bar - leave it false and stay where they are.
    bool openFullScreen = false,

    /// Called once the player has the file open, ahead of everything a
    /// group load still waits for after that.
    void Function()? onOpened,

    /// The item this load replaces was watched to its end, and is reported
    /// that way whatever position it was left at.
    bool previousFinished = false,

    /// The next item of what plays: see [BasePlayer.goesOn].
    bool goesOn = false,

    /// A step of [recovery]: the same item, played on through the server.
    bool recovering = false,
  }) async {
    final settingUp = _settingUp;
    if (settingUp != null) {
      try {
        await whilePreparing(() => settingUp);
      } catch (error) {
        _playbackLog.warning('the player could not be set up', error);
      }
    }
    recovery.beginLoad(model.item.id, recovering: recovering);
    if (!recovering) {
      _returning = false;
      _failedReturns.clear();
    }
    // Opening from here, before the stop of what played: what set this load
    // up (see [whilePreparing]) hands over without a gap, and the button
    // shows loading rather than the pause of what is going.
    _watchFirstFrame = false;
    _firstFramePosition = null;
    mediaState.update((state) => state.copyWith(awaitingFirstFrame: true, errorPlaying: false));
    final oldPlaybackModel = ref.read(playBackModel);

    if (_isSyncPlayActive) {
      if (oldPlaybackModel != null && oldPlaybackModel.item.id != model.item.id) {
        settleLeftGroupItem(oldPlaybackModel, finished: previousFinished);
      }
      // Null the old playback model BEFORE state.stop() so its
      // 1-second-delayed POST /Sessions/Playing/Stopped is suppressed
      // (state.stop() exits early when playBackModel is null). That
      // POST is a session-lifecycle event Jellyfin broadcasts to the
      // SyncPlay group, which causes other clients (and ourselves via
      // the "pause locally on Buffer" handler) to pause. media-kit's
      // open() in loadVideo replaces the current media in place â€” no
      // explicit stop is needed for an in-route reload (track switch,
      // queue change while route is already open).
      ref.read(playBackModel.notifier).update((_) => null);
    }
    oldPlaybackModel?.dispose();

    ref.read(syncPlayProvider.notifier).setPlayerBufferingState(true);
    // Timed into the diagnostics log, so a slow start can be read rather
    // than guessed at.
    final loadTimer = clock.stopwatch()..start();

    final reportingForSyncPlay = _isSyncPlayActive && waitForSyncPlayCommand;
    // Position we're loading at â€” the local player's position is 0
    // here (the player just got reset), so we must pass this
    // explicitly to the SyncPlay reports. Otherwise the server reads
    // 0 from the buffering/ready payloads and broadcasts it as the
    // group's position, resetting every other client to the start.
    final loadPositionTicks = startPosition.inMicroseconds * 10;
    if (reportingForSyncPlay) {
      _isLoadingForSyncPlay = true;
      ref.read(syncPlayProvider.notifier).reportBuffering(positionTicks: loadPositionTicks);
    }

    try {
      // SyncPlay keeps the old full stop: its model is already nulled above,
      // so stop() early-returns into a plain silence. Everything else gets
      // the switch-safe stop that leaves player state and model alone.
      if (_isSyncPlayActive) {
        await state.stop();
      } else {
        await state.stopForItemSwitch(
          finished: previousFinished,
          nextUrl: model.media?.url,
          // The stream that failed is left where the recovery picks it up.
          stoppedAt: recovering ? startPosition : null,
        );
      }
      _playbackLog.info('load: previous item stopped after ${loadTimer.elapsedMilliseconds}ms');
      // The same film loaded again - another track, back after a break - keeps
      // the speed it was at, as the player does.
      if (oldPlaybackModel?.item.id != model.item.id) _normalSpeed();

      // Audio / no-video items play in the minimized player. While casting, a
      // load the app makes by itself (the next episode) leaves the phone as it
      // is, a remote control; a play button opens the cast screen, as it opens
      // the player, and the user minimizes it from there. And a load fired
      // FROM the minimized player (next-episode in the bar or floating window)
      // must stay minimized: flipping to fullScreen without the player route
      // open makes every minimized surface disappear while the audio plays on.
      final stayMinimized = ref.read(mediaPlaybackProvider).state == VideoPlayerState.minimized &&
          !ref.read(isVideoPlayerRouteOpenProvider);
      final useMinimizedPlayer = (stayMinimized && !openFullScreen) ||
          (state.isCasting && !openFullScreen) ||
          model.item.type == FladderItemType.audio ||
          model.mediaStreams?.videoStreams.isEmpty == true;

      _watchFirstFrame = false;
      _firstFramePosition = null;
      mediaState.update((state) => state.copyWith(
            state: useMinimizedPlayer ? VideoPlayerState.minimized : VideoPlayerState.fullScreen,
            buffering: true,
            errorPlaying: false,
            awaitingFirstFrame: true,
            skippedSegments: {},
          ));

      final media = model.media;
      PlaybackModel? newPlaybackModel = model;
      // develop: resolve the resume position for normal playback. For a
      // SyncPlay load the group dictates the position, so honour the
      // requested start as-is.
      final effectiveStartPosition =
          reportingForSyncPlay ? startPosition : await model.resolvedStartPosition(startPosition);
      _loadStart = effectiveStartPosition;

      if (media == null) {
        ref.read(syncPlayProvider.notifier).setPlayerBufferingState(false);
        mediaState.update((state) => state.copyWith(errorPlaying: true, awaitingFirstFrame: false));
        if (reportingForSyncPlay) {
          unawaited(ref.read(syncPlayProvider.notifier).reportReady(isPlaying: false));
        }
        return false;
      }

      // Publish the new model BEFORE loadVideo: remote players (DLNA/AirPlay/
      // universal cast) resolve their stream URL through the cast provider,
      // which reads playBackModel â€” publishing after the load made it resolve
      // null when connected idle, or the *previous* item's stream on a
      // mid-cast episode switch.
      ref.read(playBackModel.notifier).update((state) => newPlaybackModel);
      // A model built ahead of its full item takes that item in when it lands.
      unawaited(ref.read(playbackModelHelper).completeWithFullItem(model));
      // A picture subtitle that nothing shows until the app has read it is
      // asked of the server while the player opens, not once it has: the
      // pick below finds it under way. Where the player draws it meanwhile
      // the stream's open goes first.
      if (state.picturesUnseenMeanwhile) state.readSubtitlesAhead(model);

      // Don't auto-play during a SyncPlay-driven load. The server's
      // Unpause command (broadcast after all clients report Ready) is
      // what drives playback for the group; auto-playing here races
      // the protocol and produces a stale isPlaying:false Ready (see
      // _isLoadingForSyncPlay docstring above).
      // Only where it was left, by the play button: a chapter or a place
      // someone picked, a change of quality and a group stay exact.
      state.resumeNearby = openFullScreen &&
          !recovering &&
          !_isSyncPlayActive &&
          effectiveStartPosition == model.item.userData.playBackPosition;
      if (!state.resumeNearby && effectiveStartPosition > Duration.zero) {
        _playbackLog.info('load: an exact start at $effectiveStartPosition, '
            'saved place ${model.item.userData.playBackPosition}');
      }
      if (!state.isCasting) {
        _openingAt = effectiveStartPosition;
        mediaState.update((state) => state.copyWith(position: effectiveStartPosition, lastPosition: effectiveStartPosition));
      }
      try {
        await state.loadVideo(model, effectiveStartPosition, !reportingForSyncPlay, goesOn: goesOn);
      } finally {
        _openingAt = null;
      }
      _watchFirstFrame = true;
      _playbackLog.info('load: player opened after ${loadTimer.elapsedMilliseconds}ms, '
          'at ${effectiveStartPosition.inSeconds}s');
      onOpened?.call();
      // Opened paused, the player reports no position of its own, and where
      // it stands is what the group's resume is timed against.
      if (reportingForSyncPlay) {
        mediaState.update(
          (value) => value.copyWith(
            position: effectiveStartPosition,
            lastPosition: effectiveStartPosition,
            playing: false,
          ),
        );
      }

      // Together: the track selections each wait, capped at five seconds, for
      // mpv to have read the track list, and one after the other that cap
      // was paid twice; the volume needs none of that.
      final volume = _volumeForLoad();
      final audio = state.setAudioTrack(null, model);
      final subtitles = state.setSubtitleTrack(null, model);
      final tracks = Future.wait([audio, subtitles]);
      _logTrackSelection(tracks, loadTimer);
      _prepareSubtitlesLater(model);
      if (!reportingForSyncPlay && state.canSelectTracksAfterLoad) {
        // mpv is already playing the file, so the wait for its track list
        // holds nothing but the loader and the player route. The picks land
        // when the list does, as they did.
        await volume;
      } else {
        // A group load waits for what the sound is, since Ready has to mean
        // ready. Not for the subtitle: a subtitle file is fetched from the
        // server and changes nothing about where the film stands, and a pick
        // that never came back left this member out of the group's start
        // while everyone else played. Nor for longer than the track list
        // can take to come in: a step that hangs is logged and passed.
        final needed = reportingForSyncPlay ? Future.wait([volume, audio]) : Future.wait([volume, tracks]);
        await needed.timeout(_trackWaitCap, onTimeout: () {
          _playbackLog.warning('load: track selection still running after ${loadTimer.elapsedMilliseconds}ms; '
              'going on without it');
          return const [];
        });
      }

      if (!reportingForSyncPlay) {
        await state.play();
      } else {
        // Ready has to mean ready: the group resumes on it.
        await state.waitUntilPlayable();
        _playbackLog.info('load: playable after ${loadTimer.elapsedMilliseconds}ms');
        // Tell the server we're loaded and intend to play. The
        // buffering listener stayed silent thanks to
        // _isLoadingForSyncPlay, so this is the only Ready that
        // reaches the server for this load â€” server broadcasts
        // Unpause and onPlay drives the actual playback. We send
        // the load position explicitly so the server knows where
        // we'll be when playback resumes.
        await ref.read(syncPlayProvider.notifier).reportReady(positionTicks: loadPositionTicks);
      }
      _playbackLog.info(
          'load: ${reportingForSyncPlay ? 'ready reported' : 'playing'} after ${loadTimer.elapsedMilliseconds}ms');
      return true;
    } catch (e, stackTrace) {
      ref.read(syncPlayProvider.notifier).setPlayerBufferingState(false);
      // Once the player has the file, a step after it that throws (a track
      // pick) is no reason to put the error over a film that plays; what
      // the player itself cannot open it reports as a failure.
      final opened = _watchFirstFrame;
      mediaState.update((state) => state.copyWith(
            errorPlaying: !opened,
            buffering: false,
            awaitingFirstFrame: opened ? null : false,
          ));
      // Tell the group we recovered (with isPlaying:false) so the server
      // doesn't keep everyone else paused waiting on us.
      if (reportingForSyncPlay) {
        unawaited(ref.read(syncPlayProvider.notifier).reportReady(isPlaying: false));
      }
      developer.log('loadPlaybackItem failed: $e\n$stackTrace');
      return false;
    } finally {
      _isLoadingForSyncPlay = false;
      _reloadInProgress = false;
    }
  }

  /// The longest a load waits for its track picks. Each pick waits up to
  /// five seconds for mpv's track list, and they run side by side.
  static const _trackWaitCap = Duration(seconds: 8);

  /// How far into what plays the server is asked to get its picture
  /// subtitles ready (see [MediaControlsWrapper.prepareSubtitles]): past the
  /// start, whose loading the server's reading of the whole file would slow.
  @visibleForTesting
  static Duration subtitlePrepareDelay = const Duration(seconds: 10);

  Timer? _prepareSubtitles;

  void _prepareSubtitlesLater(PlaybackModel model) {
    _prepareSubtitles?.cancel();
    _prepareSubtitles = Timer(subtitlePrepareDelay, () {
      if (!mounted) return;
      final playing = ref.read(playBackModel);
      if (playing == null || !isSameStream(playing, model)) return;
      state.prepareSubtitles(playing);
    });
  }

  /// Puts when [tracks] are all picked in the log, and says so when they
  /// still are not after a while: a pick that never finishes is otherwise
  /// invisible, as nothing waits for it.
  void _logTrackSelection(Future<List<Object?>> tracks, Stopwatch loadTimer) {
    var done = false;
    final late = Timer(const Duration(seconds: 10), () {
      if (!done) _playbackLog.warning('load: track selection still not finished after 10s');
    });
    unawaited(tracks.then(
      (_) => _playbackLog.info('load: tracks selected after ${loadTimer.elapsedMilliseconds}ms'),
      onError: (Object e, StackTrace s) => developer.log('track selection failed: $e\n$s'),
    ).whenComplete(() {
      done = true;
      late.cancel();
    }));
  }

  /// [startPosition] is taken as it is: a song starts at its start, whatever
  /// place the server has for it, unless it comes from another device.
  Future<bool> loadAudioPlaybackItem(
    PlaybackModel model,
    List<ItemBaseModel> queue,
    int currentIndex,
    Duration startPosition,
  ) async {
    final currentPlayerState = ref.read(mediaPlaybackProvider).state;
    final keepFullScreenLayout = currentPlayerState == VideoPlayerState.fullScreen;
    final playbackSettings = ref.read(mediaPlaybackProvider);

    final initializedQueueState = PlaybackQueueState.fromQueue(
      queue,
      initialItemId: queue[currentIndex.clamp(0, queue.length - 1)].id,
      shuffleEnabled: playbackSettings.shuffleEnabled,
      repeatMode: playbackSettings.repeatMode,
    );
    final queuedModel = model.updatePlaybackQueue(initializedQueueState);

    ref.read(playBackModel.notifier).update((state) => queuedModel);
    _normalSpeed();

    mediaState.update((state) => state.copyWith(
          state: keepFullScreenLayout ? VideoPlayerState.fullScreen : VideoPlayerState.minimized,
          buffering: true,
          errorPlaying: false,
          skippedSegments: {},
          duration: queuedModel.item.overview.runTime ?? Duration.zero,
        ));

    await state.loadAudioQueue(queue, currentIndex, startPosition, true);
    await _volumeForLoad();

    mediaState.update((state) => state.copyWith(
          buffering: false,
          playing: true,
          position: startPosition,
          duration: queuedModel.item.overview.runTime ?? Duration.zero,
        ));
    return true;
  }

  /// Whether the video queue is a SyncPlay group's: then an edit to it is
  /// asked of the server, and every member's queue - this one's too - follows
  /// the group's when the server says what it has become.
  bool get _groupOwnsQueue {
    if (!_isSyncPlayActive) return false;
    final item = ref.read(playBackModel)?.item;
    return item != null && item is! AudioModel;
  }

  SyncPlay get _group => ref.read(syncPlayProvider.notifier);

  Future<void> reorderAudioQueueSection(
    AudioQueueSection section,
    int oldIndex,
    int newIndex,
  ) async {
    if (_groupOwnsQueue && section == AudioQueueSection.existing) {
      // The lists show what comes after what plays; the group's queue counts
      // from its start. The place the item lands on is the place of the item
      // that is there now.
      final model = ref.read(playBackModel);
      final queue = model?.playbackQueue.queue ?? const <ItemBaseModel>[];
      final at = queue.indexWhere((item) => item.id == model?.item.id);
      final upcoming = queue.sublist(at + 1);
      if (oldIndex < 0 || oldIndex >= upcoming.length || upcoming.isEmpty) return;
      final target = upcoming[newIndex.clamp(0, upcoming.length - 1)];
      final to = _group.groupQueue.positionOf(target.id);
      if (to >= 0) await _group.moveInGroup(upcoming[oldIndex].id, to);
      return;
    }
    await state.reorderAudioQueueSection(section, oldIndex, newIndex);
  }

  Future<void> addToTemporaryQueue(List<ItemBaseModel> items) async {
    if (_groupOwnsQueue) {
      await _group.queueInGroup(items.map((item) => item.id).toList(), next: false);
      return;
    }
    await state.addToTemporaryQueue(items);
  }

  /// Makes [items] the queue around what plays, when that is [forItemId] and
  /// it plays on its own - or in any queue, with [replace] - "up next" kept
  /// as it is.
  void adoptQueue(List<ItemBaseModel> items, {required String forItemId, bool replace = false}) {
    final model = ref.read(playBackModel);
    if (model == null || model.item.id != forItemId) return;
    if (!replace && model.playbackQueue.queue.length > 1) return;
    final queue = PlaybackQueueState.fromQueue(items, initialItemId: forItemId)
        .copyWith(nextUpQueue: model.playbackQueue.nextUpQueue);
    ref.read(playBackModel.notifier).update((_) => model.updatePlaybackQueue(queue));
    state.tellDeviceQueue();
  }

  /// Whether what plays is still the queue [growing] is fetching the rest of.
  bool queueGrowsBy(Object growing) => identical(ref.read(playBackModel)?.playbackQueue.growing, growing);

  /// The list last completed, by what fetched it.
  ({Object growing, List<ItemBaseModel> whole, Set<String> started})? _grown;
  ProviderSubscription<PlaybackModel?>? _growsAgain;

  /// Puts the rest of the [whole] list around the [started] first of it, once
  /// it is in; see [PlaybackQueueState.growing].
  ///
  /// A load under way then - the next pressed, another quality - is still
  /// making its model from the queue as it was, and puts the short one back
  /// as it ends: that one is completed too.
  void completeQueue(List<ItemBaseModel> whole, {required Object growing, required Set<String> started}) {
    _grown = (growing: growing, whole: whole, started: started);
    _growsAgain ??= ref.listen(playBackModel, (_, next) {
      final growing = next?.playbackQueue.growing;
      if (growing != null && identical(growing, _grown?.growing)) scheduleMicrotask(_completeGrown);
    });
    _completeGrown();
  }

  void _completeGrown() {
    final grown = _grown;
    if (!mounted || grown == null || !queueGrowsBy(grown.growing)) return;
    // A group's queue is the server's, unless the group is only what played
    // here: its next is then this one's.
    if (_groupOwnsQueue && _group.groupQueue.length > 1) return;
    final model = ref.read(playBackModel)!;
    ref
        .read(playBackModel.notifier)
        .update(
          (_) => model.updatePlaybackQueue(model.playbackQueue.completedWith(grown.whole, started: grown.started)),
        );
    state.tellDeviceQueue();
  }

  Future<void> playNextInQueue(List<ItemBaseModel> items) async {
    if (_groupOwnsQueue) {
      await _group.queueInGroup(items.map((item) => item.id).toList(), next: true);
      return;
    }
    await state.playNextInQueue(items);
  }

  /// Moves [item], already in the queue, to play straight after what plays.
  Future<void> playQueueItemNext(ItemBaseModel item) async {
    if (_groupOwnsQueue) {
      final group = _group.groupQueue;
      if (group.positionOf(item.id) >= 0) {
        await _group.moveInGroup(item.id, group.nextIndexFor(item.id));
        return;
      }
    }
    await state.removeAudioQueueItem(item.id);
    await state.playNextInQueue([item]);
  }

  Future<void> clearTemporaryQueue() async {
    state.clearTemporaryQueue();
  }

  Future<void> removeAudioQueueItem(ItemBaseModel item) async {
    if (_groupOwnsQueue && _group.groupQueue.positionOf(item.id) >= 0) {
      await _group.removeFromGroup([item.id]);
      return;
    }
    await state.removeAudioQueueItem(item.id);
  }

  Future<void> removeAudioQueueSectionItem(
    AudioQueueSection section,
    int sectionIndex,
  ) async {
    await state.removeAudioQueueSectionItem(section, sectionIndex);
  }

  Future<void> playAudioQueueItem(ItemBaseModel item) async {
    if (ref.read(playBackModel) == null) return;
    await state.jumpToQueueItem(item);
  }

  /// Once. A second push while the route is up stacked a second player.
  Future<void> openPlayer(BuildContext context) async {
    if (ref.read(isVideoPlayerRouteOpenProvider)) return;
    await state.openPlayer(context);
  }

  /// Saves the picture in the download folder, without the subtitles mpv
  /// draws in it unless [subtitles].
  Future<ScreenshotResult> takeScreenshot({bool subtitles = true}) async {
    final syncPath = ref.read(clientSettingsProvider).syncPath;
    // Early return here if we don't have a set/valid path. Skips actually taking the screenshot
    // which would be discarded.
    if (syncPath == null) return ScreenshotResult.noFolder;
    try {
      return await _saveScreenshot(syncPath, subtitles) ? ScreenshotResult.saved : ScreenshotResult.failed;
    } catch (error, stack) {
      _playbackLog.warning('the screenshot could not be saved', error, stack);
      return ScreenshotResult.failed;
    }
  }

  Future<bool> _saveScreenshot(String syncPath, bool subtitles) async {
    final screenshotsPath = p.join(syncPath, "Screenshots");
    final screenshotBuf = await state.takeScreenshot(subtitles: subtitles);

    if (screenshotBuf != null) {
      final savePathDirectory = await Directory(screenshotsPath).create(recursive: true);

      final fileExtension = "png";
      final paddingAmount = 3;

      int maxNumber = 0;

      await for (var file in savePathDirectory.list()) {
        final finalSegment = file.uri.pathSegments.last;

        if (file is File && p.extension(finalSegment) == ".$fileExtension") {
          final match = RegExp(r'(\d+)').firstMatch(finalSegment);

          if (match != null) {
            final fileNumber = int.parse(match.group(0)!);

            if (fileNumber > maxNumber) {
              maxNumber = fileNumber;
            }
          }
        }
      }

      maxNumber += 1;

      final maxNumberStr = maxNumber.toString().padLeft(paddingAmount, '0');
      final screenshotName = '$maxNumberStr.$fileExtension';
      final screenshotPath = p.join(screenshotsPath, screenshotName);

      final screenshotFile = File(screenshotPath);
      await screenshotFile.writeAsBytes(screenshotBuf);

      return true;
    }

    return false;
  }

  // ============================================
  // User-initiated actions (go through SyncPlay if active)
  // ============================================

  /// When the group last set this player going.
  DateTime? _groupStartedPlayingAt;

  /// The last pause from outside that was put down to a headset changing
  /// hands, see [transportFromOutside].
  DateTime? _handOverPauseIgnoredAt;

  /// How long after the group starts playing a pause from outside is taken
  /// for the headset's rather than the person's. As long as
  /// [MediaControlsWrapper.startingGrace]: past it, a press is somebody's.
  static const _headsetHandOverWindow = MediaControlsWrapper.startingGrace;

  /// A play or pause that reached the player from outside the app's own
  /// controls while a group is active: a headset or keyboard media key, the
  /// notification, the lock screen. It belongs to the group - carried out on
  /// this player alone it left one device paused and the group playing on
  /// without it, and the next press of play jumped it to wherever the group
  /// had got to since.
  ///
  /// With one exception. Bluetooth headphones shared between two of the
  /// group's devices tell one of them to pause the moment the other starts
  /// playing, which is every time the group resumes. That pause is nobody's
  /// wish: it is dropped, and this player plays on in step, heard or not. A
  /// second one straight after it is somebody pressing the button, and counts.
  Future<void> transportFromOutside({required bool play}) async {
    final now = clock.now();
    if (play) {
      _playbackLog.info('group: play from outside the app; asking the group to resume');
      await userPlay();
      return;
    }
    final startedAt = _groupStartedPlayingAt;
    final ignoredAt = _handOverPauseIgnoredAt;
    final justStarted = startedAt != null && now.difference(startedAt) < _headsetHandOverWindow;
    final alreadyIgnoredOne = ignoredAt != null && startedAt != null && !ignoredAt.isBefore(startedAt);
    if (justStarted && !alreadyIgnoredOne) {
      _handOverPauseIgnoredAt = now;
      _playbackLog.info('group: pause from outside ${now.difference(startedAt).inMilliseconds}ms after the group '
          'resumed; taken for a shared headset changing hands and ignored');
      return;
    }
    _playbackLog.info('group: pause from outside the app; asking the group to pause');
    await userPause();
  }

  /// User-initiated play - routes through SyncPlay if active
  Future<void> userPlay() async {
    if (_isSyncPlayActive) {
      // Just request unpause. The server will put the group in Waiting state,
      // and our buffering listener will report Ready(isPlaying: false) when appropriate.
      await ref.read(syncPlayProvider.notifier).requestUnpause();
    } else {
      await state.play();
    }
  }

  Timer? _pauseAheadCheck;

  /// User-initiated pause - routes through SyncPlay if active
  Future<void> userPause() async {
    if (_isSyncPlayActive) {
      final syncPlay = ref.read(syncPlayProvider.notifier);
      // Paused here at once, and asked of the group at the same time. The
      // picture used to run on until the request had gone to the server and
      // its Pause had come back, a fifth of a second on a good connection
      // and far longer on a slow one. The group's Pause then finds this
      // player already where it wants it. A group waiting on somebody sends
      // that Pause only when the wait is over.
      final groupState = ref.read(syncPlayProvider).groupState;
      final ahead = playbackState.playing &&
          ref.read(playBackModel) != null &&
          (groupState == SyncPlayGroupState.playing || groupState == SyncPlayGroupState.waiting);
      if (ahead) await _asSyncPlay(_pauseWhereItStands);
      await syncPlay.requestPause();
      // The request has been answered, so the Pause is here or about to be.
      // If the group plays on regardless, so does this player.
      if (ahead) {
        _pauseAheadCheck?.cancel();
        _pauseAheadCheck = Timer(const Duration(milliseconds: 1500), () {
          if (_isSyncPlayActive && !playbackState.playing) syncPlay.followGroupIfPlaying();
        });
      }
    } else {
      await state.pause();
    }
  }

  /// User-initiated seek - routes through SyncPlay if active. [scrub]: one
  /// of a quick run of seeks, which the player may pace (see
  /// MediaControlsWrapper.scrubTo); a group's seeks are always exact.
  Future<void> userSeek(Duration position, {bool scrub = false}) async {
    final wasPlaying = playbackState.playing;
    if (_isSyncPlayActive) {
      // Apply the seek locally immediately so the UI/slider does not snap
      // back to the previous position while we wait for the server to
      // broadcast the Seek command. _syncPlayAction prevents the player
      // state stream from re-triggering userSeek for our own action.
      await _asSyncPlay(() async {
        await state.seek(position);
        if (wasPlaying && !playbackState.playing) {
          await state.play();
        }
      });
      final positionTicks = secondsToTicks(position.inMilliseconds / 1000);
      await ref.read(syncPlayProvider.notifier).requestSeek(positionTicks);
    } else {
      await (scrub ? state.scrubTo(position) : state.seek(position));
      if (wasPlaying && !playbackState.playing) {
        await state.play();
      }
    }
  }

  /// The last frame step: where the player stood, and where it was sent.
  ({Duration from, Duration to})? _frameStep;

  /// Moves a paused film by [frames] pictures. From where the player stands:
  /// the screen's copy of the position is up to a second behind it, and the
  /// first step after a pause jumped back by that much. A step pressed before
  /// the last one has landed goes on from where that one was sent.
  void stepFrames(int frames) {
    final frameRate = ref.read(playBackModel)?.mediaStreams?.videoStreams.firstOrNull?.frameRate;
    if (frameRate == null || frameRate == 0) return;
    final stands = state.seekBase;
    final last = _frameStep;
    final base = last != null && last.from == stands ? last.to : stands;
    final micros = base.inMicroseconds + (1000000.0 / frameRate * frames).round();
    final target = Duration(microseconds: micros.clamp(0, playbackState.duration.inMicroseconds));
    _frameStep = (from: stands, to: target);
    unawaited(state.seek(target));
  }

  /// Whether [segment] may skip itself right now.
  ///
  /// Always, outside a group. In one, a skip is a seek for everybody, so it
  /// has to be the group that is in the segment and not just this player's
  /// idea of where it is: a member joining forty minutes in reads position
  /// zero until its file has opened, found itself "in the intro", and sent
  /// the whole group back to the end of it.
  bool canAutoSkipSegment(MediaSegment segment) {
    if (!_isSyncPlayActive) return true;
    final syncPlay = ref.read(syncPlayProvider);
    if (!playbackState.playing || syncPlay.groupState != SyncPlayGroupState.playing) return false;
    if (_isLoadingForSyncPlay || syncPlay.startPlaybackInProgress || syncPlay.isProcessingCommand) return false;
    final groupPosition = Duration(
      microseconds: ref.read(syncPlayProvider.notifier).estimateCurrentGroupPositionTicks() ~/ 10,
    );
    return groupPosition >= segment.start && groupPosition < segment.end;
  }

  /// User-initiated play/pause toggle - routes through SyncPlay if active
  Future<void> userPlayOrPause() async {
    if (playbackState.playing) {
      await userPause();
    } else {
      await userPlay();
    }
  }

  /// Handles a press of the hardware media play/pause button (headphone
  /// button, keyboard media key or the system media controls).
  ///
  /// While the next-up card is on screen the press starts the next item, and
  /// while an intro/outro skip button is on screen it skips that segment.
  /// With neither prompt up, [fallback] runs the caller's normal play/pause.
  ///
  /// Returns true when a prompt consumed the press, so the caller knows the
  /// transport state it was asked for was deliberately not applied.
  Future<bool> mediaButtonPressed(Future<void> Function() fallback) async {
    final now = clock.now();
    final previous = _lastMediaButtonPress;
    // Everything a press can turn into is written down: it plays, pauses,
    // skips a segment or starts the next item depending on what is on screen,
    // and "the button did the wrong thing" is otherwise a guess afterwards.
    final at = playbackState.position;
    final segments = ref.read(playBackModel.select((value) => value?.mediaSegments));
    final where = 'at ${at.inSeconds}s of ${playbackState.duration.inSeconds}s, '
        '${playbackState.playing ? 'playing' : 'paused'}${playbackState.buffering ? ', buffering' : ''}, '
        'segment here: ${segments?.atPosition(at)?.type.name ?? 'none'}';
    if (previous != null && now.difference(previous) < _mediaButtonDebounce) {
      _playbackLog.info('media button $where: dropped, ${now.difference(previous).inMilliseconds}ms after the last');
      return false;
    }
    _lastMediaButtonPress = now;

    // The next-up card takes the button whether or not the episode is still
    // running: by the time it is on screen playback has usually reached the
    // end and stopped, which is exactly when starting the next item is wanted.
    final playNextUp = ref.read(nextUpPlayNowProvider);
    if (playNextUp != null) {
      _playbackLog.info('media button $where: the next-up card is up; starting the next item');
      playNextUp();
      return true;
    }

    // A skip button mid-episode is different - while paused the button should
    // resume first, and skipping then takes a second press.
    if (playbackState.playing) {
      final segment = skippableSegment();
      if (segment != null) {
        _playbackLog.info('media button $where: skipping the ${segment.type.name} to ${segment.end.inSeconds}s');
        await userSeek(segment.end);
        return true;
      }
    }

    _playbackLog.info('media button $where: no prompt on screen; ${playbackState.playing ? 'pause' : 'play'}');
    await fallback();
    return false;
  }

  /// Carries out a media key or a media-session command, the same way
  /// whichever way it came, and writes down what it turned into.
  ///
  /// Play plays and pause pauses: neither toggles. A television sends its own
  /// play over HDMI-CEC when it pleases, and one in the middle of a film must
  /// leave it playing. The key from the remote is the player's own buttons
  /// (the group's if there is one); the session's commands come from outside
  /// the app and keep the outside rules of [MediaControlsWrapper.play] and
  /// [MediaControlsWrapper.pause].
  Future<void> mediaCommand(MediaCommand command, MediaCommandSource source) async {
    void note(String outcome) => logMediaCommand(command, source, outcome);
    // A media key or the notification's buttons: somebody is there.
    ref.read(viewerPresenceProvider).noteInput();
    final fromKey = source == MediaCommandSource.keyEvent;
    // The player's own word first: the screen's copy follows it a step behind.
    final playing = state.lastState?.playing ?? playbackState.playing;
    switch (command) {
      case MediaCommand.play:
        if (playing) {
          note('ignored, already playing');
          return;
        }
        note('resuming');
        return fromKey ? userPlay() : state.play();
      case MediaCommand.pause:
        if (!playing) {
          note('ignored, already paused');
          return;
        }
        note('pausing');
        return fromKey ? userPause() : state.pause();
      case MediaCommand.playPause:
        note(playing ? 'pause, unless a prompt takes it' : 'play, unless a prompt takes it');
        await mediaButtonPressed(fromKey ? userPlayOrPause : () => playing ? state.pause() : state.play());
        return;
      case MediaCommand.stop:
        note('stopping');
        await state.stop();
        return state.closeStoppedScreen();
      case MediaCommand.next:
        note('next item');
        return state.skipToNext();
      case MediaCommand.previous:
        note('previous item');
        return state.skipToPrevious();
      case MediaCommand.fastForward:
        note('seeking forward');
        return state.fastForward();
      case MediaCommand.rewind:
        note('seeking back');
        return state.rewind();
    }
  }

  /// The segment the on-screen skip button would skip right now, or null when
  /// no skip button is being offered. With [controlsUp] the button shows for
  /// the whole segment, as the player's controls bring it back.
  MediaSegment? skippableSegment({bool controlsUp = false}) {
    final segments = ref.read(playBackModel.select((value) => value?.mediaSegments));
    if (segments == null) return null;
    final position = playbackState.position;
    final segment = segments.atPosition(position);
    if (segment == null) return null;

    // Nearly at its end, which is where a skip lands - a seek can come to rest
    // a little short of where it was sent. Offering it again would seek to
    // where we already are, and the button would never reach play/pause.
    //
    // Judged by what is left to skip rather than by remembering the skip, so
    // seeking back into an intro offers it again.
    if (segment.end - position < _segmentSkipFloor) return null;

    final skipType = ref.read(videoPlayerSettingsProvider.select((value) => value.segmentSkipSettings[segment.type]));
    if (skipType == SegmentSkip.none) return null;
    if (segment.visibility(position, force: controlsUp) == SegmentVisibility.hidden) return null;
    return segment;
  }
}
