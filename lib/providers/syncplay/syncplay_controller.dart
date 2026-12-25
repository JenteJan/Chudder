import 'package:chudder/providers/syncplay/syncplay_group_queue.dart';
import 'dart:async';
import 'package:clock/clock.dart';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/next_item_prepare.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/providers/settings/syncplay_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/syncplay/handlers/syncplay_command_handler.dart';
import 'package:chudder/providers/syncplay/handlers/syncplay_message_handler.dart';
import 'package:chudder/providers/syncplay/syncplay_group_gone.dart';
import 'package:chudder/providers/syncplay/syncplay_log.dart' as syncplay_log;
import 'package:chudder/providers/syncplay/syncplay_session_record.dart';
import 'package:chudder/providers/syncplay/time_sync_service.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// See [SyncPlayController._modelBasis].
typedef _ModelBasis = ({
  String? userId,
  UserConfiguration? userConfiguration,
  LanguagePreferences languages,
  LanguageScope? origin,
  DeviceProfile profile,
  Bitrate maxHomeBitrate,
  Bitrate maxInternetBitrate,
  bool homeInternet,
  bool casting,
});

/// The group's next item set up ahead. See [SyncPlayController.prepareNext].
class _PreparedNext {
  _PreparedNext({required this.placeId, required this.basis, required this.at});

  final String placeId;
  final _ModelBasis basis;
  final DateTime at;

  /// Null until the server has answered.
  PlaybackModel? model;
}

/// Controller for SyncPlay synchronized playback
class SyncPlayController {
  SyncPlayController(this._ref) {
    // The group loads an item afresh on every join, rejoin and queue change,
    // and each load used to start from the server's defaults: the subtitles
    // and audio chosen a minute ago were gone again.
    _ref.listen<PlaybackModel?>(playBackModel, (_, next) {
      if (next != null) _lastModel = next;
    });
    _commandHandler = SyncPlayCommandHandler(
      timeSync: () => _timeSync,
      onStateUpdate: _updateStateWith,
      onGroupPastEnd: (durationTicks) => unawaited(requestSeek(durationTicks)),
      onGroupStopped: _onGroupStopped,
    )..loadHasOpenedFile = (() => _startOpenedFile);
    _messageHandler = SyncPlayMessageHandler(
      onStateUpdate: _updateStateWith,
      fetchParticipants: _fetchParticipants,
      onUserLeft: (name) {
        if (_state.isInGroup &&
            _state.groupState == SyncPlayGroupState.playing &&
            _ref.read(syncPlaySettingsProvider).pauseOnDisconnect &&
            name != _ref.read(userProvider)?.name) {
          unawaited(requestPause());
        }
      },
      onNewPlaylist: _onNewPlaylist,
      onQueueChanged: _onGroupQueueChanged,
      reportReady: () => reportReady(),
      isSeeking: () => _state.processingCommandType == SyncPlayCommand.seek,
      // Wrap _startPlayback so the loader-UX completer resolves as soon
      // as the server's PlayQueue is received (i.e. our queue request
      // was accepted and broadcast). The actual local load
      // (loadPlaybackItem → media-kit) can then take its time without
      // gating the dialog: media-kit on web sometimes leaves
      // `state.loadVideo()` hanging which would otherwise let the
      // 20s timeout fire and surface a misleading "unable to play
      // media format" snack while playback is in fact already running.
      startPlayback: (itemId, ticks) async {
        final completer = _startPlaybackCompleter;
        if (completer != null && !completer.isCompleted) {
          log('SyncPlay: PlayQueue accepted - resolving loader '
              'completer eagerly for item=$itemId');
          completer.complete(true);
        }
        await _startPlayback(itemId, ticks);
      },
      isBuffering: () => _commandHandler.isBuffering?.call() ?? false,
      getContext: () => getNavigatorKey(_ref)?.currentContext,
      onGroupJoined: _onGroupJoined,
      onGroupStopped: _onGroupStopped,
      onGroupJoinFailed: _onGroupJoinFailed,
      onGroupLeftOrKicked: _onGroupLeftOrKicked,
      onStateUpdateToPlaying: _onStateUpdateToPlaying,
      onGroupGone: _onGroupGone,
      onLocalPauseForBuffer: () async {
        final pause = _commandHandler.onPause;
        // Not when the one buffering is this player. Paused in the middle of
        // its own stall it never comes out of it - a paused player goes on
        // reading as buffering - and so never says Ready, and the group it
        // made wait went on waiting.
        if (_commandHandler.isBuffering?.call() == true) return;
        if (pause != null && _commandHandler.isPlaying?.call() == true) {
          log('SyncPlay: Pausing locally to wait with the group');
          await pause();
        }
      },
    );
  }

  final Ref _ref;

  TimeSyncService? _timeSync;
  StreamSubscription? _wsMessageSubscription;
  StreamSubscription? _wsStateSubscription;
  Timer? _syncCorrectionTimer;

  // When a member last joined and when this member last asked for a pause,
  // to tell a hold the server put on the group from a pause somebody
  // meant. See [_absorbJoinHoldPause].
  DateTime? _userJoinedAt;
  DateTime? _lastPauseRequestAt;

  // Chronic-lag backoff. A peer whose link can't sustain the stream triggers
  // correction after correction; counting corrections that fire in quick
  // succession lets us widen the tolerance band and stop hard-seeking past a
  // threshold, so a bandwidth-bound client settles slightly behind instead of
  // resyncing forever. Reset once drift stays inside the (adaptive) band.
  int _consecutiveCorrections = 0;
  DateTime? _lastCorrectionAt;
  static const Duration _correctionStreakWindow = Duration(seconds: 8);
  static const int _chronicLagThreshold = 4;

  // Warm-up grace after a command: for this long after a command's timestamp we
  // don't trust drift samples, because the decoder/buffer is still settling
  // right after a resume/seek (especially on a WAN link) and the first position
  // updates are noisy. Mirrors jellyfin-web's post-command arming delay
  // (`maxDelaySpeedToSync / 2`). Only affects freshly-issued commands; ongoing
  // playback long after the command is unaffected.
  static const int _correctionWarmupMs = 1500;

  // Every few seconds in a group: where this player is, and what looks wrong.
  // Reads only; nothing here changes what the player does.
  Timer? _groupTick;
  static const Duration _groupTickInterval = Duration(seconds: 5);
  static const int _offTimelineLimitMs = 500;
  final Map<String, DateTime> _troubleSince = {};

  // The last STATUS line, and when it was written.
  String? _loggedStatus;
  DateTime? _statusLoggedAt;
  static const Duration _statusEvery = Duration(minutes: 1);
  final Set<String> _troubleReported = {};

  late final SyncPlayCommandHandler _commandHandler;

  /// The start under way has its file open in the player, which can be told
  /// to play even while the rest of the load is still going.
  bool _startOpenedFile = false;
  late final SyncPlayMessageHandler _messageHandler;

  SyncPlayState _state = SyncPlayState();
  final _stateController = StreamController<SyncPlayState>.broadcast();

  Stream<SyncPlayState> get stateStream => _stateController.stream;

  SyncPlayState get state => _state;

  // Lifecycle state for reconnection
  String? _lastGroupId;

  // Previous WebSocket state — used to detect reconnect transitions in
  // `_handleConnectionState` so we can silently rejoin the last group.
  // The very first connect is naturally skipped because `_lastGroupId`
  // is null until the user joins a group for the first time.
  WebSocketConnectionState? _previousWsState;

  // Completer for waiting on group join confirmation
  Completer<bool>? _joinGroupCompleter;

  // Completer that resolves the next time `_startPlayback` finishes
  // (success or failure). Used by the loader UX for both initiator
  // and receivers.
  Completer<bool>? _startPlaybackCompleter;

  // PlaylistItemId currently being started (dedup against concurrent
  // PlayQueue updates issued by simultaneous initiators).
  String? _currentlyStartingPlaylistItemId;
  Completer<void>? _inFlightStartCompleter;

  // Told apart from a load that is still under way when the group stops.
  int _groupStops = 0;

  // Debounce: timestamp of the last `setNewQueue` API call so two
  // initiators don't fire two requests in the same second.
  DateTime? _lastSetNewQueueAt;

  // Player callbacks (delegated to command handler)
  set onPlay(SyncPlayPlayerCallback? callback) => _commandHandler.onPlay = callback;

  set onPause(SyncPlayPlayerCallback? callback) => _commandHandler.onPause = callback;

  set onSeek(SyncPlaySeekCallback? callback) => _commandHandler.onSeek = callback;

  set onStop(SyncPlayPlayerCallback? callback) => _commandHandler.onStop = callback;

  set getPositionTicks(SyncPlayPositionCallback? callback) => _commandHandler.getPositionTicks = callback;
  set getDurationTicks(SyncPlayPositionCallback? callback) => _commandHandler.getDurationTicks = callback;
  set getStartLatencyMs(int Function()? callback) => _commandHandler.getStartLatencyMs = callback;
  set waitUntilPlayable(Future<void> Function()? callback) => _commandHandler.waitUntilPlayable = callback;

  set isPlaying(bool Function()? callback) => _commandHandler.isPlaying = callback;

  set isBuffering(bool Function()? callback) => _commandHandler.isBuffering = callback;

  set onReportReady(SyncPlayReportReadyCallback? callback) => _commandHandler.onReportReady = callback;

  set onSetSpeed(SyncPlaySetSpeedCallback? callback) => _commandHandler.onSetSpeed = callback;

  set hasPlaybackRate(bool Function()? callback) => _commandHandler.hasPlaybackRate = callback;

  void log(String message) => syncplay_log.log(message);

  /// Apply the user's manual clock trim (milliseconds) to the running
  /// time-sync. Takes effect immediately for all subsequent drift/command
  /// timing without needing to rejoin.
  void setExtraTimeOffset(int milliseconds) {
    _timeSync?.extraOffset = Duration(milliseconds: milliseconds);
  }

  /// Mark that a SyncPlay command was executed locally.
  /// Used by player-side cooldown logic to avoid feedback loops.
  void markCommandExecuted([DateTime? at]) {
    _updateStateWith((state) => state.copyWith(
          lastCommandTime: at ?? clock.now().toUtc(),
        ));
  }

  /// Update buffering/reloading status used by SyncPlay integration.
  void setPlayerBufferingState(bool isBuffering) {
    if (isBuffering) {
      _syncCorrectionTimer?.cancel();
      _syncCorrectionTimer = null;
      final setSpeed = _commandHandler.onSetSpeed;
      // Only a group's correction is undone: the speed a person watches at
      // alone is theirs, and a film loaded again fell back to normal under a
      // screen that said otherwise.
      if (setSpeed != null && _state.isInGroup) {
        unawaited(
          setSpeed(1.0).catchError((Object error, StackTrace stackTrace) {
            log('SyncPlay: Failed to reset speed while buffering: $error');
          }),
        );
      }
      // Every load comes through here, group or not, and outside a group
      // nothing clears this again. Creating or joining a group with a film
      // already playing then read as buffering until the next stall: no
      // Ready, so the group sat on this member, and no drift correction.
      if (!_state.isInGroup) return;
      _updateStateWith((state) => state.copyWith(
            correctionState: state.correctionState.copyWith(
              playerIsBuffering: true,
              syncEnabled: false,
              activeStrategy: SyncCorrectionStrategy.none,
            ),
          ));
      return;
    }

    _updateStateWith((state) => state.copyWith(
          correctionState: state.correctionState.copyWith(
            playerIsBuffering: false,
            syncEnabled: true,
          ),
        ));
  }

  /// Reset correction strategy/state when commands are cleared, on stop,
  /// or around rejoin flows.
  void resetCorrectionState({
    String reason = 'reset',
    bool syncEnabled = true,
  }) {
    _syncCorrectionTimer?.cancel();
    _syncCorrectionTimer = null;

    final setSpeed = _commandHandler.onSetSpeed;
    if (setSpeed != null) {
      unawaited(
        setSpeed(1.0).catchError((Object error, StackTrace stackTrace) {
          log('SyncPlay: Failed to reset speed during correction reset: $error');
        }),
      );
    }
    _commandHandler.clearLastCommand();

    log('SyncPlay: Reset correction state ($reason)');
    _updateStateWith((state) => state.copyWith(
          correctionState: state.correctionState.copyWith(
            activeStrategy: SyncCorrectionStrategy.none,
            // The player's own reading still counts; this is only the record
            // of an edge, which a member leaving mid-stall never saw the end of.
            playerIsBuffering: false,
            syncEnabled: syncEnabled,
            playbackDiffMillis: 0,
            syncAttempts: 0,
          ),
        ));
  }

  /// Correction thresholds adapted to this client's live link quality and
  /// recent correction history.
  ///
  /// On a LAN (ping/jitter ≈ 0) this returns the stock config unchanged. On a
  /// WAN the band widens with `ping + jitter` (see [adaptiveCorrectionConfig]),
  /// and once the client has been correcting repeatedly (chronic lag) the band
  /// widens further and hard SkipToSync is disabled — a seek on a slow link
  /// only rebuffers and makes it worse, so we hold with gentle SpeedToSync and
  /// let the client sit a little behind rather than chase endlessly.
  SyncCorrectionConfig _effectiveCorrectionConfig() {
    var base = _state.correctionConfig;
    // Best-effort mode while casting: the receiver's Seek has 1-second
    // granularity and each seek on a transcode is a visible interruption, so
    // only correct genuinely large gaps instead of chasing sub-second sync.
    final casting = _ref.read(videoPlayerProvider).isCasting;
    if (casting && base.minDelaySkipToSyncMs < _castMinSkipToSyncMs) {
      base = base.copyWith(minDelaySkipToSyncMs: _castMinSkipToSyncMs);
    }
    final timeSync = _timeSync;
    if (timeSync == null) {
      return base;
    }
    final over = (_consecutiveCorrections - _chronicLagThreshold).clamp(0, 6);
    final extraSlack = 1.0 + 0.5 * over;
    final config = adaptiveCorrectionConfig(
      base: base,
      pingMs: timeSync.ping.inMilliseconds,
      jitterMs: timeSync.jitter.inMilliseconds,
      extraSlackMultiplier: extraSlack,
    );
    if (_consecutiveCorrections >= _chronicLagThreshold) {
      // Chronic lag: stop hard-seeking and hold with gentle SpeedToSync — but
      // only when the player actually has rate control. On a rate-less player
      // (cast receiver, DLNA) a seek is the only correction that exists;
      // disabling it would silence correction entirely.
      if (_commandHandler.hasPlaybackRate?.call() == true) {
        return config.copyWith(useSkipToSync: false);
      }
    }
    return config;
  }

  /// Floor for SkipToSync while casting (ms) — receiver seeks are coarse and
  /// expensive, so only correct drift a viewer would genuinely notice.
  static const double _castMinSkipToSyncMs = 3000;

  /// Record that a correction fired at [now], tracking how many have fired in
  /// quick succession (the chronic-lag streak).
  void _recordCorrection(DateTime now) {
    final last = _lastCorrectionAt;
    if (last != null && now.difference(last) <= _correctionStreakWindow) {
      _consecutiveCorrections++;
    } else {
      _consecutiveCorrections = 1;
    }
    _lastCorrectionAt = now;
  }

  /// Update current playback drift against estimated SyncPlay server time.
  ///
  /// Drift is computed as:
  /// `estimatedServerPositionTicks - currentLocalPositionTicks`.
  /// Positive means local player is behind, negative means ahead.
  void updatePlaybackDrift({
    required int currentPositionTicks,
    DateTime? at,
  }) {
    if (!_commandHandler.canAttemptSyncCorrection(_state)) {
      return;
    }

    final lastCommand = _commandHandler.lastCommand;
    if (lastCommand == null) {
      return;
    }

    final when = DateTime.tryParse(lastCommand.when);
    if (when == null) {
      return;
    }

    final now = (at ?? clock.now().toUtc());
    final remoteNow = _timeSync?.localDateToRemote(now) ?? now;
    final elapsedMs = remoteNow.difference(when).inMilliseconds;

    // Warm-up grace: skip correction for the first stretch after a fresh
    // command while the player settles. Late commands (large elapsed) and
    // long-running playback are unaffected.
    if (elapsedMs >= 0 && elapsedMs < _correctionWarmupMs) {
      return;
    }

    final estimatedServerTicks = lastCommand.positionTicks + millisecondsToTicks(elapsedMs);
    final diffTicks = estimatedServerTicks - currentPositionTicks;
    final diffMillis = ticksToMilliseconds(diffTicks).toDouble();
    final correctionConfig = _effectiveCorrectionConfig();
    final correctionState = _state.correctionState;
    final strategy = selectSyncCorrectionStrategy(
      config: correctionConfig,
      state: correctionState,
      diffMillis: diffMillis,
      hasPlaybackRate: _commandHandler.hasPlaybackRate?.call() == true,
    );

    if (strategy == SyncCorrectionStrategy.speedToSync) {
      _recordCorrection(now);
      _applySpeedToSync(
        diffMillis: diffMillis,
        config: correctionConfig,
        now: now,
      );
      return;
    }

    if (strategy == SyncCorrectionStrategy.skipToSync) {
      _recordCorrection(now);
      _applySkipToSync(
        diffMillis: diffMillis,
        targetPositionTicks: estimatedServerTicks,
        config: correctionConfig,
        now: now,
      );
      return;
    }

    // No correction needed this sample. If we're not mid-correction and the
    // drift is inside the (adaptive) tolerance band, the client has caught up
    // — clear the chronic-lag streak so tolerances tighten back to normal.
    if (correctionState.activeStrategy == SyncCorrectionStrategy.none &&
        diffMillis.abs() < correctionConfig.minDelaySpeedToSyncMs) {
      _consecutiveCorrections = 0;
      _lastCorrectionAt = null;
    }

    // Nothing reads these but the diagnostics, and a state written once a
    // second woke every listener on the provider for a number that had not
    // moved. Written when it has moved by a visible amount.
    if ((diffMillis - correctionState.playbackDiffMillis).abs() < 50) return;
    _updateStateWith((state) => state.copyWith(
          correctionState: state.correctionState.copyWith(
            playbackDiffMillis: diffMillis,
            lastSyncAt: now,
          ),
        ));
  }

  /// Estimate where the group's playhead is right now by extrapolating from
  /// the last `Unpause`/`Seek` command timestamp. Falls back to
  /// `state.positionTicks` if no command context is available — that value
  /// is the position from the most recent state update, which may be tens
  /// of seconds stale during continuous playback.
  int estimateCurrentGroupPositionTicks() {
    final lastCommand = _commandHandler.lastCommand;
    final timeSyncService = _timeSync;
    if (lastCommand == null || timeSyncService == null) {
      return _state.positionTicks;
    }
    final when = DateTime.tryParse(lastCommand.when);
    if (when == null) {
      return _state.positionTicks;
    }
    // Only extrapolate from Unpause-style commands; Pause leaves the playhead
    // frozen at the command's positionTicks.
    if (lastCommand.command != SyncPlayCommand.unpause) {
      return lastCommand.positionTicks;
    }
    final remoteNow = timeSyncService.localDateToRemote(clock.now().toUtc());
    final elapsedMs = remoteNow.difference(when).inMilliseconds;
    return lastCommand.positionTicks + millisecondsToTicks(elapsedMs);
  }

  void _startGroupTick() {
    _groupTick?.cancel();
    _groupTick = Timer.periodic(_groupTickInterval, (_) => _onGroupTick());
  }

  void _stopGroupTick() {
    _groupTick?.cancel();
    _groupTick = null;
    _loggedStatus = null;
    _statusLoggedAt = null;
    _troubleSince.clear();
    _troubleReported.clear();
  }

  void _onGroupTick() {
    final playing = _commandHandler.isPlaying?.call();
    final buffering = _commandHandler.isBuffering?.call();
    final position = _commandHandler.getPositionTicks?.call();
    final group = _state.groupState;
    final loaded = _ref.read(playBackModel)?.item.id;
    final item = _state.playingItemId;
    final running = group == SyncPlayGroupState.playing && _commandHandler.lastCommand?.command == SyncPlayCommand.unpause;
    // Positive when this player is behind the group.
    final behindMs =
        position == null || !running ? null : ticksToMilliseconds(estimateCurrentGroupPositionTicks() - position).round();

    // Two thirds of a long session's log was this line, every five seconds,
    // saying the same. Written when something in it changes, and once a
    // minute while the group plays, for the position and the clock.
    final now = clock.now();
    final status = 'group=${group.name} members=${_state.participants.length} item=$item loaded=$loaded '
        'playing=$playing buffering=$buffering';
    final lastAt = _statusLoggedAt;
    if (status != _loggedStatus ||
        (group == SyncPlayGroupState.playing && (lastAt == null || now.difference(lastAt) >= _statusEvery))) {
      _loggedStatus = status;
      _statusLoggedAt = now;
      log('SyncPlay: STATUS $status pos=${position == null ? null : ticksToMilliseconds(position)}ms '
          'behindGroup=${behindMs}ms clock=${_timeSync?.offset.inMilliseconds}ms ping=${_timeSync?.ping.inMilliseconds}ms');
    }
    _saveSession();

    _watch('not-playing', group == SyncPlayGroupState.playing && playing != true, const Duration(seconds: 8),
        'the group plays and this player does not (loaded=$loaded, item=$item, buffering=$buffering)');
    _watch('wrong-item', item != null && loaded != item, const Duration(seconds: 8),
        'the group is on $item and this player has $loaded');
    _watch('group-waiting', group == SyncPlayGroupState.waiting, const Duration(seconds: 10),
        'the group is held up (playing=$playing, buffering=$buffering, members=${_state.participants})');
    _watch('off-timeline', behindMs != null && behindMs.abs() > _offTimelineLimitMs, const Duration(seconds: 15),
        'correction is not closing ${behindMs}ms');
  }

  /// Reports [code] once it has lasted [after], and again when it ends.
  void _watch(String code, bool bad, Duration after, String detail) {
    final now = clock.now();
    if (!bad) {
      final since = _troubleSince.remove(code);
      if (_troubleReported.remove(code) && since != null) {
        log('SyncPlay: PROBLEM over: $code, after ${now.difference(since).inSeconds}s');
      }
      return;
    }
    final since = _troubleSince.putIfAbsent(code, () => now);
    if (now.difference(since) >= after && _troubleReported.add(code)) {
      syncplay_log.problem(code, detail);
    }
  }

  void _applySpeedToSync({
    required double diffMillis,
    required SyncCorrectionConfig config,
    required DateTime now,
  }) {
    final setSpeed = _commandHandler.onSetSpeed;
    if (setSpeed == null) {
      return;
    }
    _commandHandler.noteDriftAfterResume(diffMillis);

    // Rate-capped, window-stretched catch-up: closes the gap smoothly instead
    // of the official client's unbounded `1 + diff/T` (which hits ~4x for a 3 s
    // gap and jolts audio/video, especially on a slow link). See
    // [computeSpeedToSync].
    final plan = computeSpeedToSync(
      diffMillis: diffMillis,
      baseDurationMs: config.speedToSyncDurationMs,
    );
    final speed = plan.rate;
    final resetDuration = Duration(
      milliseconds: plan.durationMs.round(),
    );

    _syncCorrectionTimer?.cancel();
    unawaited(
      setSpeed(speed).catchError((Object error, StackTrace stackTrace) {
        log('SyncPlay: Failed to apply SpeedToSync rate: $error');
      }),
    );
    log(
      'SyncPlay: SpeedToSync applied '
      '(speed=${speed.toStringAsFixed(2)}, '
      'diffMs=${diffMillis.toStringAsFixed(1)})',
    );

    _updateStateWith((state) => state.copyWith(
          correctionState: state.correctionState.copyWith(
            playbackDiffMillis: diffMillis,
            lastSyncAt: now,
            activeStrategy: SyncCorrectionStrategy.speedToSync,
            syncEnabled: false,
            syncAttempts: state.correctionState.syncAttempts + 1,
          ),
        ));

    _syncCorrectionTimer = Timer(resetDuration, () {
      final resetSpeed = _commandHandler.onSetSpeed;
      if (resetSpeed != null) {
        unawaited(
          resetSpeed(1.0).catchError((Object error, StackTrace stackTrace) {
            log('SyncPlay: Failed to reset speed after SpeedToSync: $error');
          }),
        );
      }
      _updateStateWith((state) => state.copyWith(
            correctionState: state.correctionState.copyWith(
              activeStrategy: SyncCorrectionStrategy.none,
              syncEnabled: true,
            ),
          ));
    });
  }

  void _applySkipToSync({
    required double diffMillis,
    required int targetPositionTicks,
    required SyncCorrectionConfig config,
    required DateTime now,
  }) {
    final seek = _commandHandler.onSeek;
    if (seek == null) {
      return;
    }

    _syncCorrectionTimer?.cancel();
    // To where the group will be when the seek is done, where that is known:
    // aimed at where it is now, the player lands the length of a seek behind
    // and has to be hurried along after all.
    final seekLead = _commandHandler.seekLeadMs.clamp(0, 2000);
    unawaited(
      seek(targetPositionTicks + millisecondsToTicks(seekLead)).catchError((Object error, StackTrace stackTrace) {
        log('SyncPlay: Failed to apply SkipToSync seek: $error');
      }),
    );
    log(
      'SyncPlay: SkipToSync applied '
      '(targetTicks=$targetPositionTicks, '
      'diffMs=${diffMillis.toStringAsFixed(1)})',
    );

    _updateStateWith((state) => state.copyWith(
          correctionState: state.correctionState.copyWith(
            playbackDiffMillis: diffMillis,
            lastSyncAt: now,
            activeStrategy: SyncCorrectionStrategy.skipToSync,
            syncEnabled: false,
            syncAttempts: state.correctionState.syncAttempts + 1,
          ),
        ));

    final cooldownDuration = Duration(
      milliseconds: (config.maxDelaySpeedToSyncMs / 2.0).round(),
    );
    _syncCorrectionTimer = Timer(cooldownDuration, () {
      _updateStateWith((state) => state.copyWith(
            correctionState: state.correctionState.copyWith(
              activeStrategy: SyncCorrectionStrategy.none,
              syncEnabled: true,
            ),
          ));
    });
  }

  JellyfinOpenApi get _api => _ref.read(jellyApiProvider).api;

  /// Subscribe SyncPlay to the shared app-level WebSocket.
  ///
  /// The socket itself is owned by [JellyfinWebSocketController] and is
  /// connected/disconnected off `userProvider`; SyncPlay only attaches
  /// its message/state listeners and starts time-sync.
  Future<void> connect() async {
    final user = _ref.read(userProvider);
    if (user == null) {
      log('SyncPlay: Cannot connect without user');
      return;
    }

    // Activate the shared socket provider and grab its notifier.
    final ws = _ref.read(jellyfinWebSocketControllerProvider.notifier);

    // Idempotent: if we are already subscribed, do nothing. (This path
    // is hit every time the SyncPlay sheet re-opens via loadGroups().)
    if (_wsStateSubscription != null) {
      log('SyncPlay: connect() called but already subscribed; reusing shared socket');
      // The clock may have stopped being measured while there was no group;
      // opening the sheet again is a reason to measure it.
      _timeSync?.start();
      return;
    }

    // Initialize time sync (SyncPlay-owned, not part of the socket).
    _timeSync = TimeSyncService(_api);
    // Forward every fresh ping measurement to the server. The server schedules
    // the group's resume/seek `When` at `max(2 * highestReportedPing, 500ms)`
    // in the future; a high-latency member that never reports its ping is
    // assumed to be 500ms and receives every command *after* `When`, forcing a
    // catch-up seek on each resume. Reporting our real ping pushes the group's
    // start moment out far enough that even the laggy member gets the command
    // in time. Mirrors jellyfin-web (`sendSyncPlayPing` on every sync update).
    _timeSync!.onMeasurement = () {
      // Not while rejoining after a drop: the drop took this session out of
      // the group, so the ping only fetched a NotInGroup. The join reports
      // one itself once it is in.
      if (_state.isInGroup && !_rejoining) {
        unawaited(reportPing());
      }
    };
    // Apply the user's persisted manual clock trim to this fresh time-sync.
    _timeSync!.extraOffset = Duration(
      milliseconds: _ref.read(syncPlaySettingsProvider).timeOffsetMs,
    );
    _timeSync!.keepPolling = () => _state.isInGroup;
    _timeSync!.needsFastSync = () => _wantsFastClock(_state);
    _timeSync!.start();

    _wsStateSubscription = ws.connectionState.listen(_handleConnectionState);
    _wsMessageSubscription = ws.messages.listen(_handleMessage);

    // The shared socket is app-owned and is usually already connected by
    // the time the user opens SyncPlay. The re-broadcast stream does not
    // replay, so seed from the current state — otherwise `isConnected`
    // would stay false and `joinGroup` would be blocked.
    _handleConnectionState(ws.currentState);
  }

  /// Detach SyncPlay from the shared WebSocket.
  ///
  /// Does NOT close the socket — it is app-owned and shared. Leaving a
  /// SyncPlay group no longer tears down the connection.
  Future<void> disconnect() async {
    resetCorrectionState(
      reason: 'disconnect',
      syncEnabled: false,
    );
    await leaveGroup(forget: false);
    _resetGroupLifecycleState();
    _commandHandler.cancelPendingCommands();
    await _wsMessageSubscription?.cancel();
    await _wsStateSubscription?.cancel();
    _wsMessageSubscription = null;
    _wsStateSubscription = null;
    _timeSync?.dispose();
    _timeSync = null;
    _updateState(SyncPlayState());
  }

  /// List available SyncPlay groups
  Future<List<GroupInfoDto>> listGroups() async => await fetchGroups() ?? [];

  /// The server's groups, or null when it could not be asked - which is not
  /// the same as there being none. Every look at the group list goes through
  /// here.
  Future<List<GroupInfoDto>?> fetchGroups() async {
    try {
      final response = await _api.syncPlayListGet();
      if (!response.isSuccessful) {
        log('SyncPlay: Failed to list groups: ${response.statusCode}');
        return null;
      }
      return response.body ?? [];
    } catch (e) {
      log('SyncPlay: Failed to list groups: $e');
      return null;
    }
  }

  /// Create a new SyncPlay group
  Future<GroupInfoDto?> createGroup(String groupName) async {
    try {
      final response = await _api.syncPlayNewPost(
        body: NewGroupRequestDto(groupName: groupName),
      );
      return response.body;
    } catch (e) {
      log('SyncPlay: Failed to create group: $e');
      return null;
    }
  }

  /// Make a group and be in it: answers once the server has confirmed the
  /// join that making it is, or null when either did not happen. The server
  /// puts the maker in the group it makes, so this is a join like any other
  /// and waits the way [joinGroup] does.
  Future<GroupInfoDto?> startGroup(String groupName) async {
    if (!_state.isConnected && !await _reviveSocket()) {
      log('SyncPlay: Failed to create group - WebSocket could not be reconnected');
      return null;
    }
    final completer = _joinGroupCompleter = Completer<bool>();
    final group = await createGroup(groupName);
    final groupId = group?.groupId;
    if (groupId == null) {
      if (identical(_joinGroupCompleter, completer)) _completeJoinRequest(false);
      return null;
    }
    final joined = await completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => _state.isInGroup && _state.groupId == groupId,
    );
    if (identical(_joinGroupCompleter, completer)) _joinGroupCompleter = null;
    return joined ? group : null;
  }

  /// Join an existing SyncPlay group
  /// Returns true only after receiving GroupJoined confirmation from WebSocket
  ///
  /// [knownParticipants] is the group's member list as the caller already has
  /// it. Without it the server is asked first, which is a round trip in front
  /// of the join itself.
  Future<bool> joinGroup(String groupId, {List<String>? knownParticipants}) async {
    // Check if already in a group
    if (_state.isInGroup) {
      log('SyncPlay: Already in a group, leaving first...');
      await leaveGroup(forget: false);
    }

    if (groupId != _joiningGroupId) _abandonJoin();

    // Check if WebSocket is connected. A dropped socket used to end the
    // attempt here - the join POST was never sent, so neither the app (which
    // logged this at INFO) nor the server had any record of it, and the user
    // saw a bare "Failed to join group". Pressing Join is the clearest signal
    // there is that the socket is wanted, so use it to heal one first.
    if (!_state.isConnected && !await _reviveSocket()) {
      log('SyncPlay: Failed to join group - WebSocket could not be reconnected');
      return false;
    }

    final ws = _ref.read(jellyfinWebSocketControllerProvider.notifier);
    log('SyncPlay: Joining group: $groupId '
        '(socket=${ws.currentState}, isConnected=${_state.isConnected}, '
        'isInGroup=${_state.isInGroup}, lastGroupId=$_lastGroupId)');
    // Whether this user is already in the group from another device. The
    // server lists each user once, so after the join it will still list
    // this name once; the second device is counted here, where it is known.
    final myName = _ref.read(userProvider)?.name;
    final participants = knownParticipants ?? await _participantsOf(groupId);
    final alreadyIn = myName != null && (participants?.contains(myName) ?? false);
    final confirmed = await _sendJoinRequest(groupId);
    if (confirmed && alreadyIn && _state.isInGroup && _state.groupId == groupId) {
      _updateStateWith((state) => state.copyWith(participants: [...state.participants, myName]));
    }
    // `_lastGroupId` is stamped in `_onGroupJoined` from the server
    // frame (source of truth), so it is correct even if a slow socket
    // makes this call reconcile/return before `GroupJoined` lands.
    log(confirmed
        ? 'SyncPlay: Group join confirmed'
        : 'SyncPlay: Failed to join group - no GroupJoined confirmation for $groupId');
    return confirmed;
  }

  /// The participants of the group this session is in, as the server lists
  /// them, or null when there is no group or the server cannot be asked.
  Future<List<String>?> _fetchParticipants() async {
    final groupId = _state.groupId;
    if (groupId == null) return null;
    return _participantsOf(groupId);
  }

  Future<List<String>?> _participantsOf(String groupId) async {
    final groups = await fetchGroups();
    return groups?.firstWhereOrNull((group) => group.groupId == groupId)?.participants?.toList();
  }

  /// Whether the server lists this user as a participant of [groupId].
  ///
  /// The authority on membership, used when the WebSocket does not say. It
  /// lists users, not sessions: the same user on another device, or in
  /// another window here, counts as well, so a yes cannot tell those apart.
  Future<bool> _isParticipant(String groupId) async {
    final userName = _ref.read(userProvider)?.name;
    if (userName == null || userName.isEmpty) return false;
    final participants = await _participantsOf(groupId) ?? const <String>[];
    final joined = participants.contains(userName);
    log('SyncPlay: membership check for $groupId -> $joined '
        '(participants=$participants, me=$userName)');
    return joined;
  }

  /// Ask the shared socket to come back up and wait briefly for it.
  ///
  /// Returns whether SyncPlay is connected by the time we give up. The wait is
  /// deliberately short: this sits between the user's press and the "failed to
  /// join" snackbar, so a server that is genuinely gone must still say so
  /// promptly rather than leaving the sheet spinning.
  Future<bool> _reviveSocket({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final ws = _ref.read(jellyfinWebSocketControllerProvider.notifier);
    log('SyncPlay: WebSocket not connected; reviving it before joining');
    await ws.ensureConnected();

    final deadline = clock.now().add(timeout);
    while (clock.now().isBefore(deadline)) {
      if (ws.currentState == WebSocketConnectionState.connected) {
        // The re-broadcast stream may not have reached `_handleConnectionState`
        // yet; adopt the socket's own truth so the join can proceed now.
        _handleConnectionState(WebSocketConnectionState.connected);
        log('SyncPlay: WebSocket revived');
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return _state.isConnected;
  }

  /// Send a Join request and wait for the matching `GroupJoined`
  /// message via the completer. Caller is responsible for any pre/post
  /// state management (e.g. `leaveGroup` first, `_lastGroupId` updates).
  /// Used by both [joinGroup] and [_attemptSilentRejoin].
  Future<bool> _sendJoinRequest(String groupId) async {
    final completer = _joinGroupCompleter = Completer<bool>();
    _joiningGroupId = groupId;
    if (_leftWhileJoining == groupId) _leftWhileJoining = null;
    try {
      // The POST's own answer was never looked at: only a thrown exception
      // was logged, so a non-2xx that did not throw left no trace and the
      // wait below simply timed out.
      final response = await _api.syncPlayJoinPost(
        body: JoinGroupRequestDto(groupId: groupId),
      );
      log('SyncPlay: join POST -> ${response.statusCode} '
          '${response.isSuccessful ? 'ok' : 'FAILED: ${response.error}'}');

      var unanswered = false;
      final confirmed = await completer.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () {
          unanswered = true;
          // The POST itself succeeded (no exception). Jellyfin keys
          // SyncPlay membership by session and `Join` is idempotent, so
          // a missing `GroupJoined` inside the window is almost always a
          // slow/stalled WebSocket — not a real rejection. Genuine
          // rejections arrive promptly as NotInGroup/GroupDoesNotExist
          // and complete the completer `false` long before this fires.
          // `_handleGroupJoined` also flips `isInGroup` whenever the
          // frame eventually lands (or after a silent rejoin), so
          // reconcile against the authoritative state instead of
          // reporting a false "Failed to join group".
          final joined = _state.isInGroup && _state.groupId == groupId;
          log('SyncPlay: GroupJoined not received within timeout; '
              'local isInGroup=$joined for $groupId');
          syncplay_log.problem('join-unanswered', 'no answer to the join of $groupId in 12s; the server sends it '
              'to the session the join came from, so the socket is in another one (compare the deviceId the '
              'socket connected with, and look for another copy of the app in the log\'s [copy N pid N] tags)');
          return joined;
        },
      );
      if (identical(_joinGroupCompleter, completer)) {
        _joinGroupCompleter = null;
      }
      // The push frame is not reliable on this server: the same join that
      // works one minute is answered 204 and then complete silence the next,
      // 60s after the socket connected, so it is not a startup race. The
      // group list says plainly whether we are in it, so ask rather than
      // report a failure the server does not agree with.
      // Only for silence: a join the server answered with a refusal is one.
      if (!confirmed && unanswered && await _isParticipant(groupId)) {
        log('SyncPlay: no GroupJoined frame, but the server lists us as a '
            'participant of $groupId - treating the join as successful');
        return true;
      }
      return confirmed;
    } catch (e) {
      log('SyncPlay: Failed to send join request: $e');
      if (identical(_joinGroupCompleter, completer)) {
        _completeJoinRequest(false);
      }
      return false;
    }
  }

  /// Complete and clear the pending join completer exactly once. Safe to
  /// call from the success path, the failure path, the leave/kick reset
  /// path, and a late-arriving `GroupJoined` — without ever risking a
  /// "Future already completed" or leaking a stale completer reference.
  void _completeJoinRequest(bool joined) {
    final completer = _joinGroupCompleter;
    _joinGroupCompleter = null;
    _joiningGroupId = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(joined);
    }
  }

  /// Called by message handler when GroupJoined is received.
  ///
  /// If the group is already playing/waiting/paused with an active item,
  /// auto-attach the local player to it. This mirrors `jellyfin-web`'s
  /// behavior — the group should not stall in Waiting because a fresh
  /// joiner forgot to click "Resume Playback".
  /// When a member joins, the server pauses everyone and waits for the
  /// newcomer to report ready. The hold buys nothing: a newcomer that
  /// reports ready later is handed the group's last command, position and
  /// all, and catches up on its own. And the official web client, joining
  /// with the item already playing, never reports ready at all - it plays
  /// on while everyone else sits paused until somebody presses play.
  ///
  /// So a Pause that lands right after a join is not carried out. The
  /// player keeps going and the server is asked to resume at once, which
  /// releases the group at the position it was paused at a moment ago -
  /// close enough to where this player is that nothing seeks. A pause this
  /// member asked for itself just before is left alone.
  bool _absorbJoinHoldPause(String? command) {
    if (command != 'Pause') return false;
    final now = clock.now();
    final joinedAt = _userJoinedAt;
    if (joinedAt == null || now.difference(joinedAt) > const Duration(seconds: 3)) return false;
    final pausedAt = _lastPauseRequestAt;
    if (pausedAt != null && now.difference(pausedAt) < const Duration(seconds: 5)) return false;
    if (_commandHandler.isPlaying?.call() != true) return false;
    log('SyncPlay: hold for a joining member; playing on and asking the group to resume');
    // Not straight away: a Stop reaches the group as this same Pause with the
    // Stop right behind it, and a resume sent in between starts the stopped
    // group up again.
    final stops = _groupStops;
    Timer(_joinHoldResumeDelay, () {
      if (stops == _groupStops && _state.isInGroup) unawaited(requestUnpause());
    });
    return true;
  }

  static const Duration _joinHoldResumeDelay = Duration(milliseconds: 40);

  /// The playlist item this player is actually on: the one it was told to
  /// load, not whichever the last queue update named. The two differ for
  /// the moment between the group stepping on and this player catching up,
  /// and a step request sent then must name the item being left, or the
  /// group is stepped twice.
  String? _loadedPlaylistItemId;

  /// The playlist item to step from, or null when the group has already
  /// moved past what this player is on - in which case the step is the
  /// other member's, and it has been made.
  String? _stepFromPlaylistItemId(String what) {
    final loaded = _loadedPlaylistItemId ?? _state.playlistItemId;
    if (loaded == null) {
      log('SyncPlay: Cannot request $what - no current playlist item');
      return null;
    }
    final groupCurrent = _state.playlistItemId;
    if (groupCurrent != null && groupCurrent != loaded) {
      log('SyncPlay: Not requesting $what - the group has already moved on from $loaded to $groupCurrent');
      return null;
    }
    return loaded;
  }

  /// Set on joining, cleared by the queue the server sends right after.
  bool _expectingJoinQueue = false;

  void _onNewPlaylist(bool isEmpty) {
    if (!_expectingJoinQueue) return;
    _expectingJoinQueue = false;
    if (isEmpty) unawaited(_adoptUnmanagedPlayback());
  }

  /// Whether the group's queue was made from a player standing paused, which
  /// a new queue would otherwise set going for everyone.
  bool _adoptedWhilePaused = false;

  /// A group with nothing queued while one of its members is playing.
  ///
  /// A group created with something already playing here takes that as its
  /// queue. The server builds a new group's queue from the now-playing queue
  /// clients report, and this one reports none: left alone, the group waited
  /// half a minute on its own creator, every member's commands named no item,
  /// and jellyfin-web dropped them all.
  ///
  /// The official web client keeps whatever it was already playing when it
  /// creates or joins a group, without putting it in the group's queue, and
  /// then sends its pauses and resumes as group commands with no item. A
  /// member joining that group is handed an empty queue and has nothing to
  /// play them on. When that happens, ask the server what the other members
  /// are playing and make that the group's queue, at their position - which
  /// is what everyone expected the group to be doing anyway.
  Future<void> _adoptUnmanagedPlayback() async {
    final own = _ref.read(playBackModel);
    if (own != null && _state.participants.length <= 1) {
      await _makeGroupQueueOfOwnPlayback(own);
      return;
    }
    final myDeviceId = _ref.read(userProvider)?.credentials.serverDeviceId;
    final names = _state.participants.toSet();
    try {
      final sessions = (await _api.sessionsGet()).body ?? const <SessionInfoDto>[];
      final playing = sessions.firstWhereOrNull((session) =>
          session.deviceId != myDeviceId &&
          session.nowPlayingItem?.id != null &&
          (session.userName == null || names.contains(session.userName)));
      if (playing == null) {
        log('SyncPlay: group has no queue and nobody in it is playing; waiting '
            '(here=${own?.item.id}, members=${_state.participants}, sessions=${sessions.length})');
        // Joining a group of people who play nothing while this device
        // plays: they are added to what plays here.
        if (own != null && _state.isInGroup) await _makeGroupQueueOfOwnPlayback(own);
        return;
      }
      final itemId = playing.nowPlayingItem!.id!;
      final ticks = playing.playState?.positionTicks ?? 0;
      if (!_state.isInGroup) return;
      log('SyncPlay: group has no queue; adopting what ${playing.userName} plays on '
          '${playing.deviceName}: $itemId at $ticks');
      await setNewQueue(itemIds: [itemId], playingItemPosition: 0, startPositionTicks: ticks);
    } catch (e) {
      log('SyncPlay: could not adopt the group\'s playback: $e');
    }
  }

  /// The group's queue made of what plays here, at its position.
  Future<void> _makeGroupQueueOfOwnPlayback(PlaybackModel own) async {
    final ids = own.queue.map((item) => item.id).toList();
    final at = ids.indexOf(own.item.id);
    final ticks = _commandHandler.getPositionTicks?.call() ?? 0;
    _adoptedWhilePaused = _commandHandler.isPlaying?.call() != true;
    log('SyncPlay: group has no queue; making it what plays here: ${own.item.id} at $ticks');
    final sent = await setNewQueue(
      itemIds: at >= 0 ? ids : [own.item.id],
      playingItemPosition: at >= 0 ? at : 0,
      startPositionTicks: ticks,
    );
    if (!sent) _adoptedWhilePaused = false;
  }

  void _onGroupJoined() {
    _expectingJoinQueue = true;
    _startGroupTick();
    // Time sync stops itself once there is no group to keep in step with,
    // so being in one starts it again. Without this the ping was never
    // reported and the offset froze at the few samples taken before joining.
    _timeSync?.start();
    // Straight away, not at the next measurement: until it hears a ping the
    // server counts a new member as half a second away and plans every
    // resume a full second ahead for the whole group.
    unawaited(reportPing());
    resetCorrectionState(
      reason: 'group_joined',
      syncEnabled: true,
    );
    // Stamp `_lastGroupId` from the authoritative server frame, not the
    // awaited `joinGroup` bool. A slow socket can make `_sendJoinRequest`
    // time out (reconciled false) and only deliver `GroupJoined` after
    // `joinGroup` already returned — without this, the reconnect
    // silent-rejoin invariant (`_handleConnectionState`) would be lost
    // even though we are genuinely in the group. This only fires on a
    // real `GroupJoined`, so it is still "only on confirmation".
    _lastGroupId = _state.groupId ?? _lastGroupId;
    _detachedFromGroup = false;
    _saveSession(force: true);
    _completeJoinRequest(true);
    final showSnackbar = _state.groupName != null;
    if (showSnackbar) {
      _showGroupSnackbar(
        (l) => l.syncPlayJoinedGroup(_state.groupName ?? ''),
      );
    }

    // An idle group sends no queue at all, whoever else is in it.
    if (_state.groupState == SyncPlayGroupState.idle) _onNewPlaylist(true);

    final hasActiveItem = _state.playingItemId != null &&
        (_state.groupState == SyncPlayGroupState.playing ||
            _state.groupState == SyncPlayGroupState.waiting ||
            _state.groupState == SyncPlayGroupState.paused);

    if (hasActiveItem) {
      // If the local player is already showing this exact item, skip
      // the reload. This is the silent-rejoin path (WS dropped during
      // a brief doze, user is still mid-playback locally): reloading
      // would tear the player back to ticks=0 and the subsequent
      // reportReady(positionTicks: 0) inside loadPlaybackItem would
      // be broadcast by the server as the new group position,
      // resetting every other client. The server's authoritative
      // position is preserved server-side; the next Pause/Unpause/Seek
      // command will resync our local player without a reload.
      final currentPlayback = _ref.read(playBackModel);
      final alreadyLoaded = currentPlayback?.item.id == _state.playingItemId;
      if (alreadyLoaded) {
        log('SyncPlay: Joined group with active item ${_state.playingItemId} '
            'already loaded locally; skipping reload (silent rejoin)');
      } else {
        log('SyncPlay: Joined group with active item ${_state.playingItemId} '
            '(state=${_state.groupState.name}); auto-loading playback');
        unawaited(rejoinPlayback());
      }
    }
  }

  /// Called by message handler when NotInGroup/GroupDoesNotExist is received
  void _onGroupJoinFailed() {
    // The one branch that meant "the server rejected the join" logged
    // nothing, so a rejection and a stalled socket looked identical from the
    // outside - both surfaced as a bare "failed to join". A rejoin after a
    // drop says how it ended itself (see [_onGroupGone]).
    if (!_rejoining) {
      log('SyncPlay: server reported GroupJoinFailed '
          '(socket=${_ref.read(jellyfinWebSocketControllerProvider.notifier).currentState}, '
          'isInGroup=${_state.isInGroup}, groupId=${_state.groupId})');
    }
    _completeJoinRequest(false);
  }

  /// Why the last group was lost, for the tests.
  @visibleForTesting
  SyncPlayGroupGone? lastGroupGone;

  /// A frame that says this session is in no group: what it means is decided
  /// in one place ([decideGroupGone]), and said once.
  void _onGroupGone(SyncPlayGoneFrame frame, {required bool wasInGroup}) {
    final reason = decideGroupGone(frame, wasInGroup: wasInGroup, rejoining: _rejoining);
    if (reason == null) return;
    lastGroupGone = reason;
    if (reason == SyncPlayGroupGone.connectionLost) _rejoinRefused = true;
    log('SyncPlay: out of group $_lastGroupId: ${reason.name} (${frame.name})');
    notifyGroupGone(reason);
  }

  /// Called when we leave or are kicked; cancel pending commands and clear
  /// processing state.
  ///
  /// Local playback deliberately survives. Leaving a group is not a reason to
  /// stop watching - you are simply watching on your own from here - and having
  /// the video close out from under you was the more surprising of the two
  /// behaviours. What the stop used to protect against, a later command acting
  /// on media the group has nothing to do with, is handled by
  /// [_detachedFromGroup] where commands arrive.
  void _onGroupLeftOrKicked() {
    _stopGroupTick();
    _detachedFromGroup = true;
    _resetGroupLifecycleState();
    _commandHandler.cancelPendingCommands();
    resetCorrectionState(
      reason: 'group_left_or_kicked',
      syncEnabled: false,
    );
    _updateStateWith((s) => s.copyWith(
          isProcessingCommand: false,
          processingCommandType: null,
          playingItemId: null,
          playlistItemId: null,
          startPlaybackInProgress: false,
          startingPlaylistItemId: null,
        ));
  }

  /// The group was stopped: every player closes and the members stay in, as
  /// on jellyfin-web, until somebody starts something. The server goes to Idle
  /// without saying so. A player left open here showed the group as playing,
  /// and play in it held everyone for a member whose player had closed.
  void _onGroupStopped() {
    log('SyncPlay: the group was stopped; closing the player');
    _groupStops++;
    _preparedNext = null;
    // Whatever is still loading ends here, and must not stand in for a start
    // of the same item that comes after this.
    _currentlyStartingPlaylistItemId = null;
    _commandHandler.cancelPendingCommands();
    resetCorrectionState(reason: 'group_stopped');
    _updateStateWith((s) => s.copyWith(
          groupState: SyncPlayGroupState.idle,
          playingItemId: null,
          playlistItemId: null,
        ));
    _stopLocalPlayback();
  }

  /// Stop and dispose the local video player & playback model so no
  /// leftover media can resume after the SyncPlay session ended.
  ///
  /// Deferred to a microtask: this method is reached from a synchronous
  /// chain that started inside a WebSocket message handler — the
  /// `_stateController.add(_state)` from `_updateStateWith` fires the
  /// Riverpod-side `state = newState` listener synchronously, which in
  /// turn re-enters every `syncPlayProvider` listener (including
  /// `videoPlayerProvider`). Reading `videoPlayerProvider` /
  /// `playBackModel.notifier` while that re-entrant chain is still on
  /// the stack throws `CircularDependencyError`. Yielding to a microtask
  /// breaks out of that chain without changing observable behaviour:
  /// the player is still stopped, the playback model is still cleared.
  void _stopLocalPlayback() {
    Future<void>.microtask(() {
      try {
        unawaited(_ref.read(videoPlayerProvider).stop());
        _ref.read(playBackModel.notifier).update((_) => null);
        _ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
      } catch (e) {
        log('SyncPlay: Failed to stop local playback after leave: $e');
      }
    });
  }

  /// Returns `true` once the user has left or been kicked while a
  /// long-running playback start is in progress. Callers must check this
  /// between every `await` so they don't push a player route or resume
  /// media for a group we no longer belong to.
  bool _shouldAbortStartPlayback() => !_state.isInGroup;

  /// Clear all in-memory bookkeeping that is only meaningful while in a
  /// group. Called from `leaveGroup`, `_onGroupLeftOrKicked`, and
  /// `disconnect` so that a subsequent rejoin starts from a clean slate.
  ///
  /// In particular: `_lastSetNewQueueAt` was previously leaking past
  /// leaveGroup, which silently debounced the first `setNewQueue` after
  /// rejoin within 1s.
  void _resetGroupLifecycleState() {
    _preparedNext = null;
    _lastSetNewQueueAt = null;
    _currentlyStartingPlaylistItemId = null;
    _inFlightStartCompleter = null;
    if (_startPlaybackCompleter != null && !_startPlaybackCompleter!.isCompleted) {
      _startPlaybackCompleter!.complete(false);
    }
    _startPlaybackCompleter = null;
    _completeJoinRequest(false);
  }

  Timer? _playingRecoveryTimer;

  /// When server reports Playing, ensure player is actually playing (per docs: recover if Unpause command was missed).
  ///
  /// The StateUpdate normally arrives TOGETHER with an Unpause command that
  /// is scheduled a few hundred ms in the future so every client starts at
  /// the same wall-clock moment. Starting playback here immediately made
  /// every unpause begin early and then crawl at 0.2x speed until the group
  /// position caught up. So: only treat this as a missed Unpause after
  /// giving the scheduled command a real chance to fire.
  void _onStateUpdateToPlaying() {
    _timeSync?.hurry();
    _playingRecoveryTimer?.cancel();
    if (_commandHandler.hasScheduledCommand) return;
    final commandThen = _commandHandler.lastCommand;
    _playingRecoveryTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!_state.isInGroup || _state.groupState != SyncPlayGroupState.playing) return;
      if (_commandHandler.hasScheduledCommand) return;
      // The Pause came in since, and on a slow link the state saying so can
      // be some way behind it: this player is where the group wants it.
      final commandNow = _commandHandler.lastCommand;
      if (commandNow?.command == SyncPlayCommand.pause && !identical(commandNow, commandThen)) return;
      // Still loading: the end of the load follows the group itself.
      if (_state.startPlaybackInProgress) return;
      if (_commandHandler.isPlaying?.call() != true) {
        log('SyncPlay: State is Playing but player not playing, triggering play (missed Unpause recovery)');
        // At the group's position where it is known, not wherever the
        // player happens to be standing.
        if (!_commandHandler.resumeFromLastCommand()) _commandHandler.onPlay?.call();
      }
    });
  }

  /// The item has just become playable. A group that is waiting for this
  /// member resumes everyone once it hears Ready, and nothing is needed
  /// here; a group that is already playing does not wait, and its resume
  /// either arrived mid-load and was held or was issued before this member
  /// was listening. Either way it is carried out now, at the position the
  /// group has reached.
  void _followGroupAfterLoad() {
    if (!_state.isInGroup) return;
    final last = _commandHandler.lastCommand;
    if (last == null) return;
    final current = _state.playlistItemId;
    if (last.playlistItemId.isNotEmpty && current != null && last.playlistItemId != current) return;
    if (last.command == SyncPlayCommand.seek) {
      if (_state.groupState == SyncPlayGroupState.waiting) _commandHandler.catchUpSeekAfterLoad();
      return;
    }
    if (last.command != SyncPlayCommand.unpause) return;
    final held = _commandHandler.hasHeldUnpause;
    if (!held && _state.groupState != SyncPlayGroupState.playing) return;
    // A held resume replaced whatever was on its way, even if that has not
    // noticed yet.
    if (!held && _commandHandler.hasScheduledCommand) return;
    log('SyncPlay: the group is already playing; following its last resume');
    _commandHandler.resumeFromLastCommand();
  }

  /// Back in step with a group that is still playing while this player is
  /// not. For a pause this member carried out before the group agreed to it:
  /// if the group never did - the request was lost, or refused - the player
  /// would otherwise sit paused in a group that plays on.
  void followGroupIfPlaying() {
    if (_commandHandler.isPlaying?.call() == true) return;
    _followGroupAfterLoad();
  }

  /// What this device last played, for the tracks chosen on it.
  PlaybackModel? _lastModel;

  /// [model] with its queue in the order of the group's.
  ///
  /// A model made for a group's item finds its own queue - the show, in
  /// order - while the group steps through the server's, and the two differ
  /// whenever the group was started shuffled: the next-up card named the
  /// episode after this one, and the step went somewhere else entirely.
  ///
  /// Left alone when the group's queue is the one item, which is a group
  /// started from something already playing: there the player's own queue
  /// is what gets handed to the group on a step.
  PlaybackModel _inGroupOrder(PlaybackModel model) {
    final group = _messageHandler.groupQueue;
    if (group.length < 2) return model;
    final known = _knownForGroup(model);
    final ordered = group.ordered(known);
    final nextId = nextQueuedItemId;
    final missing = group.missingFrom(known.keys);
    log('SyncPlay: queue: the group has ${group.length} items, ${group.length - missing.length} of them known here; '
        'next in the group is ${nextId == null ? 'nothing' : known[nextId]?.name ?? nextId}, '
        'this player would have named ${model.nextVideo?.name ?? 'nothing'}');
    // Every member, not only whoever started it, sees the group's whole
    // queue: a member who joined, or was handed a collection, used to know
    // only what plays and what comes next.
    if (missing.isNotEmpty) unawaited(_fillGroupQueue(missing));
    if (ordered.length < 2) return model;
    return model.updatePlaybackQueue(
      PlaybackQueueState.fromQueue(
        ordered,
        initialItemId: model.item.id,
        repeatMode: model.playbackQueue.repeatMode,
      ),
    );
  }

  /// The group's items this device has seen, from any queue it played or
  /// was handed: so a queue edit does not fetch them all again.
  final Map<String, ItemBaseModel> _groupItems = {};

  Map<String, ItemBaseModel> _knownForGroup(PlaybackModel model) => {
        ..._groupItems,
        for (final item in model.queue) item.id: item,
        model.item.id: model.item,
      };

  /// The group's queue around [item], where every item of it is known here:
  /// the model made for [item] then needs no list of the whole show, which
  /// [_inGroupOrder] would only put aside for this one. Null for a queue of
  /// one, where the show's list is what a step goes by.
  List<ItemBaseModel>? _knownGroupQueue(ItemBaseModel item) {
    final group = _messageHandler.groupQueue;
    if (group.length < 2 || !group.itemIds.contains(item.id)) return null;
    final known = {
      ..._groupItems,
      for (final queued in _lastModel?.queue ?? const <ItemBaseModel>[]) queued.id: queued,
      item.id: item,
    };
    return group.missingFrom(known.keys).isEmpty ? group.ordered(known) : null;
  }

  /// The group's items being fetched, so a change to the queue meanwhile
  /// asks only for what is new in it.
  final Set<String> _groupItemsAsked = {};

  /// Fetches those of [missing] - the group's items this player has never
  /// seen - that are not on their way already, and puts the group's queue in
  /// the player once they are here.
  Future<void> _fillGroupQueue(Set<String> missing) async {
    final ids = missing.difference(_groupItemsAsked);
    if (ids.isEmpty) return;
    _groupItemsAsked.addAll(ids);
    try {
      await ids.slices(80).mapConcurrent(3, (chunk) async {
        final response = await _ref.read(jellyApiProvider).itemsGet(
          ids: chunk,
          fields: const [ItemFields.primaryimageaspectratio, ItemFields.parentid, ItemFields.providerids],
        );
        for (final item in response.body?.items ?? const <ItemBaseModel>[]) {
          _groupItems[item.id] = item;
        }
      });
      log('SyncPlay: queue: fetched ${ids.length} of the group\'s items');
      _followGroupQueue();
    } catch (e) {
      log('SyncPlay: queue: could not fetch the group\'s items: $e');
    } finally {
      _groupItemsAsked.removeAll(ids);
    }
  }

  /// The player's queue put in the group's order, as it stands now.
  void _followGroupQueue() {
    final model = _ref.read(playBackModel);
    if (model == null || !_state.isInGroup) return;
    final group = _messageHandler.groupQueue;
    if (group.length < 2 || !group.itemIds.contains(model.item.id)) return;
    final ordered = group.ordered(_knownForGroup(model));
    if (ordered.length < 2) return;
    final playingId = model.item.id;
    _ref.read(playBackModel.notifier).update(
          (state) => state?.item.id == playingId
              ? state!.updatePlaybackQueue(
                  PlaybackQueueState.fromQueue(
                    ordered,
                    initialItemId: playingId,
                    repeatMode: state.playbackQueue.repeatMode,
                  ),
                )
              : state,
        );
  }

  /// Something was added to the group's queue, moved in it or taken out:
  /// the player here follows, fetching what it has not seen.
  void _onGroupQueueChanged() {
    final model = _ref.read(playBackModel);
    if (model == null) return;
    for (final item in model.queue) {
      _groupItems[item.id] = item;
    }
    final missing = _messageHandler.groupQueue.missingFrom(_knownForGroup(model).keys);
    if (missing.isNotEmpty) {
      unawaited(_fillGroupQueue(missing));
    } else {
      _followGroupQueue();
    }
  }

  /// The model to carry choices over from when loading [itemId] again.
  PlaybackModel? _earlierModelOf(String itemId) => _lastModel?.item.id == itemId ? _lastModel : null;

  /// How long loading an item took this device the last few times, from
  /// opening the file to Ready answered, in milliseconds.
  final List<int> _loadTimesMs = [2000, 2000];

  /// How far ahead of a playing group to load: what a load usually takes,
  /// the middle one of the last few. One slow load - the first of a file
  /// nobody has opened yet took a phone five seconds - must not set it: the
  /// next, done in two, then stood ready for three more waiting for the
  /// group to arrive.
  int get _loadLeadMs {
    final sorted = [..._loadTimesMs]..sort();
    return (sorted[sorted.length ~/ 2] + 150).clamp(600, 5000);
  }

  /// Whether the group is playing the current item right now, so that an
  /// item loaded at its position would come up behind it.
  bool get _groupIsRunning {
    final last = _commandHandler.lastCommand;
    if (last == null || last.command != SyncPlayCommand.unpause) return false;
    if (!_commandHandler.hasHeldUnpause && _state.groupState != SyncPlayGroupState.playing) return false;
    final current = _state.playlistItemId;
    return last.playlistItemId.isEmpty || current == null || last.playlistItemId == current;
  }

  /// A playback model being built for the item this member is about to put
  /// in the group's queue. See [prepareStart].
  ({String itemId, int positionTicks, DateTime at, Future<PlaybackModel?> model})? _preparedStart;

  /// Start building the playback model for [item] now, ahead of the group.
  ///
  /// Whoever presses play has the item in hand, but the model was only asked
  /// for once the queue had been sent, the server had sent it back to the
  /// group and the item had been fetched again by its id: two round trips
  /// and a fetch in which nothing was loading. The model is built alongside
  /// them instead, and [_startPlayback] picks it up when the queue arrives.
  void prepareStart(ItemBaseModel item, Duration startPosition, {List<ItemBaseModel>? queue}) {
    if (!_state.isInGroup) return;
    final model = _ref.read(playbackModelHelper).createPlaybackModel(
          null,
          item,
          oldModel: _earlierModelOf(item.id),
          libraryQueue: queue,
          startPosition: startPosition,
          startAheadOfFullItem: true,
        );
    model.ignore();
    _preparedStart = (
      itemId: item.id,
      positionTicks: startPosition.inMicroseconds * 10,
      at: clock.now(),
      model: model,
    );
  }

  /// The model prepared for [itemId] at [positionTicks], if there is one and
  /// it is still what the group is starting. Handed out once.
  Future<PlaybackModel?>? _takePreparedStart(String itemId, int positionTicks) {
    final prepared = _preparedStart;
    _preparedStart = null;
    if (prepared == null || prepared.itemId != itemId) return null;
    if (clock.now().difference(prepared.at) > const Duration(seconds: 20)) return null;
    // A transcode is set up for the position it was asked at.
    if ((prepared.positionTicks - positionTicks).abs() > ticksPerSecond) return null;
    return prepared.model;
  }

  _PreparedNext? _preparedNext;

  /// Sets up the group's next item near the end of the one playing, for
  /// [_startPlayback] to pick up when the group goes on: the item and its
  /// playback info were asked for only then, one after the other, while
  /// everybody waited. A second call for the same place in the queue does
  /// nothing.
  ///
  /// The group is told nothing, and the server only answers questions: a
  /// conversion starts when its stream is opened, which this does not do.
  void prepareNext() {
    final itemId = nextQueuedItemId;
    final placeId = _nextPlaceId;
    if (!_state.isInGroup || _state.startPlaybackInProgress || itemId == null || placeId == null) return;
    // Another item here than the group's is about to be replaced, and the
    // same item once more is not loaded again.
    final playingId = _ref.read(playBackModel)?.item.id;
    if (playingId == null || playingId != _state.playingItemId || playingId == itemId) return;
    if (_ref.read(offlineStateProvider)) return;
    final asked = _preparedNext;
    if (asked?.placeId == placeId && identical(asked?.basis.languages, _ref.read(languagePreferencesProvider))) return;
    log('SyncPlay: setting up the next item $itemId ahead');
    final next = _preparedNext = _PreparedNext(placeId: placeId, basis: _modelBasis(), at: clock.now());
    unawaited(_buildNext(next, itemId));
  }

  Future<void> _buildNext(_PreparedNext next, String itemId) async {
    try {
      final item = await _ref.read(jellyApiProvider).itemOrNull(itemId);
      if (item == null || !identical(_preparedNext, next)) return;
      final model = await _ref.read(playbackModelHelper).createPlaybackModel(
            null,
            item,
            libraryQueue: _knownGroupQueue(item),
            startPosition: Duration.zero,
            itemIsFresh: true,
            openLiveStream: false,
          );
      // A show stands for whichever episode is next by then, and a download
      // only stood in for a server that did not answer.
      if (model?.item.id != itemId) return;
      if (model is DirectPlaybackModel || model is TranscodePlaybackModel) next.model = model;
    } catch (e) {
      log('SyncPlay: setting up the next item failed: $e');
    }
  }

  /// The server's id for the place in the queue a step forward lands on.
  String? get _nextPlaceId => groupQueue.placeIds.elementAtOrNull(groupQueue.index + 1);

  /// What a playback model is made from besides the item: made from anything
  /// else, one set up ahead is not what would be made now.
  _ModelBasis _modelBasis() {
    final user = _ref.read(userProvider);
    final settings = _ref.read(videoPlayerSettingsProvider);
    return (
      userId: user?.id,
      userConfiguration: user?.userConfiguration,
      languages: _ref.read(languagePreferencesProvider),
      origin: _ref.read(playbackOriginProvider),
      profile: _ref.read(videoProfileProvider),
      maxHomeBitrate: settings.maxHomeBitrate,
      maxInternetBitrate: settings.maxInternetBitrate,
      homeInternet: _ref.read(connectivityStatusProvider).homeInternet,
      casting: _ref.read(videoPlayerProvider).isCasting,
    );
  }

  /// The model [prepareNext] made, when it is for the very place the group is
  /// starting, from the top, and would come out the same now. One still on its
  /// way is not waited for: its request may be stuck. Handed out once.
  PlaybackModel? _takePreparedNext(int positionTicks) {
    final next = _preparedNext;
    _preparedNext = null;
    if (next?.model == null || next!.placeId != _state.playlistItemId || positionTicks != 0) return null;
    if (clock.now().difference(next.at) > PreparedNextItem.maxAge) return null;
    return next.basis == _modelBasis() ? next.model : null;
  }

  /// Leave the current SyncPlay group.
  /// Resets processing state and cancels pending commands so playback is not stuck (per docs).
  ///
  /// [forget] when the person leaves the group themselves: the group is then
  /// not offered again on the next start. Not when the leave is a step on the
  /// way to another group, or the app letting go of SyncPlay.
  Future<void> leaveGroup({bool forget = true}) async {
    if (forget) forgetSession();
    // Whatever the server says to it: a leave that failed was undone by the
    // next reconnect.
    _lastGroupId = null;
    _abandonJoin();
    if (!_state.isInGroup) {
      return;
    }
    _stopGroupTick();
    _detachedFromGroup = true;
    try {
      await _api.syncPlayLeavePost();
      _resetGroupLifecycleState();
      _commandHandler.cancelPendingCommands();
      resetCorrectionState(
        reason: 'leave_group',
        syncEnabled: false,
      );
      _updateState(_state.copyWith(
        isInGroup: false,
        groupId: null,
        groupName: null,
        groupState: SyncPlayGroupState.idle,
        participants: [],
        isProcessingCommand: false,
        processingCommandType: null,
        positionTicks: 0,
        playlistItemId: null,
        playingItemId: null,
        startPlaybackInProgress: false,
        startingPlaylistItemId: null,
      ));
      log('SyncPlay: Left group, state reset');
    } catch (e) {
      log('SyncPlay: Failed to leave group: $e');
      _resetGroupLifecycleState();
      _commandHandler.cancelPendingCommands();
      resetCorrectionState(
        reason: 'leave_group_failed_local_reset',
        syncEnabled: false,
      );
      _updateState(_state.copyWith(
        isInGroup: false,
        groupId: null,
        groupName: null,
        groupState: SyncPlayGroupState.idle,
        participants: [],
        isProcessingCommand: false,
        processingCommandType: null,
        playingItemId: null,
        playlistItemId: null,
        startPlaybackInProgress: false,
        startingPlaylistItemId: null,
      ));
    }
  }

  /// Request pause
  Future<void> requestPause() async {
    if (!_state.isInGroup) {
      log('SyncPlay: Pause request dropped — not in group');
      return;
    }
    try {
      _lastPauseRequestAt = clock.now();
      log('SyncPlay: Sending Pause request');
      await _api.syncPlayPausePost();
    } catch (e) {
      log('SyncPlay: Failed to request pause: $e');
    }
  }

  /// Request unpause/play (server will move to Waiting until all clients report Ready, then broadcast Unpause).
  Future<void> requestUnpause() async {
    if (!_state.isInGroup) {
      return;
    }
    try {
      log('SyncPlay: Sending Unpause request');
      await _api.syncPlayUnpausePost();
    } catch (e) {
      log('SyncPlay: Failed to request unpause: $e');
    }
  }

  /// Request seek
  Future<void> requestSeek(int positionTicks) async {
    if (!_state.isInGroup) {
      log('SyncPlay: Seek request dropped — not in group');
      return;
    }
    log('SyncPlay: Sending Seek request ($positionTicks ticks)');
    try {
      await _api.syncPlaySeekPost(
        body: SeekRequestDto(positionTicks: positionTicks),
      );
    } catch (e) {
      log('SyncPlay: Failed to request seek: $e');
    }
  }

  /// What a step forward or back in the group's queue lands on, or null when
  /// the queue ends there. See [SyncPlayMessageHandler.nextQueuedItemId].
  String? get nextQueuedItemId => _messageHandler.nextQueuedItemId;
  String? get previousQueuedItemId => _messageHandler.previousQueuedItemId;

  /// The group's queue, with the server's id for each place in it.
  GroupQueue get groupQueue => _messageHandler.groupQueue;

  /// Puts [itemIds] in the group's queue: straight after what plays with
  /// [next], else at the end. Every member's queue follows the server's.
  Future<bool> queueInGroup(List<String> itemIds, {required bool next}) async {
    if (!_state.isInGroup || itemIds.isEmpty) return false;
    log('SyncPlay: queue: adding ${itemIds.length} ${next ? 'next' : 'at the end'}');
    try {
      final response = await _api.syncPlayQueuePost(
        body: QueueRequestDto(itemIds: itemIds, mode: next ? GroupQueueMode.queuenext : GroupQueueMode.queue),
      );
      return response.isSuccessful;
    } catch (e) {
      log('SyncPlay: queue: could not add: $e');
      return false;
    }
  }

  /// Moves [itemId]'s place in the group's queue to [newIndex].
  Future<bool> moveInGroup(String itemId, int newIndex) async {
    final place = _messageHandler.groupQueue.placeOf(itemId);
    if (!_state.isInGroup || place == null) return false;
    log('SyncPlay: queue: moving $itemId to $newIndex');
    try {
      final response = await _api.syncPlayMovePlaylistItemPost(
        body: MovePlaylistItemRequestDto(playlistItemId: place, newIndex: newIndex),
      );
      return response.isSuccessful;
    } catch (e) {
      log('SyncPlay: queue: could not move: $e');
      return false;
    }
  }

  /// Takes [itemIds] out of the group's queue - each one's place after what
  /// plays, where the lists show them.
  Future<bool> removeFromGroup(List<String> itemIds) async {
    final group = _messageHandler.groupQueue;
    final places = itemIds.map(group.placeOf).nonNulls.toList();
    if (!_state.isInGroup || places.isEmpty) return false;
    log('SyncPlay: queue: taking out ${places.length}');
    try {
      final response = await _api.syncPlayRemoveFromPlaylistPost(
        body: RemoveFromPlaylistRequestDto(playlistItemIds: places, clearPlaylist: false, clearPlayingItem: false),
      );
      return response.isSuccessful;
    } catch (e) {
      log('SyncPlay: queue: could not take out: $e');
      return false;
    }
  }

  /// Advance to the next item in the SyncPlay queue.
  ///
  /// Mirrors jellyfin-web's lightweight flow: the server only swaps the
  /// current playlist index and broadcasts a `PlayQueue` update with
  /// reason=`NextItem`. Pass the current `playlistItemId` so the server
  /// can reject the request if our view of the queue is stale.
  Future<void> requestNextItem() async {
    if (!_state.isInGroup) {
      log('SyncPlay: Cannot request NextItem - not in group');
      return;
    }
    final currentPlaylistItemId = _stepFromPlaylistItemId('NextItem');
    if (currentPlaylistItemId == null) return;
    log('SyncPlay: Sending NextItem request (from $currentPlaylistItemId)');
    try {
      await _api.syncPlayNextItemPost(
        body: NextItemRequestDto(playlistItemId: currentPlaylistItemId),
      );
    } catch (e) {
      log('SyncPlay: Failed to request NextItem: $e');
    }
  }

  /// Step back to the previous item in the SyncPlay queue. Symmetric with
  /// [requestNextItem].
  Future<void> requestPreviousItem() async {
    if (!_state.isInGroup) {
      log('SyncPlay: Cannot request PreviousItem - not in group');
      return;
    }
    final currentPlaylistItemId = _stepFromPlaylistItemId('PreviousItem');
    if (currentPlaylistItemId == null) return;
    log('SyncPlay: Sending PreviousItem request (from $currentPlaylistItemId)');
    try {
      await _api.syncPlayPreviousItemPost(
        body: PreviousItemRequestDto(playlistItemId: currentPlaylistItemId),
      );
    } catch (e) {
      log('SyncPlay: Failed to request PreviousItem: $e');
    }
  }

  /// Report buffering state.
  ///
  /// No-op while a local-only operation is active (track switch) so
  /// changing audio/subtitle locally does not pause the group.
  /// Report Buffering to the server. By default the position reported
  /// is the local player's current position; pass [positionTicks] to
  /// override (e.g. during a rejoin/initial-load where the local player
  /// is at 0 but the group is mid-playback — sending 0 there would
  /// make the server use it as the group's position and reset every
  /// other client to the start).
  Future<void> reportBuffering({int? positionTicks}) async {
    if (!_state.isInGroup) {
      return;
    }
    if (_state.isInLocalOnlyMode) {
      log('SyncPlay: Skipping reportBuffering (local-only mode)');
      return;
    }
    try {
      final when = _timeSync?.localDateToRemote(clock.now().toUtc());
      final ticks = positionTicks ?? _commandHandler.getPositionTicks?.call() ?? 0;
      await _api.syncPlayBufferingPost(
        body: BufferRequestDto(
          when: when,
          positionTicks: ticks,
          isPlaying: false,
          playlistItemId: _state.playlistItemId,
        ),
      );
    } catch (e) {
      log('SyncPlay: Failed to report buffering: $e');
    }
  }

  /// Report ready state (required for server to broadcast Unpause when
  /// in Waiting). Suppressed while local-only mode is active. Pass
  /// [positionTicks] to override the position sent — same rationale as
  /// [reportBuffering].
  ///
  /// [isPlaying] left out says what the player is doing; see
  /// [readyClaimsRunning].
  Future<void> reportReady({bool? isPlaying, int? positionTicks}) async {
    if (!_state.isInGroup) {
      return;
    }
    if (_state.isInLocalOnlyMode) {
      log('SyncPlay: Skipping reportReady (local-only mode)');
      return;
    }
    // Not while the media is still being loaded, unless the caller has told us
    // where it will be. Without a position of its own this reads the player's,
    // and a player with nothing loaded reads 0 - so a Waiting/Buffer arriving
    // mid-load had us announce that we were at the start of an episode we were
    // actually resuming twelve minutes into. The server schedules the group's
    // Unpause to reconcile that difference, which puts it twelve minutes in the
    // future, and every client sits on "playing" until it. The start itself
    // reports ready with the right position when it finishes.
    if (positionTicks == null && _state.startPlaybackInProgress) {
      log('SyncPlay: Skipping reportReady - playback is still starting, position not yet known');
      return;
    }
    // A load the group has moved on from: Ready goes out naming the item the
    // group is on now, at the place this file was opened, and is refused.
    if (_state.startPlaybackInProgress && _loadedPlaylistItemId != _state.playlistItemId) {
      log('SyncPlay: Skipping reportReady - the group moved on during this load');
      return;
    }
    try {
      final when = _timeSync?.localDateToRemote(clock.now().toUtc());
      // A member with nothing loaded - it closed its player and stayed in the
      // group - has no position of its own, and the zero it used to report
      // was refused by the server, which then kept everyone else waiting on
      // it. It is not watching and must not hold the group: it answers at the
      // place the group's last command named.
      final hasPlayer = _ref.read(playBackModel) != null;
      final ticks = positionTicks ??
          (hasPlayer
              ? _commandHandler.getPositionTicks?.call() ?? 0
              : _commandHandler.lastCommand?.positionTicks ?? _state.positionTicks);
      final running = _commandHandler.isPlaying?.call() == true;
      final claimsRunning = isPlaying ??
          readyClaimsRunning(
            playerRunning: running,
            hasPlayer: hasPlayer,
            positionTicks: ticks,
            durationTicks: _commandHandler.getDurationTicks?.call() ?? 0,
          );
      log('SyncPlay: Reporting Ready (isPlaying=$claimsRunning, positionTicks=$ticks'
          '${hasPlayer ? '' : ', nothing loaded'})');
      if (claimsRunning && running && when != null && _state.groupState == SyncPlayGroupState.waiting) {
        _commandHandler.rebaseResume(ticks, when);
      }
      await _api.syncPlayReadyPost(
        body: ReadyRequestDto(
          when: when,
          positionTicks: ticks,
          isPlaying: claimsRunning,
          playlistItemId: _state.playlistItemId,
        ),
      );
    } catch (e) {
      log('SyncPlay: Failed to report ready: $e');
    }
  }

  /// Run [body] as a "local-only" operation. While this runs the
  /// controller will not emit `Buffering`/`Ready` to the server and
  /// will trigger an immediate drift correction on completion so the
  /// local player catches up to the group time after a track reload.
  ///
  /// If the group is in `Playing` state when the operation finishes,
  /// the local player is explicitly resumed: media-kit on web does
  /// not reliably auto-play after `loadVideo` + `setAudioTrack` /
  /// `setSubtitleTrack`, and since we suppress `Buffering`/`Ready`
  /// reports the server never re-issues an `Unpause` command we could
  /// piggy-back on.
  Future<T> runLocalOnly<T>(Future<T> Function() body) async {
    final wasPlaying = _commandHandler.isPlaying?.call() ?? false;
    _updateStateWith(
      (state) => state.copyWith(
        localOnlyOperationCount: state.localOnlyOperationCount + 1,
      ),
    );
    try {
      return await body();
    } finally {
      _updateStateWith(
        (state) => state.copyWith(
          localOnlyOperationCount: (state.localOnlyOperationCount - 1).clamp(0, 1 << 30),
        ),
      );

      final shouldResume = wasPlaying || _state.groupState == SyncPlayGroupState.playing;
      if (shouldResume && _state.localOnlyOperationCount == 0 && _commandHandler.isPlaying?.call() == false) {
        log('SyncPlay: Resuming local playback after local-only switch');
        try {
          await _commandHandler.onPlay?.call();
        } catch (e) {
          log('SyncPlay: Failed to resume after local-only switch: $e');
        }
      }

      final ticks = _commandHandler.getPositionTicks?.call() ?? 0;
      updatePlaybackDrift(currentPositionTicks: ticks);
    }
  }

  /// Report ping to server
  Future<void> reportPing() async {
    if (!_state.isInGroup || _timeSync == null) {
      return;
    }
    try {
      await _api.syncPlayPingPost(
        body: PingRequestDto(ping: _timeSync!.ping.inMilliseconds),
      );
    } catch (e) {
      log('SyncPlay: Failed to report ping: $e');
    }
  }

  /// Set a new queue/playlist.
  ///
  /// Debounced to 1 second so two participants cannot race the same
  /// `setNewQueue` request and crash the player by triggering two
  /// concurrent `_startPlayback` flows.
  /// Returns `true` when the request was actually sent to the server,
  /// `false` when it was suppressed (not in group, or debounced).
  /// Callers awaiting the next `_startPlayback` (e.g. the loader UX in
  /// `_playSyncPlay`) need this to avoid waiting for a `PlayQueue`
  /// broadcast that will never arrive.
  Future<bool> setNewQueue({
    required List<String> itemIds,
    int playingItemPosition = 0,
    int startPositionTicks = 0,
  }) async {
    if (!_state.isInGroup) {
      log('SyncPlay: Cannot set queue - not in group');
      return false;
    }
    final now = clock.now().toUtc();
    final lastAt = _lastSetNewQueueAt;
    if (lastAt != null && now.difference(lastAt) < const Duration(seconds: 1)) {
      log('SyncPlay: Ignoring setNewQueue (debounced, last call '
          '${now.difference(lastAt).inMilliseconds}ms ago)');
      return false;
    }
    _lastSetNewQueueAt = now;
    try {
      final start = await _queueForGroup(itemIds, playingItemPosition, startPositionTicks);
      final body = PlayRequestDto(
        playingQueue: start.itemIds,
        playingItemPosition: start.position,
        startPositionTicks: start.startTicks,
      );
      log('SyncPlay: Setting new queue: ${start.itemIds.length} items, at ${start.position}, ${start.startTicks} ticks');
      final response = await _api.syncPlaySetNewQueuePost(body: body);
      log('SyncPlay: SetNewQueue response: ${response.statusCode} - ${response.body}');
      if (!response.isSuccessful) {
        _lastSetNewQueueAt = null;
        return false;
      }
      return true;
    } catch (e) {
      log('SyncPlay: Failed to set new queue: $e');
      _lastSetNewQueueAt = null;
      return false;
    }
  }

  /// What to hand a group for [itemIds]: never a show, and never a queue of
  /// one episode.
  ///
  /// jellyfin-web opens a lone episode or a show out into the episodes around
  /// it and then pairs those with the group's queue by place. A queue of one
  /// has no second place, the pairing throws, the error is only logged, and
  /// that member never starts and never says Ready: half a minute's wait, and
  /// the group plays on without it. Each Chudder, meanwhile, picks the
  /// episode of a show by what its own account has seen, so a show in the
  /// queue could have two members watching different things.
  ///
  /// So a lone item that belongs to a show becomes the show's queue with that
  /// item in its place; a show or a season starts from the next episode for
  /// the member who chose it, where they left it.
  Future<({List<String> itemIds, int position, int startTicks})> _queueForGroup(
    List<String> itemIds,
    int position,
    int startTicks,
  ) async {
    var result = (itemIds: itemIds, position: position, startTicks: startTicks);
    if (itemIds.length == 1) {
      final item = (await _ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: itemIds.single)).body;
      if (item is EpisodeModel || item is SeriesModel || item is SeasonModel) {
        final episodes = (await _ref.read(playbackModelHelper).collectQueue(item!)).whereType<EpisodeModel>().toList();
        final target = item is EpisodeModel ? item : episodes.nextUp;
        final at = target == null ? -1 : episodes.indexWhere((episode) => episode.id == target.id);
        if (at >= 0) {
          result = (
            itemIds: episodes.map((episode) => episode.id).toList(),
            position: at,
            startTicks: item is EpisodeModel ? startTicks : target!.userData.playBackPosition.inMicroseconds * 10,
          );
        }
      }
    }
    final window = groupQueueWindow(result.itemIds, result.position);
    return (itemIds: window.itemIds, position: window.position, startTicks: result.startTicks);
  }

  /// Returns a Future that completes the next time `_startPlayback`
  /// finishes. Used by the loader UX (initiator path).
  ///
  /// Resolves to `true` on successful playback start, `false` on
  /// error or timeout.
  Future<bool> awaitNextStartPlayback({
    Duration timeout = const Duration(seconds: 20),
  }) {
    final completer = _startPlaybackCompleter ??= Completer<bool>();
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        log('SyncPlay: awaitNextStartPlayback TIMED OUT after '
            '${timeout.inSeconds}s (no _startPlayback completion)');
        return false;
      },
    ).then((value) {
      log('SyncPlay: awaitNextStartPlayback resolved with success=$value');
      return value;
    });
  }

  /// Re-attach to the currently playing group item from outside the
  /// player route. Re-uses [_startPlayback] with the current group
  /// position so the local player jumps back into the running session.
  Future<bool> rejoinPlayback() async {
    final groupId = _state.groupId;
    final itemId = _state.playingItemId;
    if (!_state.isInGroup || groupId == null) {
      log('SyncPlay: rejoinPlayback called but not in a group');
      return false;
    }
    // Ask the server rather than guess. A Join for a group the session is
    // already in is a restore: the server sends this session the queue
    // with the group's live position, holds the others until it is ready,
    // and resumes everyone together - the same path a fresh join takes,
    // with the same handling for an item that is already loaded. The old
    // way started from a position estimated off the last command, and
    // reported that to a server which then dragged the whole group to it.
    // A start still under way when the player was closed ends on nothing. The
    // restore has to come after it, or it is taken for a repeat of that start.
    final inFlight = _inFlightStartCompleter;
    if (inFlight != null) {
      try {
        await inFlight.future.timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    log('SyncPlay: Resuming group playback by restoring the session in $groupId');
    final restored = awaitNextStartPlayback(timeout: const Duration(seconds: 8));
    try {
      final response = await _api.syncPlayJoinPost(body: JoinGroupRequestDto(groupId: groupId));
      if (!response.isSuccessful) {
        log('SyncPlay: restore POST -> ${response.statusCode} FAILED: ${response.error}');
      }
    } catch (e) {
      log('SyncPlay: Failed to send restore request: $e');
    }
    if (await restored) return true;

    // A server that answered with nothing: start from the best estimate.
    if (itemId == null) {
      log('SyncPlay: rejoinPlayback: no queue from the server and no item to fall back to');
      return false;
    }
    final positionTicks = estimateCurrentGroupPositionTicks();
    final pending = awaitNextStartPlayback();
    log('SyncPlay: No queue from the server; starting $itemId at $positionTicks (estimated)');
    unawaited(_startPlayback(itemId, positionTicks));
    return pending;
  }

  void _handleConnectionState(WebSocketConnectionState wsState) {
    log('SyncPlay: WebSocket connection state: $wsState');
    final isConnected = wsState == WebSocketConnectionState.connected;
    if (isConnected != _state.isConnected) {
      _updateState(_state.copyWith(isConnected: isConnected));
      log('SyncPlay: isConnected updated to: $isConnected');
    }

    // Detect a reconnect: previous state was not-connected and we are
    // now connected. The initial connect after `connect()` falls into
    // this branch too, but the `_lastGroupId != null` guard below makes
    // it a no-op until the user has actually been in a group.
    final wasConnected = _previousWsState == WebSocketConnectionState.connected;
    final isReconnect = isConnected && !wasConnected;
    _previousWsState = wsState;

    if (isReconnect) {
      // Before anything goes out on the new socket: the ping below would
      // otherwise be answered NotInGroup and read as being removed.
      if (_lastGroupId != null) _rejoining = true;
      // A fresh socket connection (initial or reconnect) may have a
      // stale clock offset. Refresh time-sync on every reconnect — a
      // safe superset of the old resume-only refresh that used to live
      // in the now-deleted _handleAppResume().
      if (_timeSync != null) {
        _timeSync!.start();
        unawaited(_timeSync!.forceUpdate());
      }

      if (_lastGroupId != null) {
        // ColorOS / aggressive Android battery savers can drop the
        // WebSocket during a brief window-focus loss — without a
        // corresponding `AppLifecycleState.paused` — so the lifecycle
        // observer can't catch it. Auto-rejoin here covers that case
        // and runs even when the app stayed in the foreground.
        log('SyncPlay: WS reconnected, attempting silent rejoin of $_lastGroupId');
        unawaited(_attemptSilentRejoin());
      }
    }
  }

  /// Rejoin the last-known group without going through `joinGroup`'s
  /// "leave first" path. Used after a transparent WebSocket reconnect
  /// where the local `isInGroup` flag may still be true (we never got
  /// a NotInGroup signal during the disconnect window) but the server
  /// may have already evicted us. The server is the source of truth:
  /// if it accepts the join, GroupJoined fires normally; if not, the
  /// existing NotInGroup / GroupDoesNotExist handlers run.
  ///
  /// Only the server saying the group is gone ends it. A request that got
  /// lost - a network that is up and not quite there yet, a server still
  /// starting - is made again for some two minutes: given up after one, the
  /// member was out of a group that was watching on without them.
  Future<void> _attemptSilentRejoin() async {
    final groupId = _lastGroupId;
    if (groupId == null || !_state.isConnected) {
      if (groupId != null) log('SyncPlay: WS not connected, skipping silent rejoin');
      _rejoining = false;
      return;
    }
    _rejoinRefused = false;
    final attempt = ++_rejoinAttempts;
    // Another connection since, a group joined or left by hand: not this
    // one's to go on with.
    bool stands() => attempt == _rejoinAttempts && _lastGroupId == groupId && _state.isConnected;
    try {
      for (final wait in const [1, 2, 4, 8, 15, 30, 30, 30, 0]) {
        if (await _sendJoinRequest(groupId)) {
          log('SyncPlay: Silent rejoin confirmed');
          return;
        }
        if (!stands()) return;
        if (_rejoinRefused || wait == 0) break;
        log('SyncPlay: Silent rejoin not confirmed; again in ${wait}s');
        await Future<void>.delayed(Duration(seconds: wait));
        // A join by hand is under way, or got there first.
        if (!stands() || _joinGroupCompleter != null) return;
      }
      if (!_rejoinRefused) log('SyncPlay: Silent rejoin given up; clearing _lastGroupId');
      _lastGroupId = null;
    } finally {
      if (attempt == _rejoinAttempts) _rejoining = false;
    }
  }

  /// A rejoin after a dropped connection is under way: the drop took this
  /// session out of its group, so the server's "not in a group" is expected
  /// until the rejoin is answered.
  bool _rejoining = false;

  /// The group whose join is on its way, and the one left while its was.
  String? _joiningGroupId;
  String? _leftWhileJoining;

  /// Lets go of a join that is on its way: its answer is not wanted any more.
  void _abandonJoin() {
    if (_joinGroupCompleter == null || _joiningGroupId == null) return;
    _leftWhileJoining = _joiningGroupId;
    _completeJoinRequest(false);
  }

  /// The server's yes to a join of [groupId] that was let go of meanwhile:
  /// nobody wants to be there, and it is told so. True when it was that.
  bool _unwantedJoin(String? groupId) {
    if (groupId == null || groupId != _leftWhileJoining) return false;
    _leftWhileJoining = null;
    log('SyncPlay: joined $groupId after leaving it; leaving again');
    // Not when another group is being joined or is in: that move took this
    // session out already, and a leave would end the new one.
    if (_joinGroupCompleter == null && !_state.isInGroup) {
      unawaited(
        _api.syncPlayLeavePost().then<void>(
              (_) {},
              onError: (Object e) => log('SyncPlay: Failed to leave group: $e'),
            ),
      );
    }
    return true;
  }

  /// Counts the rejoins, so an older one still waiting to try again stops.
  int _rejoinAttempts = 0;

  /// The server answered the rejoin that the group is gone (and that has been
  /// logged, by the frame that said so).
  bool _rejoinRefused = false;

  /// Set when we leave or are removed, cleared the moment we join anything.
  ///
  /// Leaving no longer stops local playback - you carry on watching on your own
  /// - so something has to make sure a command for a group we have walked away
  /// from cannot still act on the player. This is that something.
  ///
  /// Deliberately not `!_state.isInGroup`: that is briefly false in the middle
  /// of joining, and a command arriving in that window is the one that starts
  /// playback. Dropping it would leave every client sitting on "playing".
  bool _detachedFromGroup = false;

  void _handleMessage(Map<String, dynamic> message) {
    final messageType = message['MessageType'] as String?;
    final data = message['Data'];

    // Only its own: every message the socket carries came through here, and
    // a library refresh writes hundreds that are nothing to do with SyncPlay.
    if (messageType?.startsWith('SyncPlay') ?? false) {
      log('SyncPlay: Received WebSocket message: $messageType');
    }

    switch (messageType) {
      case 'SyncPlayCommand':
        final cmd = (data as Map<String, dynamic>)['Command'] as String?;
        log('SyncPlay: Received SyncPlayCommand: $cmd');
        if (_absorbJoinHoldPause(cmd)) break;
        if (_detachedFromGroup) {
          log('SyncPlay: Ignoring command "$cmd" - left the group');
          break;
        }
        _commandHandler.handleCommand(data, _state);
        break;
      case 'SyncPlayGroupUpdate':
        log('SyncPlay: GroupUpdate data: $data');
        final update = data as Map<String, dynamic>;
        if (update['Type'] == 'UserJoined') _userJoinedAt = clock.now();
        if (update['Type'] == 'GroupJoined' && _unwantedJoin((update['Data'] as Map?)?['GroupId'] as String?)) break;
        _messageHandler.handleGroupUpdate(data, _state);
        break;
      default:
        // Log unhandled message types for debugging
        if (messageType?.startsWith('SyncPlay') == true) {
          log('SyncPlay: Unhandled SyncPlay message type: $messageType');
        }
    }
  }

  /// Start playback of an item from SyncPlay.
  ///
  /// Guards against re-entrancy: if a `_startPlayback` is already in
  /// flight for the same playlist item, the duplicate call is ignored
  /// (this is the crash fix when two participants press play at the
  /// same time and the server broadcasts two PlayQueue updates back to
  /// back). If a different item is already starting, we wait for it
  /// to finish before kicking off the new one.
  Future<void> _startPlayback(String itemId, int startPositionTicks) async {
    // The PlayQueue(NewPlaylist) snapshot also arrives on silent rejoins and
    // reconnects; if the local player is already on this exact item, adopt it
    // instead of reloading — a reload tears playback to 0 and its
    // reportReady(0) gets broadcast as the new group position, resetting
    // everyone. Drift correction resyncs us to the group time on the next
    // command/sample.
    final currentPlayback = _ref.read(playBackModel);
    // Not while another item is on its way in: the model here is then the
    // one being left, and adopting it left the load to land on what the
    // group had just moved away from.
    if (currentPlayback?.item.id == itemId && !_state.startPlaybackInProgress) {
      log('SyncPlay: _startPlayback skipped — item $itemId already loaded locally (adopting)');
      _loadedPlaylistItemId = _state.playlistItemId;
      // Adopted, but not silently. The server has just marked this session
      // as buffering and holds the rest of the group until it reports ready;
      // joining while already watching the same film left them paused and
      // this one playing on, its own pause requests ignored by a group in
      // Waiting. Line up with the group's position first, so the Ready
      // carries it and the resume lands everyone in the same place.
      try {
        await _commandHandler.onPause?.call();
        // Close by, it starts when the group reaches it; a seek would only
        // show.
        final here = _commandHandler.getPositionTicks?.call() ?? startPositionTicks;
        if ((here - startPositionTicks).abs() > ticksPerSecond ~/ 2) {
          await _commandHandler.onSeek?.call(startPositionTicks);
        }
        // Ready has to mean ready here too: the group resumes on it.
        await _commandHandler.waitUntilPlayable?.call();
      } catch (e) {
        log('SyncPlay: could not line up adopted playback: $e');
      }
      final pending = _startPlaybackCompleter;
      _startPlaybackCompleter = null;
      if (pending != null && !pending.isCompleted) pending.complete(true);
      // The queue that named this item may be new to this player, which then
      // stops at the end of the file with nothing to go on to.
      _onGroupQueueChanged();
      await reportReady(positionTicks: startPositionTicks);
      // After the Ready: the resume it brings is still ahead of its time and
      // the Pause calls it off. Before it, the group goes to paused without
      // a word to anyone, and this member takes it to be waiting for good.
      if (_adoptedWhilePaused) {
        _adoptedWhilePaused = false;
        await requestPause();
        return;
      }
      _followGroupAfterLoad();
      return;
    }
    final dedupKey = _state.playlistItemId ?? itemId;
    if (_state.startPlaybackInProgress) {
      if (_currentlyStartingPlaylistItemId == dedupKey) {
        log('SyncPlay: _startPlayback skipped (already starting $dedupKey)');
        return;
      }
      log('SyncPlay: _startPlayback waiting for previous start to finish');
      final stopsWhileQueued = _groupStops;
      try {
        await _inFlightStartCompleter?.future.timeout(const Duration(seconds: 15));
      } catch (_) {
        // Fall through and try our own start anyway.
      }
      if (stopsWhileQueued != _groupStops) {
        log('SyncPlay: _startPlayback dropped for $itemId; the group stopped');
        return;
      }
    }

    // Items changing while one loads leave several starts waiting, and they
    // all wake together in no particular order. Only what the group is on
    // now is worth loading: the last one to run used to win, and a member
    // ended up on an episode the group had already left.
    if (_state.playingItemId != null && _state.playingItemId != itemId) {
      log('SyncPlay: _startPlayback dropped for $itemId; the group is on ${_state.playingItemId}');
      return;
    }

    // Whatever was scheduled was for the item this load is replacing.
    _commandHandler.cancelPendingCommands();
    _updateStateWith((state) => state.copyWith(isProcessingCommand: false, processingCommandType: null));

    final localCompleter = _startPlaybackCompleter ??= Completer<bool>();
    _inFlightStartCompleter = Completer<void>();
    _currentlyStartingPlaylistItemId = dedupKey;
    _loadedPlaylistItemId = _state.playlistItemId;
    _startOpenedFile = false;
    _updateStateWith((state) => state.copyWith(
          startPlaybackInProgress: true,
          startingPlaylistItemId: dedupKey,
        ));
    log('SyncPlay: _startPlayback called for item: $itemId, ticks: $startPositionTicks');

    var success = false;
    var overtaken = false;
    final stops = _groupStops;
    bool groupMovedOn() {
      final current = _state.playingItemId;
      overtaken = overtaken || stops != _groupStops || (current != null && current != itemId);
      if (overtaken) log('SyncPlay: _startPlayback for $itemId overtaken; the group is on $current');
      return overtaken;
    }

    try {
      final playerRouteAlreadyOpen = _ref.read(isVideoPlayerRouteOpenProvider);
      log('SyncPlay: Player route already open: $playerRouteAlreadyOpen');

      // Clear the old playback model BEFORE re-initializing. This prevents
      // the fire-and-forget stop() inside _initPlayer() from entering a
      // 1-second delayed playbackStopped flow that races against the new
      // loadPlaybackItem call (which also calls stop()). With playBackModel
      // null, every stop() becomes a no-op.
      // The item is asked for before the player is rebuilt, not after: the
      // two have nothing to do with each other, and the round trip used to
      // wait on the teardown.
      final preparedNext = _takePreparedNext(startPositionTicks);
      final prepared = _takePreparedStart(itemId, startPositionTicks) ??
          (preparedNext?.item.id == itemId ? Future.value(preparedNext) : null);
      final api = _ref.read(jellyApiProvider);
      final itemRequest = prepared == null ? (api.usersUserIdItemsItemIdGet(itemId: itemId)..ignore()) : null;
      log(prepared == null
          ? 'SyncPlay: Fetching item from API...'
          : 'SyncPlay: Using the playback model prepared ahead');
      if (!playerRouteAlreadyOpen) {
        // The minimized player's item goes without a stop report too.
        final left = _ref.read(playBackModel);
        if (left != null && left.item.id != itemId) {
          _ref.read(videoPlayerProvider.notifier).settleLeftGroupItem(left);
        }
        _ref.read(playBackModel.notifier).update((state) => null);
        await _ref.read(videoPlayerProvider.notifier).init();
      }
      if (_shouldAbortStartPlayback()) {
        log('SyncPlay: _startPlayback aborted after init (left group)');
        return;
      }

      final playbackHelper = _ref.read(playbackModelHelper);
      final startPosition = Duration(microseconds: startPositionTicks ~/ 10);

      PlaybackModel? playbackModel;
      if (prepared != null) {
        try {
          playbackModel = await prepared;
        } catch (e) {
          log('SyncPlay: the prepared playback model failed: $e');
        }
      }
      if (playbackModel == null) {
        final itemResponse = await (itemRequest ?? api.usersUserIdItemsItemIdGet(itemId: itemId));
        if (_shouldAbortStartPlayback()) {
          log('SyncPlay: _startPlayback aborted after item fetch (left group)');
          return;
        }
        final itemModel = itemResponse.body;

        if (itemModel == null) {
          log('SyncPlay: Failed to fetch item $itemId - response body was null');
          return;
        }
        log('SyncPlay: Fetched item: ${itemModel.name}');

        // Create playback model (context is optional - null for SyncPlay auto-play)
        log('SyncPlay: Creating playback model...');
        playbackModel = await playbackHelper.createPlaybackModel(
          null, // No context needed for SyncPlay
          itemModel,
          oldModel: _earlierModelOf(itemId),
          libraryQueue: _knownGroupQueue(itemModel),
          startPosition: startPosition,
          itemIsFresh: true,
        );
      }
      if (_shouldAbortStartPlayback()) {
        log('SyncPlay: _startPlayback aborted after playback model (left group)');
        return;
      }

      if (playbackModel == null) {
        log('SyncPlay: Failed to create playback model for $itemId');
        return;
      }
      log('SyncPlay: Playback model created successfully');
      if (groupMovedOn()) return;
      playbackModel = _inGroupOrder(playbackModel);

      // The player's screen, as soon as the player has the file. It used to
      // wait for the whole load - the track list read, Ready sent and
      // answered - while a play outside a group shows its player the moment
      // the file is opened, and the seconds in between looked like nothing
      // was happening. What is still to come is the group's to wait for, and
      // the player says so itself.
      var routeHandled = false;
      Future<void> showPlayer() async {
        if (routeHandled) return;
        routeHandled = true;
        if (_shouldAbortStartPlayback()) return;
        // The loader of whoever pressed play closes on this, and has to be
        // gone before the route goes up: it only ever closes a dialog that
        // is on top.
        if (!localCompleter.isCompleted) localCompleter.complete(true);
        if (identical(_startPlaybackCompleter, localCompleter)) _startPlaybackCompleter = null;
        await Future<void>.delayed(Duration.zero);
        if (_shouldAbortStartPlayback()) return;

        // Fullscreen for local playback; while casting the item plays on the
        // receiver and the app stays a minimized remote control (matching
        // loadPlaybackItem's cast handling — forcing fullscreen would open a
        // black local player over an active cast).
        final casting = _ref.read(videoPlayerProvider).isCasting;
        _ref.read(mediaPlaybackProvider.notifier).update(
              (state) => state.copyWith(
                state: casting ? VideoPlayerState.minimized : VideoPlayerState.fullScreen,
              ),
            );
        log('SyncPlay: Set state to ${casting ? 'minimized (casting)' : 'fullScreen'}');

        // Only push the player route when it isn't already on screen.
        // When the route is already open (e.g. User B whose player stayed
        // open), loadPlaybackItem already swapped the video content in the
        // existing player — pushing again would stack duplicate routes.
        if (casting || playerRouteAlreadyOpen) {
          log('SyncPlay: Player route already open, video reloaded in place');
          return;
        }
        final context = getNavigatorKey(_ref)?.currentContext;
        if (context == null) {
          log('SyncPlay: No navigator context available, player loaded but not opened fullscreen');
          return;
        }
        // openPlayer pushes a route via Navigator.push, whose Future
        // does not complete until the route is popped (i.e. the user
        // closes the player). Awaiting it would hold _startPlayback
        // open for as long as the player is visible — and with it
        // startPlaybackInProgress and the "Switching item…" overlay.
        // Fire-and-forget so we exit the load phase immediately.
        unawaited(_ref.read(videoPlayerProvider.notifier).openPlayer(context));
        log('SyncPlay: Pushed player route for $itemId');
      }

      // Joining a group that is playing: the position it handed over is
      // where it was, and it will be a second or two further on by the time
      // this file is open. Loaded at that old position the player then had
      // to seek - which on a phone is as slow as the load was - and still
      // came up seconds behind. It is loaded where the group will be instead,
      // and started when the group gets there.
      var loadPosition = startPosition;
      if (playbackModel is DirectPlaybackModel && _groupIsRunning) {
        final ahead = estimateCurrentGroupPositionTicks() + millisecondsToTicks(_loadLeadMs);
        loadPosition = Duration(microseconds: ahead ~/ 10);
        log('SyncPlay: the group is playing; loading ${_loadLeadMs}ms ahead of it, at $ahead ticks');
      }

      // Load and play
      log('SyncPlay: Loading playback item...');
      final loadTimer = clock.stopwatch()..start();
      final loadedCorrectly = await _ref.read(videoPlayerProvider.notifier).loadPlaybackItem(
            playbackModel,
            loadPosition,
            onOpened: () {
              _startOpenedFile = true;
              unawaited(showPlayer());
            },
          );
      if (loadedCorrectly) {
        _loadTimesMs.add(loadTimer.elapsedMilliseconds);
        if (_loadTimesMs.length > 5) _loadTimesMs.removeAt(0);
      }
      if (_shouldAbortStartPlayback()) {
        log('SyncPlay: _startPlayback aborted after loadPlaybackItem (left group)');
        // The player loaded media for a group we no longer belong to —
        // tear it back down so we don't display the abandoned video.
        _stopLocalPlayback();
        return;
      }
      if (stops != _groupStops) {
        log('SyncPlay: _startPlayback for $itemId finished after the group stopped');
        overtaken = true;
        _stopLocalPlayback();
        return;
      }

      if (!loadedCorrectly) {
        log('SyncPlay: Failed to load playback item $itemId');
        return;
      }
      success = true;
      log('SyncPlay: Playback item loaded successfully');
      // A player that does not say when it has opened gets its screen here.
      await showPlayer();
    } catch (e, stackTrace) {
      log('SyncPlay: Error starting playback: $e\n$stackTrace');
    } finally {
      _currentlyStartingPlaylistItemId = null;
      _updateStateWith((state) => state.copyWith(
            startPlaybackInProgress: false,
            startingPlaylistItemId: null,
          ));
      if (!success && overtaken) {
        // The start that overtook this one owes the group its Ready.
      } else if (!success) {
        // Failure or aborted-on-leave: clear the buffering flag so the rest
        // of the group is not stranded waiting on us.
        setPlayerBufferingState(false);
        if (_state.isInGroup) {
          unawaited(reportReady(isPlaying: false));
        }
      } else {
        _followGroupAfterLoad();
      }
      _inFlightStartCompleter?.complete();
      _inFlightStartCompleter = null;
      if (!localCompleter.isCompleted) {
        localCompleter.complete(success);
      }
      _startPlaybackCompleter = null;
    }
  }

  void _updateState(SyncPlayState newState) {
    final fastBefore = _wantsFastClock(_state);
    _state = newState;
    _stateController.add(newState);
    _watchWaiting();
    _hurryClockIfNowNeeded(fastBefore);
  }

  void _updateStateWith(SyncPlayState Function(SyncPlayState) updater) {
    final fastBefore = _wantsFastClock(_state);
    _state = updater(_state);
    _stateController.add(_state);
    _watchWaiting();
    _hurryClockIfNowNeeded(fastBefore);
  }

  /// The clock is measured quickly while the group plays or waits with
  /// others in it, and slowly otherwise (see [TimeSyncService.needsFastSync]).
  static bool _wantsFastClock(SyncPlayState state) =>
      (state.groupState == SyncPlayGroupState.playing || state.groupState == SyncPlayGroupState.waiting) &&
      state.participants.length > 1;

  /// Someone joined, or the group went to waiting or playing: a measurement
  /// put off for the slow pace comes when the fast pace would have had it,
  /// not up to a minute and a half later.
  void _hurryClockIfNowNeeded(bool fastBefore) {
    if (!fastBefore && _wantsFastClock(_state)) _timeSync?.hurry();
  }

  Timer? _waitingWatchdog;
  bool _waitedOutBuffering = false;

  /// How long the group may sit waiting before this member says Ready again.
  static const Duration _waitingReminder = Duration(seconds: 3);

  /// The server resumes a waiting group only once every member has said
  /// Ready, and says nothing about whose it is still missing. One that was
  /// never sent - a stall that ended while a command was being carried out,
  /// a reload that gave up - or was refused leaves everyone paused until
  /// somebody presses play. So while the group waits and this player is in
  /// fact ready, it says so again every few seconds.
  void _watchWaiting() {
    final waiting = _state.isInGroup && _state.groupState == SyncPlayGroupState.waiting;
    if (!waiting) {
      _waitingWatchdog?.cancel();
      _waitingWatchdog = null;
      return;
    }
    _waitingWatchdog ??= Timer.periodic(_waitingReminder, (timer) {
      // Some ways out of a wait are not announced: the last member the group
      // was waiting for leaving a paused group, for one. Asked now and then,
      // or this member would show a wait for as long as it stays in.
      if (timer.tick % 4 == 0) unawaited(_refreshGroupState());
      if (_state.startPlaybackInProgress || _state.isProcessingCommand || _state.isInLocalOnlyMode) return;
      if (_commandHandler.hasScheduledCommand) return;
      // A player that is really buffering is not ready - but one that is
      // paused reads as buffering for as long as it stays paused, so that
      // reading is only believed for one round.
      final buffering = _ref.read(playBackModel) != null && _commandHandler.isBuffering?.call() == true;
      final stalled = buffering && (_commandHandler.isPlaying?.call() == true || !_waitedOutBuffering);
      _waitedOutBuffering = buffering;
      if (stalled) return;
      log('SyncPlay: the group is still waiting; saying Ready again');
      unawaited(reportReady());
    });
  }

  /// The group's state as the server has it, for when it may have moved
  /// without saying.
  Future<void> _refreshGroupState() async {
    final groupId = _state.groupId;
    if (groupId == null) return;
    try {
      final info = (await _api.syncPlayIdGet(id: groupId)).body;
      final state = switch (info?.state) {
        GroupStateType.paused => SyncPlayGroupState.paused,
        GroupStateType.playing => SyncPlayGroupState.playing,
        GroupStateType.idle => SyncPlayGroupState.idle,
        _ => null,
      };
      if (state == null || !_state.isInGroup || _state.groupId != groupId) return;
      if (_state.groupState != SyncPlayGroupState.waiting) return;
      log('SyncPlay: the group left its wait without saying; it is ${state.name}');
      _updateStateWith((current) => current.copyWith(groupState: state));
      if (state == SyncPlayGroupState.playing) _onStateUpdateToPlaying();
    } catch (e) {
      log('SyncPlay: could not ask for the state of the group: $e');
    }
  }

  /// Display a SyncPlay-related snackbar through the global overlay.
  /// We never pass the navigator-key context to `FladderSnack`: that
  /// context isn't under any `Overlay`. The notification manager keeps
  /// a stored root context (set by `NotificationManagerInitializer`)
  /// that resolves to the root overlay.
  void _showGroupSnackbar(String Function(AppLocalizations l) message) => _messageHandler.showSnack(message);

  /// Tell the person the group is gone, and why (see [syncPlayGroupGoneMessage]).
  ///
  /// A group lost to a dropped connection can be started again with what it
  /// was playing: that is offered instead, and the offer says why. A group
  /// the person was removed from, or that ended, is not offered again.
  void notifyGroupGone(SyncPlayGroupGone reason) {
    if (reason != SyncPlayGroupGone.connectionLost) {
      forgetSession();
      _showGroupSnackbar((l) => syncPlayGroupGoneMessage(l, reason));
      return;
    }
    unawaited(() async {
      await _sessionWrite;
      final record = await _sessionStore.read();
      final offer = syncPlaySessionOfferFor(
        record,
        userId: _ref.read(userProvider)?.id,
        groups: const [],
        reason: reason,
      );
      if (offer != null) {
        _ref.read(syncPlaySessionOfferProvider.notifier).state = offer;
      } else {
        _showGroupSnackbar((l) => syncPlayGroupGoneMessage(l, reason));
      }
    }());
  }

  SyncPlaySessionStore get _sessionStore => _ref.read(syncPlaySessionStoreProvider);

  /// The last record written, and when: the record is brought up to date
  /// when something about the group changes, and otherwise only every
  /// [SyncPlaySessionRecord.refreshEvery].
  SyncPlaySessionRecord? _savedSession;
  Future<void>? _sessionWrite;

  /// Keep what this member's group is, plays and where, for the offer after a
  /// crash, a restart or a drop that ends the group.
  void _saveSession({bool force = false}) {
    final groupId = _state.groupId;
    final userId = _ref.read(userProvider)?.id;
    if (!_state.isInGroup || groupId == null || userId == null) return;
    final now = clock.now().toUtc();
    final itemId = _state.playingItemId;
    final model = _ref.read(playBackModel);
    final item = model?.item.id == itemId ? model?.item : null;
    final position = item != null
        ? _commandHandler.getPositionTicks?.call() ?? estimateCurrentGroupPositionTicks()
        : estimateCurrentGroupPositionTicks();
    final record = SyncPlaySessionRecord(
      userId: userId,
      groupId: groupId,
      groupName: _state.groupName,
      itemId: itemId,
      itemName: item == null ? null : (item.title == item.name ? item.name : '${item.title}: ${item.name}'),
      positionTicks: itemId == null ? 0 : position,
      runtimeTicks: item?.overview.runTime == null ? null : item!.overview.runTime!.inMicroseconds * 10,
      savedAt: now,
    );
    final last = _savedSession;
    if (!force &&
        last != null &&
        last.sameAs(record) &&
        now.difference(last.savedAt) < SyncPlaySessionRecord.refreshEvery) {
      return;
    }
    _savedSession = record;
    _queueSessionWrite((store) => store.write(record));
  }

  /// Drop the kept record: the person left, or turned the offer down.
  void forgetSession() {
    _savedSession = null;
    _queueSessionWrite((store) => store.clear());
  }

  /// Writes and clears of the record go one after another, in the order they
  /// were asked for: a file store's write still on its way when the person
  /// left used to land after the clear and bring the record back.
  void _queueSessionWrite(Future<void> Function(SyncPlaySessionStore store) change) {
    final store = _sessionStore;
    final before = _sessionWrite ?? Future<void>.value();
    _sessionWrite = before.then((_) => change(store)).catchError((Object error) {
      log('SyncPlay: could not keep the session record: $error');
    });
  }

  /// What to offer on starting the app: the group this copy was in when it
  /// closed, if that was less than [SyncPlaySessionRecord.maxAge] ago - back
  /// into it while the server still has it, or else the same item again in a
  /// new group. A record that can no longer be offered is dropped; one kept
  /// while the server cannot be reached is kept for the next look.
  Future<SyncPlaySessionOffer?> launchOffer() async {
    final record = await _sessionStore.read();
    if (record == null) return null;
    final userId = _ref.read(userProvider)?.id;
    if (record.userId != userId || !record.isFresh(clock.now())) {
      forgetSession();
      return null;
    }
    final groups = await fetchGroups();
    final offer = syncPlaySessionOfferFor(record, userId: userId, groups: groups);
    log('SyncPlay: launch: was in ${record.groupId} ${clock.now().toUtc().difference(record.savedAt).inSeconds}s '
        'ago; offering ${offer?.kind.name ?? (groups == null ? 'nothing (server not reached)' : 'nothing')}');
    if (offer == null && groups != null) forgetSession();
    return offer;
  }

  /// Dispose resources
  Future<void> dispose() async {
    _playingRecoveryTimer?.cancel();
    _waitingWatchdog?.cancel();
    _stopGroupTick();
    _commandHandler.dispose();
    await disconnect();
    await _stateController.close();
  }
}
