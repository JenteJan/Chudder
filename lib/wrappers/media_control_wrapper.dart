import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'package:clock/clock.dart';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:collection/collection.dart';
import 'package:logging/logging.dart';

import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_corrected_copy.dart';
import 'package:chudder/providers/told_places_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_stream_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/audio_prefetch_buffer.dart';
import 'package:chudder/models/playback/audio_url_resolver.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/perf_bench/perf_bench.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/audio_lyrics_provider.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/live_tv_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/sleep_timer_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/window_title_provider.dart';
import 'package:chudder/src/video_player_helper.g.dart' hide PlaybackState;
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/media_keys.dart';
import 'package:chudder/widgets/shared/safe_html.dart';
import 'package:chudder/wrappers/players/airplay_video_player.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/cast/cast_phone_hold.dart';
import 'package:chudder/wrappers/players/cast/handed_out_conversions.dart';
import 'package:chudder/wrappers/players/own_conversions.dart';
import 'package:chudder/wrappers/players/cast/cast_media_player.dart';
import 'package:chudder/wrappers/windows_thumbnail_controls.dart';
import 'package:chudder/wrappers/players/dlna_player.dart';
import 'package:chudder/wrappers/players/cast/cast_queue.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_receiver_player.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/mpv_deinterlace.dart';
import 'package:chudder/wrappers/players/mpv_scaling.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';
import 'package:chudder/wrappers/players/mpv_start_tracks.dart';
import 'package:chudder/wrappers/players/native_player.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/stream_break.dart';
import 'package:chudder/wrappers/players/remote_device.dart';
import 'package:chudder/wrappers/players/subtitle_server_copy.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/screens/video_player/components/subtitle_layer.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smtc_windows/smtc_windows.dart' if (dart.library.html) 'package:chudder/stubs/web/smtc_web.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

part 'audio_queue_handler.dart';

final _log = Logger('MediaControls');

/// Cast-related events from the wrapper — named under `Cast` so they land in
/// the persistent cast diagnostics log.
final castLog = Logger('Cast.wrapper');

/// The position a start report gives: the player's own ([live]) once it has
/// one, else where this playback was loaded at ([loadedAt]), else null for
/// the caller to fill in.
///
/// Right after a load the player can still read 0, or a moment past 0: the
/// start position lands by a seek on some paths (the Android surface coming
/// back, the backup seek after a load that ignored its start), and a start
/// reported from before that seek put a half-watched film back at the
/// beginning on every other screen. So for a new playback, a live position
/// well short of the load position is the seek still on its way.
@visibleForTesting
Duration? startReportPosition({required Duration live, Duration? loadedAt, required bool newPlayback}) {
  const seekSlack = Duration(seconds: 2);
  if (newPlayback && loadedAt != null && live < loadedAt - seekSlack) return loadedAt;
  if (live > Duration.zero) return live;
  return loadedAt;
}

/// Where to ask the server for the stream again from (a track or quality
/// switch), given the position the app has ([reported]).
///
/// A stream just loaded reads 0:00, or a moment past it, until the player
/// has got to where it was loaded at ([loadedAt], [sinceLoad] ago). A switch
/// asked for in that moment took that for where the film stood and started
/// it over: three quick presses of the subtitle key put a film at 0:00. So a
/// position well short of the load's, soon after it, is the load's. A seek
/// made since forgets the load (no [loadedAt]).
@visibleForTesting
///
/// [opening] while it has not played yet: over a slow connection that takes
/// longer than the moment a load is otherwise given.
Duration reloadPositionFrom({required Duration reported, Duration? loadedAt, Duration? sinceLoad, bool opening = false}) {
  const settling = Duration(seconds: 15);
  const seekSlack = Duration(seconds: 2);
  if (loadedAt == null || sinceLoad == null || (sinceLoad > settling && !opening)) return reported;
  return reported < loadedAt - seekSlack ? loadedAt : reported;
}

class MediaControlsWrapper extends BaseAudioHandler with WidgetsBindingObserver implements VideoPlayerControlsCallback {
  MediaControlsWrapper({required this.ref}) {
    ref.listen(clientSettingsProvider.select((value) => value.enableMediaKeys), (_, enabled) {
      if (smtc != null) unawaited(_windowsControlsSwitched(enabled));
      if (!enabled) unawaited(thumbnailControls.hide());
    });
  }

  /// Off for runs with nothing behind them: the Windows media session would
  /// take the media keys from whatever the person at the PC is playing. Off
  /// too when Windows' media controls could not be set up at start, when
  /// making a session would only fail again.
  static bool useSystemMediaSession = true;

  BasePlayer? _player;
  BasePlayer? _previousPlayer;

  /// While casting, watches the parked local player and snaps it back to paused
  /// if it emits a stray "playing": media-kit can fire a late play event that
  /// races the handoff pause, which leaves audio bleeding out of the phone's
  /// speaker behind the casting placeholder.
  StreamSubscription<PlayerState>? _previousPlayerGuard;

  /// One-shot guard so a remote player's repeated end-of-media events advance
  /// the episode only once. Re-armed by each [loadVideo].
  bool _castCompletionHandled = false;

  /// Position the receiver had reached when a cast target was torn down for a
  /// *switch* — lets the next device start from the same spot without resuming
  /// the phone in between.
  Duration? _castHandoffPosition;
  final StreamController<PlayerState> _stateController = StreamController.broadcast();
  StreamSubscription<PlayerState>? _playerStateSubscription;
  final StreamController<PlaybackFailure> _failureController = StreamController.broadcast();
  StreamSubscription<PlaybackFailure>? _playerFailureSubscription;

  /// The failures of whichever player is behind this wrapper (see
  /// [BasePlayer.failures]).
  Stream<PlaybackFailure> get failureStream => _failureController.stream;

  bool get hasPlayer => _player != null;

  /// Puts [player] behind this wrapper as it is, without [setup]'s start:
  /// for tests that follow what the wrapper asks of a player.
  @visibleForTesting
  set debugPlayer(BasePlayer player) => _player = player;

  PlayerOptions? get backend => switch (_player) {
        LibMPV _ => PlayerOptions.libMPV,
        _ => null,
      };

  /// The player when it is libmpv, for what it read from the open file: a
  /// local file has no server to describe its tracks (see LocalPlaybackModel).
  LibMPV? get libMpv => switch (_player) {
        LibMPV player => player,
        _ => null,
      };

  Stream<PlayerState> get stateStream => _stateController.stream;
  PlayerState? get lastState => _player?.lastState;

  /// The subtitles over the picture: the player's own, or - while they are
  /// moved in time on a player that cannot move them - the app's.
  Widget? subtitleWidget(bool showOverlay, {GlobalKey? controlsKey}) => SubtitleLayer(
        playerSubtitles: _player?.subtitles(showOverlay, controlsKey: controlsKey),
        showOverlay: showOverlay,
        controlsKey: controlsKey,
      );

  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) =>
      _player?.videoWidget(key, fit, filterQuality: filterQuality);

  /// See [BasePlayer.pictureInLayer].
  bool get pictureInLayer => _player?.pictureInLayer ?? false;

  /// See [BasePlayer.shownVideoSize].
  ValueListenable<Size?>? get shownVideoSize => _player?.shownVideoSize;

  final Ref ref;

  /// The notifier this wrapper is the state of. Set by it, because [ref] is
  /// that provider's own: Riverpod 3 will not let a provider read itself.
  VideoPlayerNotifier? _owner;

  void attachOwner(VideoPlayerNotifier owner) => _owner = owner;

  VideoPlayerNotifier get _playerNotifier => _owner ?? ref.read(videoPlayerProvider.notifier);

  List<StreamSubscription> subscriptions = [];
  ProviderSubscription? _subtitleSettingsSubscription;
  SMTCWindows? smtc;

  /// [smtc] while the system may control what plays: with that switched off
  /// Windows is told nothing, and its media keys stay with the other apps.
  /// Android's session is another matter: it keeps the app alive while it
  /// plays, and is left as it is.
  SMTCWindows? get _windowsControls => ref.read(clientSettingsProvider).enableMediaKeys ? smtc : null;

  /// Kept for the wrapper's lifetime alongside [smtc], and never cancelled:
  /// the button stream is an `asBroadcastStream()`, so losing its last listener
  /// closes it permanently and the Windows media keys go dead. See [dispose].
  // ignore: cancel_subscriptions
  StreamSubscription<PressedButton>? _smtcSubscription;

  /// Transport buttons under the taskbar thumbnail preview. Windows builds
  /// these from nothing but what we publish - SMTC doesn't feed them.
  @visibleForTesting
  late WindowsThumbnailControls thumbnailControls = WindowsThumbnailControls(
    // Same route as the media keys: past the next-up / skip prompts first.
    onPlayPause: () => _handleMediaButtonLater(playbackState.value.playing ? pause : play),
    // Not that way: a stop is no press to skip the intro with.
    onStop: () => Future(stop),
  );

  void _showThumbnailControls({required bool playing}) {
    if (ref.read(clientSettingsProvider).enableMediaKeys) unawaited(thumbnailControls.show(playing: playing));
  }

  /// Android audio focus. Held from the first play until playback stops, so
  /// other apps' audio pauses and stays paused for the whole session.
  AudioSession? _audioSession;
  bool _audioFocusHeld = false;

  /// What the system is asked for to make this app the one its media keys,
  /// headset buttons and media flyout talk to. Tests put a fake here.
  @visibleForTesting
  late SystemMediaKeys systemMediaKeys = _PlatformMediaKeys(this);

  /// Whether the current start has taken the media keys, see
  /// [_playbackBecameActive]. Cleared whenever playback stops being active.
  bool _mediaKeysTaken = false;

  /// Counts the stops ([_silence]), so a take of the keys still on its way
  /// when one comes in knows it was overtaken.
  int _stops = 0;

  bool initializedWrapper = false;
  bool _isStopped = false;

  /// Stopped for the next item, which has not started loading. What the old
  /// player still reports then - buffering, mostly - is not playback: taken
  /// for it, the session stood on playing at 0 and held the screen awake for
  /// as long as the next item never came.
  bool _betweenItems = false;
  bool _isNewPlayback = false;

  /// The position the current playback was last (re)loaded at — the freshest
  /// known truth for the session-start report (the model's startDuration() is
  /// a stale userData snapshot after e.g. a cast handback). Cleared on stop.
  Duration? _lastLoadPosition;

  /// When the current playback was loaded, until a seek moves it on; see
  /// [reloadPosition].
  DateTime? _loadedAt;

  /// Where the playback stands for asking the server for the stream again,
  /// or for telling it, from the [reported] position (see
  /// [reloadPositionFrom]). Once the player has got to where it was loaded,
  /// the load is forgotten: a later jump back is the film's.
  Duration reloadPosition(Duration reported) {
    final loadedAt = _loadedAt;
    final position = reloadPositionFrom(
      reported: reported,
      loadedAt: loadedAt == null ? null : _lastLoadPosition,
      sinceLoad: loadedAt == null ? null : clock.now().difference(loadedAt),
      opening: ref.read(mediaPlaybackProvider.select((s) => s.awaitingFirstFrame || s.errorPlaying)),
    );
    // Only once the player itself is there. What is [reported] may be from
    // the player before: the place a cast ended at, right as the film was
    // loaded back here at that place, dropped the load - and the 0:00 this
    // player read next was taken for the film's.
    final there = reloadPositionFrom(
          reported: _player?.lastState.position ?? Duration.zero,
          loadedAt: _lastLoadPosition,
          sinceLoad: Duration.zero,
        ) !=
        _lastLoadPosition;
    if (loadedAt != null && position == reported && (there || _lastLoadPosition == null)) _loadedAt = null;
    return position;
  }

  bool _isAudioQueueMode = false;
  bool _audioQueueTransitioning = false;

  /// The transition under way is mpv's own step to the next song.
  bool _followingMpvStep = false;
  bool _wakelockEnabled = false;

  /// Last time the player's state stream pushed a state to the media session,
  /// see [_subscribePlayer].
  DateTime? _lastMediaSessionPush;

  /// What the player's ticks last told Windows; null when it is to be told
  /// again, place and all.
  PlaybackStatus? _smtcStatus;
  static const _mediaSessionPushInterval = Duration(seconds: 5);
  static const _mediaSessionDriftTolerance = Duration(seconds: 2);

  AudioPrefetchBuffer? _prefetchBuffer;
  List<ItemBaseModel> _mpvPlaylistItems = [];
  int _mpvPlaylistCurrentIndex = 0;
  StreamSubscription<int>? _playlistIndexSub;
  bool _syncingPlaylist = false;
  bool _syncPlaylistPending = false;
  bool _audioQueueRefillInProgress = false;
  bool _audioQueueSourceDepleted = false;
  int _audioQueueNextStartIndex = 0;

  Future<void> init() async {
    if (!initializedWrapper) {
      initializedWrapper = true;
      if (!kIsWeb && Platform.isAndroid) {
        VideoPlayerControlsCallback.setUp(this);
      }
      await AudioService.init(
        // Presses from outside the app come in through [OutsideControls];
        // the app's own buttons call this wrapper directly.
        builder: () => OutsideControls(this),
        config: mediaNotificationConfig(),
      );
      await _configureAudioSession();
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) WidgetsBinding.instance.addObserver(this);
    }

    // The mpv context that is already here is handed back to setup, which
    // clears it rather than building another; see [LibMPV.init].
    final existing = _player;
    _settingUp = setup(canReusePlayer && existing != null ? existing : newLocalPlayer());
  }

  /// The [setup] of the last [init], which does not wait for it: what is to
  /// play is asked of the server meanwhile.
  Future<void>? _settingUp;

  /// A player for music on this device: always mpv, which has the playlist.
  @visibleForTesting
  LibMPV newMusicPlayer() => LibMPV();

  /// A player for this device, of the kind the settings ask for.
  @visibleForTesting
  BasePlayer newLocalPlayer() => switch (ref.read(videoPlayerSettingsProvider).wantedPlayer) {
        PlayerOptions.libMPV => LibMPV(mayUseLayer: true),
        PlayerOptions.nativePlayer => NativePlayer(),
      };

  /// Whether the picture was switched off because the app left the screen
  /// with a video still playing its sound; see [didChangeAppLifecycleState].
  bool _videoOutputOff = false;

  /// Leaving the app (home, another app, screen off) decides what a playing
  /// video does. By default it pauses, so the progress stays where the person
  /// stopped watching; with `playVideoInBackground` the sound carries on and
  /// the picture - which nobody can see - stops being decoded and drawn.
  ///
  /// Not touched: music (meant to carry on), casting (the phone is only a
  /// remote), the native Android player (its own activity pauses it) and a
  /// SyncPlay group on desktop (a minimized window stays with its group).
  ///
  /// Picture-in-picture is no exception: the little window keeps the app
  /// merely inactive, so getting this far with it up means the screen went
  /// off or the window was swiped away - and a film nobody can see paused
  /// there kept playing into a locked phone. Downloaded films, playing from
  /// the disk, were the ones that did: a stream stalls on its own soon after.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final before = _lifecycle;
    _lifecycle = state;
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        // Coming back passes through hidden as well, and what the television
        // or a widget had just started was paused as the app opened.
        if (before == AppLifecycleState.hidden || before == AppLifecycleState.paused) return;
        unawaited(_onLeftApp());
      case AppLifecycleState.resumed:
        unawaited(_onBackInApp());
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Where the app was before the change being told of.
  AppLifecycleState? _lifecycle;

  Future<void> _onLeftApp() async {
    final player = _player;
    final item = ref.read(playBackModel.select((value) => value?.item));
    if (player == null || item == null || item is AudioModel || _isStopped) return;
    final inGroup = ref.read(isSyncPlayActiveProvider);
    final String? stay = switch (player) {
      _ when isCasting => 'casting',
      NativePlayer() => 'the native player pauses itself',
      _ when !player.lastState.playing => 'not playing',
      _ when _videoOutputOff => 'already playing on without the picture',
      // A desktop window that is merely minimized stays with its group.
      _ when inGroup && (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) => 'in a group on desktop',
      _ => null,
    };
    Logger('Playback').info('Left the app with ${item.name} loaded: ${stay ?? 'pausing'}');
    if (stay != null) {
      _putSessionAway();
      return;
    }

    if (ref.read(videoPlayerSettingsProvider).playVideoInBackground) {
      _videoOutputOff = true;
      await player.setVideoOutputEnabled(false);
    } else if (inGroup) {
      // This player only: the group plays on, and this one catches it up in
      // [_onBackInApp]. The player used to be paused here behind the app's
      // back and never started again.
      _awayInBackground = true;
      await player.pause();
    } else {
      await pause();
      _putSessionAway();
    }
  }

  /// Whether the media controls are gone because a film was left paused.
  bool _sessionAway = false;

  /// Takes the notification and the lock screen's controls away for a film
  /// left paused on a phone: it stays where it was in the app, and a card
  /// that starts only its sound, unseen, is of no use there. It comes back
  /// with the app. Music keeps its card, as do a cast, a group, and a video
  /// meant to play on in the background; a television has no card, and its
  /// Assistant needs the session to go on with the film (see
  /// [holdsOutsidePlay]).
  void _putSessionAway() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || _sessionAway) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != AppLifecycleState.paused && lifecycle != AppLifecycleState.hidden) return;
    final item = ref.read(playBackModel)?.item;
    if (item == null || item is AudioModel || _isStopped || _player?.lastState.playing != false) return;
    if (isCasting || _castConnecting || _player is NativePlayer || ref.read(isSyncPlayActiveProvider)) return;
    if (ref.read(argumentsStateProvider).leanBackMode) return;
    if (ref.read(videoPlayerSettingsProvider).playVideoInBackground) return;
    _sessionAway = true;
    _log.info('Film left paused: its media controls go until the app is back');
    playbackState.add(
      playbackState.value.copyWith(playing: false, processingState: AudioProcessingState.idle, controls: []),
    );
  }

  /// Whether this player stepped out of its group's playback because the
  /// app left the screen. The group's resumes pass it by until it is back.
  bool get awayInBackground => _awayInBackground;
  bool _awayInBackground = false;

  Future<void> _onBackInApp() async {
    if (_sessionAway) {
      _sessionAway = false;
      if (!_isStopped) unawaited(_refreshMediaControls(playing: _player?.lastState.playing ?? false));
    }
    final playHeldAt = _playHeldAt;
    _playHeldAt = null;
    if (playHeldAt != null && clock.now().difference(playHeldAt) < heldPlayLasts && !_isStopped) {
      unawaited(_playerNotifier.mediaCommand(MediaCommand.play, MediaCommandSource.mediaSession));
    }
    if (_awayInBackground) {
      _awayInBackground = false;
      if (ref.read(isSyncPlayActiveProvider)) ref.read(syncPlayProvider.notifier).followGroupIfPlaying();
    }
    if (!_videoOutputOff) return;
    _videoOutputOff = false;
    await _player?.setVideoOutputEnabled(true);
  }

  /// Sets up Android audio focus. Asking for a permanent gain is what makes
  /// other apps pause: a transient one only ducks them, and they resume by
  /// themselves the moment it is released.
  Future<void> _configureAudioSession() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration(
        androidAudioAttributes: AndroidAudioAttributes(
          contentType: AndroidAudioContentType.movie,
          usage: AndroidAudioUsage.media,
        ),
        androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
      ));
      if (_audioSession == null) {
        // For the app's lifetime, as the session is.
        session.interruptionEventStream.listen(audioInterrupted);
        session.becomingNoisyEventStream.listen((_) => audioBecameNoisy());
      }
      _audioSession = session;
    } catch (error, stackTrace) {
      log('Unable to configure the audio session. Error: $error\n$stackTrace');
    }
  }

  /// Whether the pause we are in is one for another app's sound that Android
  /// says will be over: it plays on after that, unless someone has touched
  /// it since.
  bool _pausedForSound = false;

  /// Whether what plays is this device's own sound to pause. Android's own
  /// player does this for itself, and a cast device's sound is not here.
  bool get _soundIsHere =>
      !isCasting && !_isStopped && _player?.takesAudioFocus == false && _player?.lastState.playing == true;

  /// A call, another app that starts to play: what plays here pauses, as
  /// Android's own player does. A short sound over it - a notification, a
  /// spoken direction - only turns it down, which Android does by itself.
  ///
  /// Not held back by [startingGrace], nor by a group's: those are for the
  /// key a headset sends as it is handed over, and this is not repeated.
  @visibleForTesting
  Future<void> audioInterrupted(AudioInterruptionEvent event) async {
    if (event.type == AudioInterruptionType.duck) return;
    if (event.begin) {
      // Gone for good after all: it does not come back by itself.
      if (event.type == AudioInterruptionType.unknown) _pausedForSound = false;
      if (!_soundIsHere) return;
      _log.info('another app has the sound: pausing');
      final paused = _pauseForSound();
      // A group is not started again by one member's call that ended.
      _pausedForSound = event.type == AudioInterruptionType.pause && !ref.read(isSyncPlayActiveProvider);
      await paused;
      return;
    }
    if (!_pausedForSound) return;
    _pausedForSound = false;
    if (holdsOutsidePlay('the sound coming back') || _isStopped || isCasting) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final appLeft = lifecycle == AppLifecycleState.paused || lifecycle == AppLifecycleState.hidden;
    // As leaving the app pauses a film, it does not start unseen.
    if (appLeft &&
        ref.read(playBackModel)?.item is! AudioModel &&
        !ref.read(videoPlayerSettingsProvider).playVideoInBackground) {
      return;
    }
    _log.info('the sound is ours again: playing on');
    await play();
  }

  /// Headphones pulled out, or a Bluetooth set gone: not aloud from the
  /// speaker.
  @visibleForTesting
  Future<void> audioBecameNoisy() async {
    if (!_soundIsHere) return;
    _log.info('the headphones are gone: pausing');
    await _pauseForSound();
  }

  Future<void> _pauseForSound() => ref.read(isSyncPlayActiveProvider) ? _playerNotifier.userPause() : pause();

  /// Takes audio focus so whatever else is playing on the device stops.
  ///
  /// Focus is kept across our own pauses on purpose - releasing it lets the
  /// other app pick straight back up, and the point is that it stays paused
  /// until the user starts it again themselves.
  ///
  /// Asked for again on every start, held or not: another app that played in
  /// the meantime took focus - and the headset buttons with it - without
  /// telling us, so the first play's grant says nothing about now.
  Future<void> _takeAudioFocus() async {
    final session = _audioSession;
    if (session == null) return;
    try {
      _audioFocusHeld = await session.setActive(true);
    } catch (error, stackTrace) {
      log('Unable to take audio focus. Error: $error\n$stackTrace');
    }
  }

  Future<void> _releaseAudioFocus() async {
    final session = _audioSession;
    if (session == null || !_audioFocusHeld) return;
    _audioFocusHeld = false;
    try {
      await session.setActive(false);
    } catch (error, stackTrace) {
      log('Unable to release audio focus. Error: $error\n$stackTrace');
    }
  }

  /// Lets go of the mpv kept ready for the next film, which then gets a new
  /// one (see [bringPlayerBack]): there is one layer for a picture, and one
  /// device to listen for.
  Future<void> releaseIdlePlayer() async {
    final player = _player;
    if (player is LibMPV && !isCasting && ref.read(playBackModel) == null) await player.dispose();
  }

  /// A new player where [releaseIdlePlayer] let go of the last: most plays
  /// count on the one made as the app started.
  @visibleForTesting
  Future<void> bringPlayerBack() async {
    // A file on this device is here before the player is: a second one made
    // beside it, or the first cleared as the file opens in it.
    try {
      await _settingUp;
    } catch (_) {
      // Told where it failed; one is made here then.
    }
    final player = _player;
    if (player is LibMPV && !player.hasLivePlayer) await setup(newLocalPlayer());
  }

  /// A new local player in place of the one here, with nothing in it, and what
  /// plays left as it is for the caller to open again: for a player that
  /// could not draw the picture where it tried.
  Future<void> replaceLocalPlayer() => setup(newLocalPlayer());

  /// Whether the player that is here can be kept for the next item: the
  /// local mpv backend, alive, and still the backend the settings ask for.
  bool get canReusePlayer {
    final player = _player;
    return player is LibMPV &&
        player.hasLivePlayer &&
        ref.read(videoPlayerSettingsProvider).wantedPlayer == PlayerOptions.libMPV;
  }

  Future<void> dispose({bool releasePlayer = true}) async {
    // Deliberately leaves `smtc` and its button subscription alone. This runs
    // on every playback item load, not just at teardown, and the button stream
    // is an `asBroadcastStream()` - cancelling its last listener closes it for
    // good, so re-listening after a load would silently never fire again.
    // The media keys were given back by the stop that always comes first
    // (see [_silence]).
    _remoteProgressKeepAlive?.cancel();
    _remoteProgressKeepAlive = null;
    try {
      _subtitleSettingsSubscription?.close();
      await _playerStateSubscription?.cancel();
      await _playerFailureSubscription?.cancel();
      _playerFailureSubscription = null;
      await _previousPlayerGuard?.cancel();
    } finally {
      if (releasePlayer) _player?.dispose();
    }
  }

  Future<void> setup(BasePlayer newPlayer) async {
    final oldPlayer = _player;
    if (oldPlayer != null && oldPlayer != newPlayer && _previousPlayer != oldPlayer) {
      // Bounded: a remote player's dispose ends a network session that may
      // never answer (receiver unplugged, SDK wedged). The swap must always
      // complete or the app is stuck "casting" with a dead session.
      try {
        await oldPlayer.dispose().timeout(const Duration(seconds: 8));
      } catch (error) {
        log('setup: old player did not dispose cleanly, continuing swap: $error');
      }
    }

    final settings = ref.read(videoPlayerSettingsProvider.notifier);
    // The volume shown is the television's from here on, and this device's
    // again once it plays by itself.
    if (newPlayer is RemotePlayer) {
      settings.keepOwnVolume();
      _remoteVolumeLevel = _unknownRemoteVolume;
      _remoteVolumeKnown = false;
    } else if (oldPlayer is RemotePlayer) {
      unawaited(settings.noteOwnVolume());
    }

    _player = newPlayer;
    if (newPlayer is LibMPV) newPlayer.subtitleCopyAddress = subtitleCopyAddress;
    // Whatever this player plays is a start of its own for the system.
    _mediaKeysTaken = false;
    _watchedVolumeControl?.removeListener(_onVolumeControl);
    _watchedVolumeControl = newPlayer is SaysVolumeControl ? (newPlayer as SaysVolumeControl).volumeControl : null;
    _watchedVolumeControl?.addListener(_onVolumeControl);
    await newPlayer.init(ref.read(videoPlayerSettingsProvider));
    _initPlayer();
    _subscribePlayerState();
    _syncRemoteProgressKeepAlive();
    if (newPlayer is RemotePlayer) {
      if ((newPlayer as RemotePlayer).remoteVolumeLevel case final reported?) _noteRemoteVolume(reported);
    }
    _onVolumeControl();
    if (oldPlayer != null && oldPlayer != newPlayer) _playerNotifier.playerSwapped();
  }

  /// Receiver device volume 0–100 while casting; backs the remote
  /// MediaSession volume provider. Synced from receiver reports when the
  /// device tells us its volume (Jellyfin Cast receiver does).
  int _remoteVolumeLevel = _unknownRemoteVolume;

  /// What the keys step from on a device that has not said its volume: not
  /// that of the device before it.
  static const _unknownRemoteVolume = 50;
  bool _remoteVolumeKnown = false;

  /// The player's word on whether its volume can be set; the media session is
  /// told again when it changes.
  ValueListenable<RemoteVolumeControl>? _watchedVolumeControl;

  final _volumeControl = ValueNotifier(RemoteVolumeControl.unknown);

  /// What can be done to the volume of what plays: of the device cast to, or
  /// here, where surround sound that goes out as it is has none. The one
  /// answer to that: the volume controls hide by it or become a minus and a
  /// plus (volumeControlProvider), and the volume keys and commands go by it.
  RemoteVolumeControl get volumeControl => _volumeControl.value;

  ValueListenable<RemoteVolumeControl> get volumeControlListenable => _volumeControl;

  /// Whether a level can be set at all.
  bool get volumeCanBeSet =>
      volumeControl != RemoteVolumeControl.fixed && volumeControl != RemoteVolumeControl.steps;

  /// One step up or down, for a device that takes only that.
  Future<void> stepVolume({required bool up}) async {
    if (_player case final StepsVolume player) await player.stepVolume(up: up);
  }

  void _onVolumeControl() {
    _volumeControl.value = _watchedVolumeControl?.value ?? RemoteVolumeControl.unknown;
    _syncAndroidPlaybackInfo();
  }

  /// While casting, mark the Android MediaSession as REMOTE playback with a
  /// volume provider — that's what routes the physical volume keys (even with
  /// the screen off/locked) to the cast device instead of the phone's media
  /// stream, exactly like the official client. Back to local when not casting.
  void _syncAndroidPlaybackInfo() {
    if (kIsWeb || !Platform.isAndroid) return;
    if (isCasting && volumeControl == RemoteVolumeControl.steps) {
      // The keys send a step each, and the system shows no level: none is
      // known.
      androidPlaybackInfo.add(RemoteAndroidPlaybackInfo(
        volumeControlType: AndroidVolumeControlType.relative,
        maxVolume: 100,
        volume: _remoteVolumeLevel,
      ));
    } else if (isCasting && volumeControl == RemoteVolumeControl.fixed) {
      // Still remote, so the keys don't turn the phone's own volume instead,
      // but fixed: the system shows the volume can't be changed rather than a
      // slider that moves and does nothing.
      androidPlaybackInfo.add(RemoteAndroidPlaybackInfo(
        volumeControlType: AndroidVolumeControlType.fixed,
        maxVolume: 100,
        volume: _remoteVolumeLevel,
      ));
    } else if (isCasting) {
      final reported = (_player as RemotePlayer).remoteVolumeLevel;
      if (reported != null && !_remoteVolumeSettling) _noteRemoteVolume(reported);
      androidPlaybackInfo.add(RemoteAndroidPlaybackInfo(
        volumeControlType: AndroidVolumeControlType.absolute,
        maxVolume: 100,
        volume: _remoteVolumeLevel,
      ));
    } else {
      androidPlaybackInfo.add(LocalAndroidPlaybackInfo());
    }
  }

  /// The cast device's volume is [level]: kept for the volume keys to step
  /// from, and shown by the app's own volume controls, which while casting
  /// are the device's.
  void _noteRemoteVolume(int level) {
    _remoteVolumeLevel = level.clamp(0, 100);
    _remoteVolumeKnown = true;
    ref.read(videoPlayerSettingsProvider.notifier).noteVolume(_remoteVolumeLevel.toDouble());
  }

  /// When the volume was last set from here. The device takes a moment to
  /// report the new level, and until it does it still reports the old one:
  /// taken at its word, every press of a volume key stepped from where the
  /// last one had started, and the volume never moved.
  DateTime? _remoteVolumeSetAt;

  bool get _remoteVolumeSettling {
    final setAt = _remoteVolumeSetAt;
    return setAt != null && clock.now().difference(setAt) < const Duration(seconds: 3);
  }

  @override
  Future<void> androidSetRemoteVolume(int volumeIndex) async {
    if (!isCasting || !volumeCanBeSet) return;
    _remoteVolumeSetAt = clock.now();
    _noteRemoteVolume(volumeIndex);
    await _player?.setVolume(_remoteVolumeLevel.toDouble());
    _syncAndroidPlaybackInfo();
  }

  @override
  Future<void> androidAdjustRemoteVolume(AndroidVolumeDirection direction) async {
    if (!isCasting) return;
    final step = direction == AndroidVolumeDirection.raise
        ? 5
        : direction == AndroidVolumeDirection.lower
            ? -5
            : 0;
    if (volumeControl == RemoteVolumeControl.steps) {
      if (step != 0) await stepVolume(up: step > 0);
      return;
    }
    await androidSetRemoteVolume(_remoteVolumeLevel + step);
  }

  /// While a remote player that does NOT own its server session is active
  /// (DLNA, AirPlay, universal Chromecast — the phone reports for them), post
  /// progress on a slow heartbeat regardless of movement. The normal reporting
  /// is edge-driven (>10s position jumps, play/pause transitions), so a paused
  /// renderer reports once and then goes silent until the server reaps the
  /// session and the resume point rots. Not run for the Jellyfin receiver —
  /// that receiver owns its own session.
  Timer? _remoteProgressKeepAlive;

  void _syncRemoteProgressKeepAlive() {
    _remoteProgressKeepAlive?.cancel();
    _remoteProgressKeepAlive = null;
    final player = _player;
    if (player is! RemotePlayer || (player as RemotePlayer).reportsOwnProgress) return;
    _remoteProgressKeepAlive = Timer.periodic(const Duration(seconds: 60), (_) async {
      if (_player is! RemotePlayer) return;
      final model = ref.read(playBackModel);
      final state = _player?.lastState;
      if (model == null || state == null) return;
      try {
        await model.updatePlaybackPosition(state.position, state.playing, ref);
      } catch (error) {
        log('Remote progress keep-alive failed: $error');
      }
    });
  }

  /// Keeps an Android phone awake through a cast, its pauses included.
  late final _castHold = CastPhoneHold(
    // Between a play and a pause Android lets go of the notification.
    endPause: () {
      final now = playbackState.value;
      if (now.playing) return;
      playbackState.add(now.copyWith(playing: true));
      playbackState.add(now);
    },
  );

  void _initPlayer() {
    if (!isCasting) _castHold.update(casting: false, playing: false);
    _subtitleSettingsSubscription?.close();
    for (var element in subscriptions) {
      element.cancel();
    }
    subscriptions.clear();
    _subscribePlayer();
    _subtitleSettingsSubscription = ref.listen(subtitleSettingsProvider, (_, next) {
      _player?.applySubtitleSettings(next);
    });
  }

  void _subscribePlayerState() {
    _playerStateSubscription?.cancel();
    _playerFailureSubscription?.cancel();
    final player = _player;
    if (player == null) return;

    _playerFailureSubscription = player.failures.listen((failure) {
      if (!_failureController.isClosed) _failureController.add(failure);
    });

    _playerStateSubscription = player.stateStream.listen((state) {
      if (!_stateController.isClosed) {
        _stateController.add(state);
      }
      if (state.playing && !_wasPlaying) _playingSince = clock.now();
      _wasPlaying = state.playing;
      // Track receiver-side volume changes (TV remote, other senders) so the
      // phone's volume UI/keys stay in step with the device.
      if (player is RemotePlayer) {
        final reported = (player as RemotePlayer).remoteVolumeLevel;
        if (reported != null &&
            (reported != _remoteVolumeLevel || !_remoteVolumeKnown) &&
            !_remoteVolumeSettling) {
          _noteRemoteVolume(reported);
          _syncAndroidPlaybackInfo();
        }
      }
    });
  }

  /// The next [loadVideo] goes on with a film where it was left, for one
  /// person: a few seconds before that place will do, and is there sooner
  /// (see [LibMPV.resumeNearby]). Used up by it.
  bool resumeNearby = false;

  /// [goesOn] to the next item: see [BasePlayer.goesOn].
  Future<void> loadVideo(PlaybackModel model, Duration startPosition, bool play, {bool goesOn = false}) async {
    final nearby = resumeNearby;
    resumeNearby = false;
    _betweenItems = false;
    _lastLoadPosition = startPosition;
    _loadedAt = clock.now();
    _pausedForSound = false;
    // A film sent to the device after music there: its end is a film's.
    if (isCasting && !model.isAudioPlayback) _leaveAudioQueue();
    try {
      await bringPlayerBack();
      if (_player is NativePlayer) {
        final context = ref.read(localizationContextProvider);
        await (_player as NativePlayer).sendPlaybackDataToNative(
          context,
          model,
          startPosition,
          subtitleUrls: await correctedSubtitleFiles(ref, model),
        );
      }
      final activePlayer = _player;
      _pointCastAt(model);
      _isNewPlayback = play;
      // Not where the film before ended, should it say something before it
      // knows better (see [reloadPosition]).
      if (!isCasting) activePlayer?.lastState.update(position: startPosition);
      final video = model.mediaStreams?.videoStreams.firstOrNull;
      if (activePlayer is LibMPV && video != null) activePlayer.videoSizeHint = (video.width, video.height);
      if (activePlayer is LibMPV) {
        activePlayer.videoHdrHint = model is TranscodePlaybackModel ? null : video?.isHdr;
        activePlayer.frameRateHint = video?.frameRate;
      }
      if (activePlayer is LibMPV) {
        // A conversion's stream is made for its place already.
        activePlayer.resumeNearby = nearby && video != null && model is! TranscodePlaybackModel;
        activePlayer.refreshSettings(ref.read(videoPlayerSettingsProvider));
        activePlayer.startTracks = MpvStartTracks.resolve(
          originalFile: model is DirectPlaybackModel,
          audioStreams: model.audioStreams,
          wantedAudio: model.defaultAudioStream,
          subStreams: model.subStreams,
          wantedSub: model.defaultSubStream,
        );
        activePlayer.soundTrack = SoundTrack.of(model.defaultAudioStream);
        // Each item by its own genres, the last one's override gone.
        ref.read(upscalingSubjectProvider.notifier).state = UpscalingSubject(
          genresSayAnimation: genresSayAnimation(model.item.overview.genres),
          poorFile: video != null &&
              isPoorVideo(
                codec: video.codec,
                width: video.width,
                height: video.height,
                frameRate: video.frameRate,
                bitRate: video.bitRate,
              ),
        );
        // Off by hand stays off for the same film, opened again at another
        // quality or place.
        interlacedFilm.value = InterlacedFilm(
          interlaced: video?.isInterlaced ?? false,
          deinterlace: _upscalingFor?.id != model.item.id || interlacedFilm.value.deinterlace,
        );
        _upscalingFor = model.item;
        _upscalingGenresAsked = false;
        await applyUpscaling();
        await activePlayer.setLoudnessGain(null);
        await activePlayer.applyReplayGain(model.item);
        activePlayer.conversion = model is TranscodePlaybackModel;
        _loudnessFor = model.item.id;
        if (ref.read(videoPlayerSettingsProvider).matchFilmLoudness) {
          unawaited(_applyLoudness(activePlayer, model.item.id));
        }
      }
      // Asked for again should its connection break (see PlaybackFailure.brokeOff).
      activePlayer?.fromServer =
          !model.isAudioPlayback && (model is DirectPlaybackModel || model is TranscodePlaybackModel);
      activePlayer?.goesOn = goesOn;
      final url = model.media?.url ?? "";
      final replaced = isCasting ? const <Conversion>{} : _conversions.made(url);
      try {
        await _player?.loadVideo(url, play, startPosition: startPosition);
        _conversions.giveUp(replaced);
      } finally {
        // Re-arm end-of-stream handling only once the player has loaded and
        // cleared its own completed flag. Re-arming earlier lets a stale
        // completed event from the previous item re-trigger the auto-advance
        // while this load's network calls are still in flight.
        _castCompletionHandled = false;
      }
      _player?.applySubtitleSettings(ref.read(subtitleSettingsProvider));
      if (!_subtitleTiming.isIdentity) await _player?.setSubtitleTiming(_subtitleTiming);

      final context = ref.read(localizationContextProvider);
      if (context != null) {
        ref.read(windowTitleProvider.notifier).setPlayTitle(model.item.windowTitle(context.localized));
      }
    } finally {
      _isStopped = false;
    }
  }

  /// What the server converted for the player on this device.
  late final _conversions = OwnConversions(
    SpentConversions(
      (conversion) => ref
          .read(jellyApiProvider)
          .stopConversion(deviceId: conversion.deviceId, session: conversion.session),
    ),
  );

  /// The item the last film load was for, for [_askUpscalingGenres].
  ItemBaseModel? _upscalingFor;

  /// Whether its genres were asked of the server already.
  bool _upscalingGenresAsked = false;

  /// Upscaling quality as set, for the film playing as its genres or the
  /// person have it (see [upscalingSubjectProvider]).
  Future<void> applyUpscaling() async {
    final tier = ref.read(videoPlayerSettingsProvider).upscaling;
    if (tier == VideoUpscaling.best) unawaited(_askUpscalingGenres());
    final subject = ref.read(upscalingSubjectProvider);
    await _player?.setUpscaling(tier, animation: subject.animation, poorFile: subject.poorFileCounts);
  }

  /// An item opened from a list may come without its genres, and an
  /// episode seldom has any of its own: asked of the server - the item, then
  /// its series - only when the Best tier needs them, once per item.
  Future<void> _askUpscalingGenres() async {
    final item = _upscalingFor;
    if (item == null || _upscalingGenresAsked || item.overview.genres.isNotEmpty) return;
    _upscalingGenresAsked = true;
    final player = _player;
    try {
      final api = ref.read(jellyApiProvider);
      var genres = (await api.usersUserIdItemsItemIdGetBaseItem(itemId: item.id)).body?.genres ?? const <String>[];
      final seriesId = item is EpisodeModel ? item.parentId : null;
      if (genres.isEmpty && seriesId != null) {
        genres = (await api.usersUserIdItemsItemIdGetBaseItem(itemId: seriesId)).body?.genres ?? const <String>[];
      }
      if (!identical(_upscalingFor, item) || !identical(_player, player)) return;
      final subject = ref.read(upscalingSubjectProvider.notifier);
      subject.state = subject.state.copyWith(genresSayAnimation: genresSayAnimation(genres));
      await _player?.setUpscaling(
        ref.read(videoPlayerSettingsProvider).upscaling,
        animation: subject.state.animation,
        poorFile: subject.state.poorFileCounts,
      );
    } catch (error) {
      log('genres of ${item.id} not known: $error');
    }
  }

  /// The item the last film load was for, for [_applyLoudness].
  String? _loudnessFor;

  /// The server's measured loudness (NormalizationGain) for item [id], on
  /// [player] once it comes, if that item still plays. Asked apart from the
  /// item the player opens with, so the film does not wait for it; a gain
  /// changes the volume as it plays, without a gap.
  Future<void> _applyLoudness(LibMPV player, String id) async {
    try {
      final item = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGetBaseItem(itemId: id);
      final gain = item.body?.normalizationGain;
      if (gain == null || !identical(_player, player) || _loudnessFor != id) return;
      await player.setLoudnessGain(gain);
    } catch (error) {
      log('loudness of $id not known: $error');
    }
  }

  /// Points the device cast to at [model]. Its player's item is frozen at
  /// connect time, and an item or a song loaded since goes out by this one's
  /// number and tracks.
  void _pointCastAt(PlaybackModel model) {
    final activePlayer = _player;
    // Without this, an item started after connecting (or an episode change)
    // loads with the previous item's subtitle selection —
    // or none at all when the cast began idle.
    if (activePlayer is DlnaPlayer) {
      activePlayer.updateTrackSelection(
        audioStreamIndex: _audioOverrideFor(model),
        subtitleStreamIndex: serverSubtitleIndex(model.mediaStreams?.defaultSubStreamIndex),
        maxBitrate: castBitrateOf(model.bitRateOptions),
      );
    }
    // Same for the default Chromecast receiver and AirPlay: both bake the
    // track selection into the stream they build, so a previous episode's
    // indexes (which may not exist, or mean a different track, on the new
    // media source) must not carry over.
    if (activePlayer is CastMediaPlayer) {
      activePlayer.updateTrackSelection(
        audioStreamIndex: _audioOverrideFor(model),
        subtitleStreamIndex: serverSubtitleIndex(model.mediaStreams?.defaultSubStreamIndex),
        maxBitrate: castBitrateOf(model.bitRateOptions),
      );
    } else if (activePlayer is AirPlayVideoPlayer) {
      activePlayer.syncTrackSelection(
        audioStreamIndex: _serverAudioIndex(model),
        subtitleStreamIndex: serverSubtitleIndex(model.mediaStreams?.defaultSubStreamIndex),
        maxBitrate: castBitrateOf(model.bitRateOptions),
      );
    }
    if (activePlayer is ServerItemPlayer) pointReceiverAt(activePlayer as ServerItemPlayer, model);
  }

  /// Tells the player that plays the server's item itself (the Jellyfin
  /// receiver, another Jellyfin app) which item [model] is, with the queue
  /// that follows it, so its next PlayNow (or restart) starts the right thing
  /// and the device has the following items to carry on with on its own.
  void pointReceiverAt(ServerItemPlayer player, PlaybackModel model) {
    // Something plays there for this app again, as after a load: a stop
    // latched before a receiver's item was adopted or followed made the next
    // stop or leave return early, and the player stayed up black with
    // nothing in it.
    _isStopped = false;
    player.updateItem(
      itemStub: jellyfinItemStub(
        model.item,
        serverId: ref.read(userProvider)?.credentials.serverId,
        audio: model.isAudioPlayback,
      ),
      mediaSourceId: model.mediaSourceId,
      audioStreamIndex: _serverAudioIndex(model),
      subtitleStreamIndex: serverSubtitleIndex(model.mediaStreams?.defaultSubStreamIndex),
      maxBitrate: switch (castBitrateOf(model.bitRateOptions)) {
        final cap? when cap < castOriginalBitrate => cap,
        _ => null,
      },
      image: (model.item.images?.backDrop?.firstOrNull ?? model.item.images?.primary)?.imageProvider,
      upcoming: castUpcomingFor(ref, model),
    );
  }

  /// The cast receiver moved on to another item by itself (the next in its
  /// queue, or a skip with the TV's remote): show that item as the one
  /// playing. Nothing is loaded or started here — the receiver already plays
  /// it and reports it to the server.
  Future<void> followCastItem(PlaybackModel model) async {
    final player = _player;
    if (player is! ServerItemPlayer) return;
    ref.read(playBackModel)?.dispose();
    _castCompletionHandled = false;
    _lastLoadPosition = null;
    ref.read(playBackModel.notifier).update((_) => model);
    unawaited(ref.read(playbackModelHelper).completeWithFullItem(model));
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(
          position: Duration.zero,
          buffering: false,
          errorPlaying: false,
          skippedSegments: {},
        ));
    final following = player as ServerItemPlayer;
    pointReceiverAt(following, model);
    // The receiver chose this item's tracks on its own; make it play the
    // ones the app shows.
    following.checkReceiverTracks();
    final context = ref.read(localizationContextProvider);
    if (context != null) {
      ref.read(windowTitleProvider.notifier).setPlayTitle(model.item.windowTitle(context.localized));
    }
    unawaited(_refreshMediaControls(model: model, playing: true));
  }

  /// The audio override to bake into a rebuilt cast stream for [model]: set
  /// only when the selection differs from the track the source plays by
  /// default. Leaving it null keeps the original file direct-playable on DLNA
  /// instead of forcing a needless transcode.
  int? _audioOverrideFor(PlaybackModel model) {
    final nativeDefault = model.mediaStreams?.fileAudioStream?.index;
    final selected = _serverAudioIndex(model);
    return (selected != null && selected != nativeDefault) ? selected : null;
  }

  /// The audio track to ask a device for: none for a film whose sound was
  /// turned off here, or it was asked for a track -1 and got a conversion.
  int? _serverAudioIndex(PlaybackModel model) => switch (model.mediaStreams?.defaultAudioStreamIndex) {
    final index? when index >= 0 => index,
    _ => null,
  };

  Future<void> updateTVGuide(TVGuideModel guide) async {
    if (_player is NativePlayer) {
      (_player as NativePlayer).sendTVGuideModel(guide);
    }
  }

  /// Check if the native Android player is currently active
  bool get isNativePlayerActive => _player is NativePlayer;

  /// Whether picking the audio and subtitle track can be left to finish after
  /// a load: the local mpv player, which is already playing by then and only
  /// waits for the file's track list to pick from. Remote players may reload
  /// their stream for a track, so their picks stay in order.
  bool get canSelectTracksAfterLoad => _player is LibMPV;

  /// Update SyncPlay command state for the native player overlay
  Future<void> updateSyncPlayCommandState(
    bool processing,
    SyncPlayCommandType commandType,
  ) async {
    if (_player is NativePlayer) {
      await (_player as NativePlayer).player.setSyncPlayCommandState(processing, commandType);
    }
  }

  Future<void> _restorePreviousPlayer() async {
    if (_previousPlayer == null) return;
    await _previousPlayerGuard?.cancel();
    _previousPlayerGuard = null;
    await setup(_previousPlayer!);
    _previousPlayer = null;
  }

  void _guardLocalPlayerPaused() {
    _previousPlayerGuard?.cancel();
    final previous = _previousPlayer;
    if (previous == null) return;
    _previousPlayerGuard = previous.stateStream.listen((event) {
      if (event.playing && isCasting) {
        log('Local player resumed while casting — re-pausing');
        previous.pause();
      }
    });
  }

  bool get isCasting => _player is RemotePlayer;

  /// A cast device is being connected to. Making the connection takes a few
  /// seconds to ten, and the phone played on aloud all that time behind the
  /// "connecting" screen - also when it had only just taken the video back
  /// from a cast that was stopped a moment before.
  bool _castConnecting = false;

  /// Holds this device still while a cast device is connected to; see
  /// [_castConnecting].
  Future<void> holdForCastConnect(bool connecting) async {
    _castConnecting = connecting;
    if (connecting && !isCasting && _player?.lastState.playing == true) {
      castLog.info('Connecting to a cast device: pausing this device meanwhile');
      await _player?.pause();
    }
  }

  /// Whether the link to a Jellyfin receiver is down at the moment.
  bool get castLinkSuspended {
    final player = _player;
    return player is JellyfinReceiverPlayer && player.linkSuspended;
  }

  String? get castDeviceName => _player is RemotePlayer ? (_player as RemotePlayer).deviceName : null;

  /// Whether the cast device is being sent a transcode, where that is known
  /// here (see [RemotePlayer.transcoding]); null when not casting.
  bool? get castTranscoding => _player is RemotePlayer ? (_player as RemotePlayer).transcoding : null;

  /// Whether the active player can actually change playback rate — SyncPlay
  /// uses this to pick SpeedToSync vs SkipToSync drift correction, and no
  /// speed is offered without it.
  bool get playbackRateSupported => _player?.supportsPlaybackRate ?? true;

  /// Whether a quality can be picked for what plays (see
  /// [BasePlayer.takesQuality]).
  bool get takesQuality => _player?.takesQuality ?? true;

  /// Whether the sound can be picked away (see [BasePlayer.canTurnAudioOff]).
  bool get canTurnAudioOff => _player?.canTurnAudioOff ?? !kIsWeb;

  /// Raised for the whole cast-handoff window: the local player's final
  /// pause/position events can fire after the phone's session is closed but
  /// before the remote player is swapped in, which would re-register the
  /// phone's session on the server.
  bool _remoteSessionHandoff = false;

  /// True while the remote device maintains its own server session (the
  /// Jellyfin Cast receiver). The phone must then suppress its own playback
  /// reporting (started/progress/stopped) or the server sees two conflicting
  /// sessions for the same item.
  bool get remoteReportsProgress =>
      _remoteSessionHandoff || (_player is RemotePlayer && (_player as RemotePlayer).reportsOwnProgress);

  /// Where a cast started now begins.
  Duration get castStartPosition => _castHandoffPosition ?? _player?.lastState.position ?? Duration.zero;

  /// Hands off the currently playing item to a connected remote [remotePlayer]
  /// (Chromecast or DLNA), keeping the local player around so playback can resume
  /// on disconnect.
  Future<void> startCasting(BasePlayer remotePlayer) async {
    if (isCasting) return;
    // While in a SyncPlay group the handoff runs local-only: the buffering
    // flap and session churn of the swap must not broadcast Buffering or a
    // session stop to the group (which would pause everyone) — and on
    // completion runLocalOnly nudges the cast to the group time.
    if (ref.read(isSyncPlayActiveProvider)) {
      await ref.read(syncPlayProvider.notifier).runLocalOnly(() => _startCastingInner(remotePlayer, true));
    } else {
      await _startCastingInner(remotePlayer, false);
    }
  }

  Future<void> _startCastingInner(BasePlayer remotePlayer, bool syncPlayActive) async {
    final model = ref.read(playBackModel);
    // A previous teardown for a device *switch* stashed the receiver's position
    // without reloading the local player, so prefer that over the local
    // player's own (stale) position.
    final position = castStartPosition;
    _castHandoffPosition = null;
    final remoteOwnsSession = remotePlayer is RemotePlayer && (remotePlayer as RemotePlayer).reportsOwnProgress;

    // Suppress the phone's reporting BEFORE pausing: the pause's own state
    // events would otherwise re-register the phone session after we close it.
    if (remoteOwnsSession) _remoteSessionHandoff = true;

    _previousPlayer = _player;
    castLog.info('startCasting: handing off to ${remotePlayer.runtimeType} '
        '(local playing=${_player?.lastState.playing ?? false}, pos=${position.inSeconds}s)');
    try {
      await _player?.pause();

      // When the receiver runs its own server session, close the phone's session
      // at the handoff point so the server doesn't keep a stale duplicate (this
      // also saves the resume point). stopCasting re-registers it via play().
      // Skipped in a SyncPlay group: Jellyfin broadcasts the session stop to
      // the group and pauses everyone (same reason loadPlaybackItem nulls the
      // model before stop) — the group governs position there anyway.
      // Closing the phone's session is a server round trip, and the swap to
      // the remote player is local; they used to run one after the other.
      Future<void>? closeSession;
      if (model != null && remoteOwnsSession && !syncPlayActive) {
        closeSession = model.playbackStopped(position, _player?.lastState.duration, ref).then<void>((_) {}).catchError(
          (Object error) {
            log('Failed to close local session on cast handoff: $error');
          },
        );
      }

      await setup(remotePlayer);
      if (!playbackRateSupported) {
        // Said to be at 1.5x, a television that knows no speed played at 1x,
        // and so did the end time. This device goes back to it as well: it is
        // what plays on after the cast.
        ref.read(playbackRateProvider.notifier).state = 1.0;
        await _previousPlayer?.setSpeed(1.0);
      }
      if (closeSession != null) await closeSession;

      // Belt-and-suspenders: the local player can occasionally resume from a late
      // media-kit "playing" event that races the pause during load, leaving audio
      // playing on the phone while we appear "connected" (#5). Pausing an
      // already-paused player is a no-op.
      if (_previousPlayer?.lastState.playing == true) {
        log('startCasting: local player still playing after handoff — re-pausing');
      }
      await _previousPlayer?.pause();
      // Keep it paused for the whole cast: a late media-kit "playing" event
      // would otherwise resume phone audio behind the casting placeholder.
      _guardLocalPlayerPaused();

      if (model != null) {
        await loadVideo(model, position, true);
        await play();
      }
      await _matchSpeed();
    } catch (error) {
      // Roll back the half-finished handoff so isCasting and the reporting
      // suppression can't stay latched onto a session that never started.
      log('startCasting failed — restoring the local player: $error');
      _remoteSessionHandoff = false;
      if (isCasting) await _restorePreviousPlayer();
      _previousPlayer = null;
      rethrow;
    }
  }

  /// Gives the player that took over the speed that is shown. Only when it is
  /// not the usual one, which every player starts at.
  Future<void> _matchSpeed() async {
    final speed = ref.read(playbackRateProvider);
    if (speed != 1.0 && playbackRateSupported) await _player?.setSpeed(speed);
  }

  /// Tears down the remote session. With [resumeLocal] (a real disconnect) it
  /// restores and resumes the local player where the receiver left off. With
  /// `resumeLocal: false` (switching cast targets) it keeps the phone **paused**
  /// and only remembers the position, so audio never blips out of the speaker
  /// between devices and the next device resumes from the same spot.
  ///
  /// [startPlaying] is false when nobody here asked for the cast to end: the
  /// TV was stopped with its own remote, switched off, or stopped answering.
  /// The video is then put back on this device where the TV left it, paused.
  /// With [keepPaused] so is one that was paused on the TV.
  Future<void> stopCasting({bool resumeLocal = true, bool startPlaying = true, bool keepPaused = false}) async {
    if (!isCasting) return;
    // Same local-only window as startCasting: the swap back must not
    // broadcast Buffering/session churn to a SyncPlay group.
    if (ref.read(isSyncPlayActiveProvider)) {
      await ref.read(syncPlayProvider.notifier).runLocalOnly(() => _stopCastingInner(resumeLocal, startPlaying, keepPaused));
    } else {
      await _stopCastingInner(resumeLocal, startPlaying, keepPaused);
    }
  }

  Future<void> _stopCastingInner(bool resumeLocal, bool startPlaying, bool keepPaused) async {
    final model = ref.read(playBackModel);
    final last = _player?.lastState;
    final position = last?.position ?? Duration.zero;
    if (model != null && remoteReportsProgress && position > Duration.zero) {
      // The device told the server itself. Left standing here, the film has
      // nothing to add when it is closed.
      ref.read(toldPlacesProvider).told(model.item.id, position.toRuntimeTicks);
      if (resumeLocal) {
        _noteStopped(model, position, last?.duration, reported: Future.delayed(const Duration(seconds: 2)));
      }
    }
    // One that failed or ran out was not paused by anyone.
    final wasPaused = keepPaused && last != null && !last.playing && !last.buffering && !last.error && !last.completed;

    await _restorePreviousPlayer();
    // Local playback owns the session again — resume reporting so play()
    // re-registers the phone with the server.
    _remoteSessionHandoff = false;
    // Also when it is the usual one: the next episode set that during the
    // cast, while this player was still at the speed from before.
    await _player?.setSpeed(ref.read(playbackRateProvider));

    if (!resumeLocal) {
      _castHandoffPosition = position;
      // Keep the just-restored local player silent until the next device takes
      // over.
      await _player?.pause();
      return;
    }

    if (model != null) {
      // The TV was stopped from its own remote, or went away, while the phone
      // is in a pocket: picking the video up there must not start it aloud.
      // It waits, paused, where the TV left off.
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final appLeft = lifecycle == AppLifecycleState.paused || lifecycle == AppLifecycleState.hidden;
      final keepPlaying = model.item is AudioModel ||
          ref.read(videoPlayerSettingsProvider).playVideoInBackground ||
          ref.read(isSyncPlayActiveProvider);
      // A cast that ended by itself does not start the phone playing either,
      // open or not: a television that dropped off the network left a phone
      // on the table playing the film through, muted, for half an hour. A
      // group is the exception; its members play when the group plays.
      // What was paused on the television stays paused here.
      final invited = (startPlaying && !wasPaused) || ref.read(isSyncPlayActiveProvider);
      final resume = invited && (!appLeft || keepPlaying) && !_castConnecting;
      castLog.info('stopCasting: back on this device at ${position.inSeconds}s, ${resume ? 'playing' : 'paused'}');
      await _loadBack(model, position, resume);
      // Loading takes a few seconds, and another cast can be asked for in
      // them: the phone must not then start playing under it.
      if (_castConnecting || isCasting) {
        castLog.info('stopCasting: a cast is starting again; this device stays paused');
        if (!isCasting) await _player?.pause();
        return;
      }
      if (resume) await play();
    } else {
      // Stopped on the television before: nothing goes on here, and what
      // played before the cast is still open.
      final spent = _conversions.held;
      await _player?.stop();
      _conversions.giveUp(spent);
    }
  }

  /// Disconnects from the cast device and leaves it playing, when it can play
  /// on without this app (see [RemotePlayer.canLeavePlaying]); otherwise the
  /// session simply ends. The phone is left with nothing loaded, as after the
  /// user stopped — the TV is where the watching carries on.
  ///
  /// No stop is reported for the item: its session on the server belongs to
  /// the device now (the receiver's own, or for DLNA the stream the phone
  /// started — a stop report there kills the TV's transcode).
  Future<void> leaveCasting() async {
    final remote = _player;
    if (remote is! RemotePlayer) return;
    castLog.info('Leaving "${(remote as RemotePlayer).deviceName}" playing');
    await (remote as RemotePlayer).leave();
    await _restorePreviousPlayer();
    await _stop(reportStopped: false);
    _remoteSessionHandoff = false;
  }

  /// Restores a consistent local state after a device-*switch* connect failed.
  /// `stopCasting(resumeLocal: false)` left the phone paused holding whatever
  /// media predated the cast, with the receiver's position only stashed — so
  /// reload the current item locally at that position (still paused: the user
  /// asked for a cast target, not the phone) and drop the stash so it cannot
  /// leak into an unrelated later cast. A no-op after a failed *fresh* connect
  /// (nothing stashed) or while a cast is still active.
  Future<void> abortCastSwitch() async {
    final position = _castHandoffPosition;
    _castHandoffPosition = null;
    if (position == null || isCasting) return;
    final model = ref.read(playBackModel);
    if (model == null) return;
    log('abortCastSwitch: reloading "${model.item.name}" locally at ${position.inSeconds}s (paused)');
    await _loadBack(model, position, false);
  }

  /// Loads [model] on this device again after a cast, and picks its tracks as
  /// any other load does. A subtitle file is not in the stream, and a picture
  /// subtitle may be the app's to draw: without a pick the first stayed away
  /// and the second was left to the player.
  Future<void> _loadBack(PlaybackModel model, Duration position, bool play) async {
    final music = _isAudioQueueMode && model.isAudioPlayback;
    // Begun on the television, music has no player here yet.
    if (music && _player is! LibMPV) await _setupMusicPlayer();
    await loadVideo(model, position, play);
    if (isCasting) return;
    if (music) await _queueBackHere(model.item);
    // Not waited for: a subtitle file comes from the server, and the film
    // need not wait for it.
    for (final pick in [setAudioTrack(null, model), setSubtitleTrack(null, model)]) {
      unawaited(pick.then<void>((_) {}, onError: (Object error) {
        castLog.warning('Back on this device: a track could not be picked: $error');
      }));
    }
  }

  /// Opens the full player. A cast player has no screen of its own to open:
  /// the player route shows the cast screen then.
  Future<void> openPlayer(BuildContext context) async {
    if (!isCasting) return _player?.open(context);
    await Navigator.of(context, rootNavigator: true).push(VideoPlayerRoute());
  }

  Future<void> _updatePositionWithRetry(PlaybackModel model, Duration position, bool isPlaying) async {
    try {
      await model.updatePlaybackPosition(position, isPlaying, ref);
    } catch (error, stackTrace) {
      log('Failed to send playing: $isPlaying state to server. Retrying once. Error: $error\n$stackTrace');
      try {
        await Future.delayed(const Duration(milliseconds: 250));
        await model.updatePlaybackPosition(position, isPlaying, ref);
      } catch (retryError, retryStackTrace) {
        log('Retry failed for playing: $isPlaying state update. Error: $retryError\n$retryStackTrace');
      }
    }
  }

  void _subscribePlayer() {
    // Guard order matters: `Platform.isWindows` itself reads
    // `Platform._operatingSystem` which is unsupported on Flutter Web
    // and throws. Always check `kIsWeb` first.
    // Not for a benchmark run: its media session would take the media keys
    // from whatever the person at the PC is playing.
    if (!kIsWeb && Platform.isWindows && !PerfBench.active && useSystemMediaSession) {
      // Built once and reused for every player. Each SMTCWindows registers its
      // own Windows media session, so making a new one per player swap leaves
      // stale sessions behind holding the metadata of whatever played then.
      final controls = smtc ??= SMTCWindows(
        enabled: ref.read(clientSettingsProvider).enableMediaKeys,
        config: const SMTCConfig(
          fastForwardEnabled: true,
          // The next and previous keys come through here and nowhere else -
          // the player's own shortcuts for them are Shift+N and Shift+P - so
          // they work with the window in the background and arrive once.
          nextEnabled: true,
          pauseEnabled: true,
          playEnabled: true,
          rewindEnabled: true,
          prevEnabled: true,
          stopEnabled: true,
        ),
      );

      // Outside `subscriptions`, which is torn down on every player swap, and
      // never cancelled - see the note in [dispose].
      _smtcSubscription ??= controls.buttonPressStream.listen((event) {
        switch (event) {
          case PressedButton.play:
            // The keyboard media key toggles through SMTC, so route it
            // past the next-up / skip-segment prompts first.
            //
            // Handled off this callback: everything up to the first await runs
            // inside the Rust event dispatch, and on the skip path that starts
            // a seek whose state updates call straight back into SMTC.
            // Re-entering it leaves it deaf to further presses.
            _noteWindowsKey(MediaCommand.play, 'play, unless a prompt takes it');
            _handleMediaButtonLater(play);
            break;
          case PressedButton.pause:
            _noteWindowsKey(MediaCommand.pause, 'pause, unless a prompt takes it');
            _handleMediaButtonLater(pauseFromOutside);
            break;
          case PressedButton.fastForward:
            _noteWindowsKey(MediaCommand.fastForward, 'seeking forward');
            fastForward();
            break;
          case PressedButton.rewind:
            _noteWindowsKey(MediaCommand.rewind, 'seeking back');
            rewind();
            break;
          case PressedButton.stop:
            _noteWindowsKey(MediaCommand.stop, 'stopping');
            stop();
            break;
          // Off this callback, like play and pause above.
          case PressedButton.previous:
            _noteWindowsKey(MediaCommand.previous, 'previous item');
            Future(skipToPrevious);
            break;
          case PressedButton.next:
            _noteWindowsKey(MediaCommand.next, 'next item');
            Future(skipToNext);
            break;
          case PressedButton.record:
            break;
          case PressedButton.channelUp:
            break;
          case PressedButton.channelDown:
            break;
        }
      },
          onError: (Object error, StackTrace stack) =>
              _log.warning('Windows media control button stream failed', error, stack));
    }

    subscriptions.add(_player!.stateStream.listen((value) {
      final keepForegroundAlive = !_betweenItems && (value.playing || value.buffering || _audioQueueTransitioning);

      _castHold.update(
        casting: isCasting,
        playing: keepForegroundAlive,
        needsPhone: switch (_player) {
          final FedPlayer fed => fed.feed.value != RemoteFeed.direct,
          _ => true,
        },
      );

      // Before the stop guard below: a stop that swallowed this left the
      // keys counted as taken, and the next start never took them.
      if (!value.playing && !_settlingTransport) _mediaKeysTaken = false;
      if (_isStopped) return;
      // However the player came to play - a play here, a load that starts by
      // itself, a step through the music queue, a remote device reporting it
      // plays.
      if (value.playing && !_betweenItems) unawaited(_playbackBecameActive());
      // Gone with a film left paused; only one that plays brings it back.
      if (_sessionAway && !value.playing) return;
      _sessionAway = false;

      // The player state ticks on every mpv time-pos update (~20x/s) and each
      // push here is a MediaSession.setPlaybackState binder call into
      // system_server. Android extrapolates the position itself from the last
      // update, so only send when something it cannot extrapolate changed, or
      // once every few seconds so the buffered position keeps up.
      final current = playbackState.value;
      final processingState = value.buffering ? AudioProcessingState.buffering : AudioProcessingState.ready;
      final now = clock.now();
      final drift = (value.position - current.position).abs();
      final stale =
          _lastMediaSessionPush == null || now.difference(_lastMediaSessionPush!) >= _mediaSessionPushInterval;
      if (keepForegroundAlive != current.playing ||
          processingState != current.processingState ||
          drift > _mediaSessionDriftTolerance ||
          stale) {
        _smtcStatus = null;
        _lastMediaSessionPush = now;
        playbackState.add(current.copyWith(
          bufferedPosition: value.buffer,
          processingState: processingState,
          updatePosition: value.position,
          // The rate lets Android extrapolate correctly between pushes.
          speed: value.rate,
          playing: keepForegroundAlive,
        ));
      }
      // A throwing Rust call here would otherwise vanish into the zone and
      // leave the media controls quietly stale.
      try {
        // As seldom as Android's above, not at every frame of the film.
        final status = value.playing ? PlaybackStatus.playing : PlaybackStatus.paused;
        if (status != _smtcStatus) {
          _smtcStatus = status;
          final controls = _windowsControls;
          controls?.setPosition(value.position);
          controls?.setPlaybackStatus(status);
        }
        _showThumbnailControls(playing: value.playing);
      } catch (error, stack) {
        _log.warning('Updating the Windows media controls failed', error, stack);
      }
      unawaited(_applyWakelock(_shouldKeepScreenOn(keepForegroundAlive)));
      // A remote player resolves its stream and talks to a device over the
      // network well after loadVideo returns, so its failures arrive here
      // rather than as an exception — surface them instead of leaving the UI
      // on an endless casting placeholder. Only as the player's own word
      // changes: mpv never says, and its every tick used to clear an error
      // the app had put up for it (see VideoPlayerNotifier).
      if (value.error != _playerSaidError) {
        _playerSaidError = value.error;
        if (value.error != ref.read(mediaPlaybackProvider).errorPlaying) {
          ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(errorPlaying: value.error));
        }
      }
      if (value.completed && !_audioQueueTransitioning) {
        if (_isAudioQueueMode) {
          _onAudioTrackCompleted();
        } else if (isCasting) {
          // The fullscreen autoplay UI (VideoPlayerNextWrapper) does not run
          // while casting — the player is minimized — so watched-state and the
          // next episode are driven from here instead.
          unawaited(_onCastVideoCompleted());
        }
      }
    }));
  }

  /// Playback here became active - started, resumed, the next item, a group's
  /// resume, a remote's play, back from a cast - whichever way it came: this
  /// app becomes the one the system's media controls talk to, as a press of
  /// play after a pause makes it. The keys are taken ([SystemMediaKeys.take])
  /// and the session is told it plays, with what plays.
  ///
  /// Reached from the player's own report that it plays, which every way of
  /// starting passes, and from [play] for players that report late. Once per
  /// start: the keys count as taken until playback stops being active.
  Future<void> _playbackBecameActive({PlaybackModel? model}) async {
    if (_mediaKeysTaken || _settlingTransport) return;
    _mediaKeysTaken = true;
    _pausedForSound = false;
    _log.info('playback active: taking the media keys');
    final stops = _stops;
    // Cast, nothing plays on this device: the keys are taken for the remote
    // controls, but the phone's audio focus is left to whatever plays here.
    await systemMediaKeys.take(audioFocus: !isCasting && _player?.takesAudioFocus != true);
    if (_stops != stops) {
      // A stop came in meanwhile and gave the keys up before this had them;
      // given up again now, unless a start since has taken them for itself.
      if (!_mediaKeysTaken) await systemMediaKeys.release();
      return;
    }
    // A pause may have come in meanwhile; it published itself.
    if (!_mediaKeysTaken) return;
    await _refreshMediaControls(model: model, playing: true);
  }

  /// Windows sends the media keys to one session, and it keeps sending them
  /// to whichever it settled on - a browser tab or Spotify played after us
  /// held on to them even once Chudder was playing again. Our session is
  /// made once and lives as long as the app, so it never looks new.
  ///
  /// Switching it off and on again registers it afresh, which Windows takes
  /// as the latest player: starting playback here takes the keys back, and
  /// whatever plays after us takes them in turn. The button handler sits on
  /// the controls themselves and survives the switch.
  Future<void> _reclaimWindowsMediaKeys(SMTCWindows controls) async {
    try {
      await controls.disableSmtc();
      await controls.enableSmtc();
      // A pause may have come in while the switch ran.
      final playing = _player?.lastState.playing ?? false;
      _smtcStatus = null;
      await controls.setPlaybackStatus(playing ? PlaybackStatus.playing : PlaybackStatus.paused);
    } catch (error, stack) {
      _log.warning('Taking the Windows media keys back on play failed', error, stack);
    }
  }

  /// The setting was moved while Windows' controls exist: they go, or come
  /// back with what plays.
  Future<void> _windowsControlsSwitched(bool enabled) async {
    final controls = smtc;
    if (controls == null) return;
    if (!enabled) {
      await controls.clearMetadata();
      await controls.disableSmtc();
      return;
    }
    if (_isStopped || ref.read(playBackModel) == null) return;
    final playing = _player?.lastState.playing ?? false;
    if (playing) await _reclaimWindowsMediaKeys(controls);
    await _refreshMediaControls(playing: playing);
  }

  static void _noteWindowsKey(MediaCommand command, String outcome) =>
      logMediaCommand(command, MediaCommandSource.windowsMediaControls, outcome);

  /// Runs a media button press on a later turn of the event loop, so the
  /// caller's own event dispatch has unwound before playback is touched.
  void _handleMediaButtonLater(Future<void> Function() fallback) {
    Future(() async {
      final consumedByPrompt = await _playerNotifier.mediaButtonPressed(fallback);
      if (consumedByPrompt) await _settleTransportState();
    });
  }

  /// A prompt took the press, so the pause SMTC asked for was never applied.
  /// Windows then stops routing media keys until the reported state changes,
  /// and a Bluetooth headset keeps its own model of that state from AVRCP -
  /// which merely reporting a paused/playing flicker did not satisfy.
  ///
  /// So make the transition real: pause and resume for a moment. Everything
  /// downstream sees a genuine transition because there was one.
  ///
  /// SyncPlay is unaffected. These are the raw player controls rather than
  /// `userPause`/`userPlay`, so no group command is sent, and the listener
  /// that infers user intent from the player only fires for a `changeSource`
  /// the native Android player sets - this runs on the Windows SMTC path,
  /// where the player is libMPV. The skip's own seek does reach the group,
  /// which is intended.
  Future<void> _settleTransportState() async {
    if (_player?.lastState.playing != true) return;
    _log.info('media button: taken by a prompt; pausing and resuming for a moment so the keys keep arriving');
    _settlingTransport = true;
    try {
      await pause();
      await Future.delayed(const Duration(milliseconds: 150));
      await play();
    } finally {
      _settlingTransport = false;
    }
  }

  /// When playback last started or resumed, for [startingGrace].
  DateTime? _playingSince;
  bool _wasPlaying = false;

  /// The last error flag the player reported; see the state listener.
  bool _playerSaidError = false;

  /// The app shows the item could not be played: the player stops trying
  /// to open it again by itself.
  void giveUpLoading() => _player?.giveUpLoading();

  /// See [BasePlayer.brokenOff].
  bool get brokenOff => _player?.brokenOff ?? false;

  /// See [BasePlayer.endAtBreak].
  void endAtBreak() => _player?.endAtBreak();

  /// How long after playback starts a pause from outside the app is ignored.
  ///
  /// Starting to play is what moves a pair of headphones on two devices
  /// over to this one, and on its way the pair sends the device it left a
  /// pause. When that one is in the same SyncPlay group - or is this one,
  /// a moment late - the pause stopped everybody, the moment they started.
  /// Nobody means to pause in the first second from a headset or the
  /// notification; the app's own buttons are never held back. Two seconds
  /// ate a media key pressed straight after starting playback in another
  /// window - a second is the hand-over and no more.
  static const startingGrace = Duration(seconds: 1);

  bool get _justStarted {
    final since = _playingSince;
    return _player?.lastState.playing == true && since != null && clock.now().difference(since) < startingGrace;
  }

  /// Whether a pause from outside the app - headphones, the notification,
  /// the lock screen, a media key - is held back right now.
  bool holdsOutsidePause(String what) {
    if (!_justStarted) return false;
    _log.info('$what from outside the app ignored: playback started under ${startingGrace.inSeconds}s ago');
    return true;
  }

  /// How soon after a play held back off the screen the app has to be back
  /// for it to be carried out after all.
  static const heldPlayLasts = Duration(seconds: 5);
  DateTime? _playHeldAt;

  /// Whether a play from outside the app is held back because the app has
  /// left a television's screen: nobody there can see the film it starts.
  /// Google TV's Assistant pauses what plays when it is called up and starts
  /// it again when it goes - also when the person has gone to the home
  /// screen by then, where the film played on unseen. Back in the app within
  /// [heldPlayLasts] - it was only the Assistant over the film - it plays.
  ///
  /// Only a television, where the film is the picture: on a phone the
  /// notification and a headset start it on purpose. Not music, a video
  /// meant to play on in the background, or the native player, whose own
  /// activity is on screen while this one is not.
  bool holdsOutsidePlay(String what) {
    if (!ref.read(argumentsStateProvider).leanBackMode || isCasting || _player is NativePlayer) return false;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != AppLifecycleState.paused && lifecycle != AppLifecycleState.hidden) return false;
    final item = ref.read(playBackModel)?.item;
    if (item == null || item is AudioModel || _player?.lastState.playing == true) return false;
    if (ref.read(videoPlayerSettingsProvider).playVideoInBackground) return false;
    _log.info('$what from outside the app held back: the app is not on the television\'s screen');
    _playHeldAt = clock.now();
    return true;
  }

  Future<void> pauseFromOutside() async {
    if (!holdsOutsidePause('pause')) await pause();
  }

  /// The notification's and a headset's skips: by the user's own skip
  /// lengths, as the player's buttons. Offered before, they did nothing.
  @override
  Future<void> fastForward() => _skipBy(forward: true);

  @override
  Future<void> rewind() => _skipBy(forward: false);

  ({Duration back, Duration forward}) get _skipLengths {
    final settings = ref.read(userProvider)?.userSettings;
    return (
      back: settings?.skipBackDuration ?? defaultSkipBack,
      forward: settings?.skipForwardDuration ?? defaultSkipForward,
    );
  }

  final _skipLabels = SkipLabels();

  Future<void> _skipBy({required bool forward}) async {
    final lengths = _skipLengths;
    final step = forward ? lengths.forward : lengths.back;
    // A held fast-forward key repeats: a run of seeks, each step from where
    // the last one was heading.
    final target = seekBase + (forward ? step : -step);
    await scrubTo(target < Duration.zero ? Duration.zero : target);
  }

  @override
  Future<void> skipToNext() async {
    if (_isAudioQueueMode) {
      final wasRepeatOne = await _disableRepeatOneForSkip();
      if (!wasRepeatOne &&
          _player is LibMPV &&
          _isMpvPlaylistInSync() &&
          _mpvPlaylistItems.length > _mpvPlaylistCurrentIndex + 1) {
        final current = _mpvPlaylistItems[_mpvPlaylistCurrentIndex];
        final next = _mpvPlaylistItems[_mpvPlaylistCurrentIndex + 1];
        if (!_shouldCrossfade(current, next, manual: true)) {
          await (_player as LibMPV).playerNext();
          await Future.delayed(const Duration(milliseconds: 125));
          await _player?.play();
          return;
        }
      }
      await _playNextQueueItem(manual: true);
      await _player?.play();
      return;
    }
    return loadNextVideo();
  }

  @override
  Future<void> skipToPrevious() async {
    if (_isAudioQueueMode) {
      if (_player?.lastState.position != null && _player!.lastState.position >= const Duration(seconds: 3)) {
        await _player?.seek(Duration.zero);
        await Future.delayed(const Duration(milliseconds: 125));
        await _player?.play();
        return;
      }
      final wasRepeatOne = await _disableRepeatOneForSkip();
      if (!wasRepeatOne && _player is LibMPV && _isMpvPlaylistInSync() && _mpvPlaylistCurrentIndex > 0) {
        final current = _mpvPlaylistItems[_mpvPlaylistCurrentIndex];
        final previous = _mpvPlaylistItems[_mpvPlaylistCurrentIndex - 1];
        if (!_shouldCrossfade(current, previous, manual: true)) {
          await (_player as LibMPV).playerPrevious();
          await Future.delayed(const Duration(milliseconds: 125));
          await _player?.play();
          return;
        }
      }
      await _playPreviousQueueItem();
      return;
    }
    return loadPreviousVideo();
  }

  bool _shouldKeepScreenOn(bool playing) {
    final item = ref.read(playBackModel.select((value) => value?.item));
    // While casting the video is on the remote device and the phone is just a
    // remote control — don't burn its battery holding the screen awake.
    return playing && item is! AudioModel && !isCasting;
  }

  /// [force] re-applies even when the cached state already matches, since
  /// Android silently clears the keep-screen-on flag while we still think it's set.
  Future<void> _applyWakelock(bool shouldEnable, {bool force = false}) async {
    if (!force && shouldEnable == _wakelockEnabled) return;
    _wakelockEnabled = shouldEnable;
    if (shouldEnable) {
      await WakelockPlus.enable();
    } else {
      await WakelockPlus.disable();
    }
  }

  Future<void> reassertWakelock() async =>
      _applyWakelock(_shouldKeepScreenOn(_player?.lastState.playing ?? false), force: true);

  /// Whether a play or pause arriving now is the group's to decide: there is
  /// a group, and the call is not the group's own command, a track switch
  /// kept local, or this class settling the media session.
  bool get _groupOwnsTransport {
    if (_settlingTransport || !ref.read(isSyncPlayActiveProvider)) return false;
    if (ref.read(syncPlayProvider).isInLocalOnlyMode) return false;
    return !_playerNotifier.syncPlayActionInFlight;
  }

  bool _settlingTransport = false;

  /// See [LibMPV.waitUntilPlayable]. Other players say so themselves.
  Future<void> waitUntilPlayable() async {
    final player = _player;
    if (player is LibMPV) await player.waitUntilPlayable();
  }

  /// In a group a pause is a position the whole group shares, so it lands
  /// at once: faded out, this player ran on a fifth of a second past it and
  /// had to be moved back at the next resume.
  void _setGroupTransport() {
    final player = _player;
    // Nor on a television: the fade is a volume step every 16 ms through a
    // platform call, and on a slow box the picture ran on well past the press
    // before it stopped. A remote's pause is expected to land as it is pressed.
    if (player is LibMPV) {
      player.instantTransport = ref.read(isSyncPlayActiveProvider) || ref.read(argumentsStateProvider).leanBackMode;
    }
  }

  @override
  Future<void> pause() async {
    _pausedForSound = false;
    if (_isStopped) return;
    if (_groupOwnsTransport) {
      await _playerNotifier.transportFromOutside(play: false);
      return;
    }
    final model = ref.read(playBackModel);
    if (model == null || !(_player?.lastState.playing == true)) return;
    _setGroupTransport();
    await _player?.pause();
    final position = _player?.lastState.position ?? Duration.zero;
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      updatePosition: position,
      controls: [MediaControl.play],
    ));
    unawaited(_applyWakelock(false));
    final playerState = _player;
    if (playerState != null) {
      if (!remoteReportsProgress) {
        await _updatePositionWithRetry(model, position, false);
      }
      await _refreshMediaControls(model: model, playing: false);
    }
    return super.pause();
  }

  @override
  Future<void> play() async {
    if (_groupOwnsTransport) {
      await _playerNotifier.transportFromOutside(play: true);
      return;
    }
    final playBackItem = ref.read(playBackModel.select((value) => value?.item));
    if (playBackItem is AudioModel) {
      _isStopped = false;
    }
    _betweenItems = false;
    unawaited(_applyWakelock(_shouldKeepScreenOn(true)));
    // Nothing is awaited before the player is told: a pause arriving in a
    // wait here found nothing playing, did nothing, and was overtaken - in a
    // group, one member ran on alone in a group that had paused.
    _setGroupTransport();
    await _player?.play();

    // Report the freshest position we know - see [startReportPosition] - else
    // the model's startDuration(): a userData snapshot that goes stale after
    // e.g. a cast handback, where the receiver progressed the item long past
    // it.
    final currentPosition = startReportPosition(
          live: _player?.lastState.position ?? Duration.zero,
          loadedAt: _lastLoadPosition,
          newPlayback: _isNewPlayback,
        ) ??
        await ref.read(playBackModel.select((value) => value?.startDuration()));
    if (_isNewPlayback || !playbackState.value.playing) {
      _isNewPlayback = false;
      if (!remoteReportsProgress) {
        final model = ref.read(playBackModel);
        if (model != null) unawaited(_reportStarted(model, currentPosition));
      }
    }
    if (playBackItem == null) return;

    // Usually done already, by the player's report that it plays; a remote
    // device can take a while to send one.
    await _playbackBecameActive(model: ref.read(playBackModel));

    return super.play();
  }

  Future<void> _refreshMediaControls({PlaybackModel? model, required bool playing}) async {
    if (!ref.read(clientSettingsProvider).enableMediaKeys) return;
    if (_sessionAway && !playing) return;
    final playbackModel = model ?? ref.read(playBackModel);
    if (playbackModel == null) return;

    final playBackItem = playbackModel.item;
    final poster =
        playBackItem.images?.primary ?? (playBackItem is ItemStreamModel ? playBackItem.parentImages?.primary : null);
    final currentPosition = _player?.lastState.position ?? await playbackModel.startDuration() ?? Duration.zero;

    windowSMTCSetup(playBackItem, currentPosition, playing);

    final hasNextVideo = ref.read(playBackModel.select((value) => value?.nextVideo != null));
    final hasPreviousVideo = ref.read(playBackModel.select((value) => value?.previousVideo != null));

    final queue = playbackModel.queue;
    final currentQueueIndex = queue.indexWhere((entry) => entry.id == playbackModel.item.id);
    final hasAudioQueue = queue.length > 1;
    final hasNextAudio = hasAudioQueue && (currentQueueIndex >= 0 ? currentQueueIndex < queue.length - 1 : true);
    final hasPreviousAudio = _isAudioQueueMode || (hasAudioQueue && (currentQueueIndex > 0 || currentQueueIndex == -1));

    final canSkipNext = hasNextVideo || hasNextAudio;
    final canSkipPrevious = hasPreviousVideo || hasPreviousAudio;

    final isMusic = playBackItem is AudioModel;

    // The line under the title. Music names its artist; a video said "null"
    // there. An episode names its show and where it falls, a film its year,
    // and a cast says where it is playing.
    final l10n = ref.read(localizationContextProvider)?.localized;
    final device = isCasting ? ref.read(castProvider).connectedDeviceName : null;
    final String? album = switch (playBackItem) {
      AudioModel audio => audio.album,
      EpisodeModel episode => episode.seriesName,
      _ => null,
    };
    final artist = switch (playBackItem) {
      AudioModel audio => audio.artistModel?.name,
      _ => [
          switch (playBackItem) {
            EpisodeModel episode => [
                episode.seriesName,
                if (l10n != null) episode.seasonEpisodeLabel(l10n),
              ].nonNulls.where((part) => part.isNotEmpty).join(' · '),
            _ => playBackItem.overview.yearAired?.toString(),
          },
          if (device != null && l10n != null) l10n.castingTo(device),
        ].nonNulls.where((part) => part.isNotEmpty).join(' · '),
    };

    mediaItem.add(MediaItem(
      id: playBackItem.id,
      album: album,
      artist: artist,
      displaySubtitle: artist ?? '',
      title: playBackItem.title,
      genre: playBackItem.overview.genres.join(', '),
      rating: Rating.newHeartRating(playBackItem.userData.isFavourite),
      duration: playBackItem.overview.runTime ?? const Duration(seconds: 0),
      artUri: poster != null ? _imageDataToUri(poster.path) : null,
    ));
    // One pair of arrows beside play: previous and next, for a video too -
    // the notification's bar already scrubs. A pair of skips as well looked
    // like the same buttons twice. The skips stay for a headset or a car
    // ([systemActions]), not as buttons.
    final controls = [
      if (canSkipPrevious) MediaControl.skipToPrevious,
      if (playing) MediaControl.pause else MediaControl.play,
      if (canSkipNext) MediaControl.skipToNext,
    ];
    final playAt = controls.indexWhere((c) => c == MediaControl.pause || c == MediaControl.play);
    final compact = [
      for (final i in [playAt - 1, playAt, playAt + 1])
        if (i >= 0 && i < controls.length) i,
    ];
    if (!isMusic && useSystemMediaSession) _skipLabels.show(back: _skipLengths.back, forward: _skipLengths.forward);
    playbackState.add(PlaybackState(
      playing: playing,
      updatePosition: currentPosition,
      bufferedPosition: _player?.lastState.buffer ?? playbackState.value.bufferedPosition,
      // In the order they are on screen. Folded up, the notification shows
      // play and its neighbours.
      controls: controls,
      androidCompactActionIndices: compact,
      systemActions: {
        if (canSkipNext) MediaAction.skipToNext,
        if (canSkipPrevious) MediaAction.skipToPrevious,
        MediaAction.seek,
        if (!isMusic) MediaAction.fastForward,
        if (playbackRateSupported) MediaAction.setSpeed,
        if (!isMusic) MediaAction.rewind,
      },
      processingState:
          (_player?.lastState.buffering ?? false) ? AudioProcessingState.buffering : AudioProcessingState.ready,
    ));
  }

  Future<void> windowSMTCSetup(ItemBaseModel playBackItem, Duration currentPosition, bool playing) async {
    final mainContext = ref.read(localizationContextProvider);
    final poster =
        playBackItem.images?.primary ?? (playBackItem is ItemStreamModel ? playBackItem.parentImages?.primary : null);

    //Windows setup
    _smtcStatus = null;
    smtc?.updateMetadata(MusicMetadata(
      title: playBackItem.title,
      artist: mainContext != null ? playBackItem.label(mainContext.localized) : null,
      thumbnail: poster != null ? _imageDataToUri(poster.path).toString() : null,
    ));
    smtc?.updateTimeline(
      PlaybackTimeline(
        startTimeMs: 0,
        endTimeMs: (playBackItem.overview.runTime ?? const Duration(seconds: 0)).inMilliseconds,
        positionMs: currentPosition.inMilliseconds,
        minSeekTimeMs: 0,
        maxSeekTimeMs: (playBackItem.overview.runTime ?? const Duration(seconds: 0)).inMilliseconds,
      ),
    );

    smtc?.enableSmtc();
    smtc?.setPlaybackStatus(playing ? PlaybackStatus.playing : PlaybackStatus.paused);
    _showThumbnailControls(playing: playing);
  }

  /// Silences the player and tears the media session down. Split out of
  /// [stop] because everything below its early returns was skippable, and a
  /// player left running with no UI attached to it cannot be stopped by any
  /// other means — the session keeps the app alive, so it cannot even be
  /// killed.
  ///
  /// [keepNextOpen]: the file is only paused when what comes next is the item
  /// mpv opened ahead (see [LibMPV.preopenNext]): a stop would throw that away.
  Future<void> _silence({String? keepNextOpen}) async {
    final player = _player;
    if (keepNextOpen != null && player is LibMPV && player.preopenedNextUrl == keepNextOpen) {
      await player.pauseForNext();
    } else {
      await player?.stop();
    }
    unawaited(_applyWakelock(false));
    _smtcStatus = null;
    smtc?.setPlaybackStatus(PlaybackStatus.stopped);
    smtc?.clearMetadata();
    unawaited(thumbnailControls.hide());
    _mediaKeysTaken = false;
    _stops++;
    await systemMediaKeys.release();
    playbackState.add(
      playbackState.value.copyWith(
        playing: false,
        processingState: AudioProcessingState.completed,
        controls: [],
      ),
    );
  }

  /// The BaseAudioHandler default is `stop()` — which, while casting, sends a
  /// Stop command to the receiver. Android 14+ lets the user swipe away even a
  /// foreground-service media notification, and the system can drop it when
  /// the service leaves the foreground after a pause, so with the default a
  /// dismissed phone notification kills playback on the TV. While casting the
  /// notification is only a remote control; losing it must not touch the
  /// receiver.
  @override
  Future<void> onNotificationDeleted() async {
    if (isCasting) {
      castLog.info('Media notification deleted while casting — ignoring (not stopping the receiver)');
      return;
    }
    await super.onNotificationDeleted();
  }

  /// The stop report of the item that was just left, if it is still on its way.
  Future<void>? _pendingStopReport;

  /// The start report of the song the audio queue went on to last. Its own
  /// stop goes after it.
  Future<void>? _queueStartReport;

  /// Tells the rows at once what the stop report is about to tell the server:
  /// played just now, and how far, or to the end.
  ///
  /// [reported] completes when the server has the report as well; see
  /// [playbackStoppedProvider] for who waits on it.
  void _noteStopped(
    PlaybackModel model,
    Duration position,
    Duration? totalDuration, {
    bool finished = false,
    required Future<void> reported,
  }) {
    try {
      final end = totalDuration ?? model.item.overview.runTime;
      final at = finished && end != null ? end : model.resolvedStopPosition(position, totalDuration);
      // Paused here long ago: another device may have been further since,
      // and the rows are about to hear it from the server.
      if (ref.read(toldPlacesProvider).isOld(model.item.id, at.toRuntimeTicks)) {
        ref.read(playbackStoppedProvider.notifier).state = PlaybackStopped(model.item, reported);
        return;
      }
      // The server's own rule: past nine tenths is watched.
      final done = end != null && end > Duration.zero && at.inMilliseconds >= end.inMilliseconds * 0.9;
      final before = model.item.userData;
      ref.read(userDataUpdatesProvider.notifier).note(
            model.item.id,
            before.copyWith(
              lastPlayed: DateTime.now().toUtc(),
              played: done || before.played,
              progress: done || end == null || end <= Duration.zero ? 0 : at.inMilliseconds / end.inMilliseconds * 100,
              playbackPositionTicks: done ? 0 : at.inMicroseconds * 10,
            ),
          );
    } catch (e) {
      log('Could not note the stop locally: $e');
    }
    ref.read(playbackStoppedProvider.notifier).state = PlaybackStopped(model.item, reported);
  }

  Future<void> _reportStopped(PlaybackModel model, Duration position, Duration? totalDuration) async {
    final reported = Completer<void>();
    // Also what a receiver tells the server by itself: the rows here heard of
    // it from nobody, and kept the place from before the cast.
    final toldThere = remoteReportsProgress;
    if (!toldThere || position > Duration.zero) {
      _noteStopped(model, position, totalDuration, reported: reported.future);
    }
    try {
      await Future.delayed(const Duration(seconds: 1));
      if (toldThere) {
        await Future.delayed(const Duration(seconds: 2));
        return;
      }
      if (remoteReportsProgress) return;
      await model.playbackStopped(position, totalDuration, ref);
    } catch (e) {
      log('Failed to report playback stopped: $e');
    } finally {
      reported.complete();
    }
  }

  /// Waits for any report still on its way to the server. For the moments the
  /// server has to know before something else happens - signing out, where a
  /// stop that arrives after the session is gone is a resume point lost.
  Future<void> flushReports() async {
    final pending = _pendingStopReport;
    if (pending != null) await pending;
  }

  /// The start report, which carries the position itself. Not waited for by
  /// the caller: the player is already running, and the route used to stay
  /// behind a spinner for two round trips of telemetry.
  Future<void> _reportStarted(PlaybackModel model, Duration? position) async {
    try {
      await _pendingStopReport;
      // Replaced while the stop before it went out (two loads in a row): its
      // own stop is already on its way, and a start after it put a session
      // back on the server that nothing played - for a transcode whose job
      // was gone, as a direct play.
      if (!isSameStream(ref.read(playBackModel), model)) return;
      await model.playbackStarted(position ?? Duration.zero, ref);
    } catch (e) {
      log('Failed to report playback started: $e');
    }
  }

  /// The stop used between one item and the next. [stop] is for the user
  /// pressing stop: it marks the player disposed (which tears down PiP - the
  /// system window cannot be re-entered programmatically), waits a second and
  /// nulls the playback model (which erases every minimized surface). None of
  /// that may happen mid-switch: silence the old item, report its session
  /// closed, and leave all presentation state alone for the incoming load.
  ///
  /// [finished] reports the old item at its end rather than where it was
  /// left, which is what has the server mark it played. [nextUrl] is the
  /// stream of the item that comes next, when known. [stoppedAt] is where the
  /// item stood when the player cannot say: a file that never opened reads
  /// 0:00 (or the last film's position), and a stop reported there is the
  /// resume point lost.
  Future<void> stopForItemSwitch({bool finished = false, String? nextUrl, Duration? stoppedAt}) async {
    final playbackModel = ref.read(playBackModel);
    // Not the 0:00 of a stream just loaded (a switch right after a load).
    final position = stoppedAt ??
        reloadPosition(_player?.lastState.position ?? ref.read(mediaPlaybackProvider).lastPosition);
    _lastLoadPosition = null;
    final totalDuration = _player?.lastState.duration;
    _betweenItems = true;
    await _silence(keepNextOpen: nextUrl);
    if (playbackModel != null && !remoteReportsProgress) {
      final end = totalDuration ?? playbackModel.item.overview.runTime;
      final reported = playbackModel
          .playbackStopped(finished && end != null ? end : position, totalDuration, ref)
          .then<void>((_) {}, onError: (Object e) => log('Failed to report playback stopped: $e'));
      // The next item's start report waits on it, as after [stop]: landing
      // after that start, the stop of the item left cleared what the server
      // says this device plays, and an app controlling it took that for a
      // stop.
      _pendingStopReport = reported;
      _noteStopped(playbackModel, position, totalDuration, finished: finished, reported: reported);
    }
  }

  /// Has mpv open the next item's stream [url] ahead of its turn, where mpv
  /// plays here (see [LibMPV.preopenNext]); nothing while casting.
  Future<void> preopenNext(String url) async {
    final player = _player;
    if (player is LibMPV && !isCasting) {
      _conversions.made(url);
      await player.preopenNext(url);
    }
  }

  @override
  Future<void> stop() => _stop();

  /// After a stop that came from elsewhere - another device, the system's
  /// media controls: Android's own player has a screen of its own, which
  /// stood on the last picture. The app's player page closes itself.
  Future<void> closeStoppedScreen() async {
    final player = _player;
    if (player is NativePlayer && !isCasting) await player.closeScreen();
  }

  void _leaveAudioQueue() {
    _isAudioQueueMode = false;
    _playlistIndexSub?.cancel();
    _playlistIndexSub = null;
    _prefetchBuffer?.invalidate();
    _prefetchBuffer = null;
    _mpvPlaylistItems = [];
    _mpvPlaylistCurrentIndex = 0;
    _syncingPlaylist = false;
    _syncPlaylistPending = false;
  }

  Future<void> _stop({bool reportStopped = true}) async {
    if (isCasting) {
      castLog.info('stop() invoked while casting — the receiver will be told to stop', null, StackTrace.current);
    }
    final playbackModel = ref.read(playBackModel);

    // Stop the sound before anything can decide there is nothing to do. Both
    // of the conditions below used to return with the player still playing:
    // no playback model (cancelled before it was set) and an already-latched
    // stop (a load that finished after the first stop and started playing).
    // Not while casting: the player here is paused then, and may still read.
    final spent = isCasting ? const <Conversion>{} : _conversions.held;
    if (playbackModel == null || _isStopped) {
      await _silence();
      _conversions.giveUp(spent);
      return;
    }
    _isStopped = true;

    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.disposed));
    ref.read(windowTitleProvider.notifier).setPlayTitle(null);

    // A player that's already gone reports nothing, and posting a stop at zero
    // tells the server to forget the resume point entirely - worse than a
    // slightly stale one. Fall back to the last position we saw. A film that
    // has not opened, or could not, reads 0:00 and does the same: it is left
    // where it was to start.
    final position = reloadPosition(_player?.lastState.position ?? ref.read(mediaPlaybackProvider).lastPosition);
    _lastLoadPosition = null;
    final totalDuration = _player?.lastState.duration;

    // Silence straight after reading the position, not at the end: the report
    // below waits a second and then goes to the network, and none of that is
    // a reason to keep playing sound at someone who pressed stop.
    await _silence();
    _conversions.giveUp(spent);

    // Reported in a moment, and not waited for. The report waits a second so
    // it does not land on top of a progress post, then goes to the network;
    // neither is a reason to hold up whatever is being started next, and
    // this used to sit in front of every play while something else was
    // loaded. The next start report waits on it instead, so the server still
    // hears the two in the order they happened.
    if (reportStopped) _pendingStopReport = _reportStopped(playbackModel, position, totalDuration);
    _remoteSessionHandoff = false;
    // Android's own player had any corrected subtitle copies: not needed now.
    if (_player is NativePlayer) unawaited(clearCorrectedSubtitleCopies());

    ref.read(playBackModel.notifier).update((_) => null);

    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: Duration.zero));

    if (_isAudioQueueMode) {
      _leaveAudioQueue();
      // Casting, the player from before is this device's own, for when the
      // cast is over: stopping the music leaves the device connected.
      if (!isCasting) await _restorePreviousPlayer();
    }

    mediaItem.value = null;

    return super.stop();
  }

  Future<void> playOrPause() async {
    // Hardware media keys, SMTC and the thumbnail bar land here directly —
    // route through the group while SyncPlay is active, or the toggle stays
    // local and the next group command reverts it. userPause/userPlay call
    // state.pause()/play() (not this method), so there is no recursion.
    if (ref.read(isSyncPlayActiveProvider)) {
      if (_player?.lastState.playing == true) {
        await _playerNotifier.userPause();
      } else {
        await _playerNotifier.userPlay();
      }
      return;
    }
    // The same play and pause as every other way in, media keys and all.
    return _player?.lastState.playing == true ? pause() : play();
  }

  Uri _imageDataToUri(String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return Uri.parse(path);
    }
    return Uri.file(path);
  }

  bool _isMpvPlaylistInSync() {
    final playbackModel = ref.read(playBackModel);
    if (playbackModel == null) return false;
    if (_mpvPlaylistItems.isEmpty) return false;
    if (_mpvPlaylistCurrentIndex < 0 || _mpvPlaylistCurrentIndex >= _mpvPlaylistItems.length) return false;
    return _mpvPlaylistItems[_mpvPlaylistCurrentIndex].id == playbackModel.item.id;
  }

  /// Handles a remote player reaching the end of an item while casting.
  ///
  /// Watched-state needs no explicit call: the paths below end up reporting
  /// playbackStopped at the final position (the Jellyfin receiver reports its
  /// own stop), and the *server* applies its MaxResumePct rule to mark the item
  /// played — exactly how local playback marks things watched. Doing it
  /// client-side with markAsPlayed would override the user's server settings.
  Future<void> _onCastVideoCompleted() async {
    if (_castCompletionHandled) return;
    _castCompletionHandled = true;

    final model = ref.read(playBackModel);
    if (model == null) return;

    // Not the end: its stream broke off, whatever the device calls it. Going
    // on from here left the rest of the film unseen, a show an episode
    // ahead. A minute, as a device can be a while behind in saying where it
    // is.
    final last = _player?.lastState;
    if (last != null &&
        endedEarly(position: last.position, duration: last.duration, leastMissing: const Duration(minutes: 1))) {
      castLog.warning('the device says the item has ended at ${last.position} of ${last.duration}; stopping there');
      await stop();
      return;
    }

    final autoNext = ref.read(videoPlayerSettingsProvider).nextVideoType;
    final nextVideo = model.nextVideo;
    // The sleep timer, or nobody there to say they are still watching, ends
    // it here instead.
    if (autoNext != AutoNextType.off && nextVideo != null && await ref.read(autoAdvanceGateProvider).mayGoOn()) {
      log('Cast reached the end — advancing to "${nextVideo.name}"');
      await ref.read(playbackModelHelper).loadNewVideo(nextVideo);
    } else {
      await stop();
    }
  }

  /// Applies the selected quality option to the cast receiver. "Original"
  /// maps to a very high cap so compatible files direct-play; "Auto" lets the
  /// receiver detect its own bandwidth. The server still negotiates against
  /// the receiver's device profile, so incompatible streams cannot happen.
  Future<void> applyCastQuality(PlaybackModel model) async {
    final player = _player;
    final maxBitrate = castBitrateOf(model.bitRateOptions);
    if (player is JellyfinReceiverPlayer) {
      await player.setMaxBitrate(maxBitrate);
    } else if (player is DlnaPlayer) {
      // DLNA rebuilds its own stream: a real cap transcodes at that bitrate,
      // "original"/auto keeps the file direct-playing.
      await player.setMaxBitrate(maxBitrate);
    } else if (player is CastMediaPlayer) {
      await player.setMaxBitrate(maxBitrate);
    } else if (player is AirPlayVideoPlayer) {
      await player.setMaxBitrate(maxBitrate);
    }
  }

  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async =>
      await _player?.setAudioTrack(model, playbackModel) ?? -1;

  /// A Blu-ray PGS track is drawn by the app for every player (see
  /// [PgsSubtitlesNotifier]): the player itself is given no subtitle then,
  /// while the choice made stays the track. Until the app has read the
  /// track the player draws it, and the notifier picks it again once it is
  /// read.
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    final player = _player;
    if (player == null) return -1;
    // A file kept on this device is nothing another one can show.
    if (isCasting && (model?.isLocalFile ?? false)) model = SubStreamModel.no();
    final wanted = model ?? playbackModel.defaultSubStream;
    final pgs = ref.read(pgsSubtitlesProvider.notifier);
    final appDraws = _appDrawsPictureSubtitles
        ? pgs.take(
            playbackModel,
            wanted,
            includeDvd: player.needsBitmapOverlay,
            serverFallback: player.serverDrawsUnreadablePictures,
            unseenMeanwhile: player.needsBitmapOverlay,
          )
        : pgs.release();
    if (appDraws) {
      await player.setSubtitleTrack(SubStreamModel.no(), playbackModel);
      return wanted!.index;
    }
    final index = await player.setSubtitleTrack(model, playbackModel);
    // Read while the player was switching to it: the hand-over may have
    // come in before this pick, which would leave both drawing it.
    if (wanted != null && pgs.drawing(playbackModel, wanted)) {
      await player.setSubtitleTrack(SubStreamModel.no(), playbackModel);
    }
    return index;
  }

  void subtitlesRelisted({int? from, int? to}) => _player?.subtitlesRelisted(from: from, to: to);

  /// The subtitle on the screen when [chosen] is the one picked: none for a
  /// file kept on this device while another one plays.
  SubStreamModel? shownSubtitle(SubStreamModel? chosen) => isCasting && (chosen?.isLocalFile ?? false) ? null : chosen;

  /// Where the server hands out [stream] of [playback], a text track inside
  /// the film, as a file (see [pickSubtitleServerCopy]).
  @visibleForTesting
  String? subtitleCopyAddress(PlaybackModel playback, SubStreamModel stream) => !hasSubtitleServerCopy(playback, stream)
      ? null
      : subtitleStreamUrl(
          ref,
          itemId: playback.item.id,
          mediaSourceId: playback.mediaSourceId,
          index: stream.index,
          extension: 'srt',
        );

  /// Whether a PGS track is the app's to draw rather than the player's.
  bool get _appDrawsPictureSubtitles => !isCasting && (_player?.subtitlesInApp ?? false);

  /// Gets [next]'s own subtitle ready before it plays, where the app is the
  /// one to draw it: a PGS track (or a DVD one, where the player needs the
  /// app to draw those) is read ahead (see
  /// [PgsSubtitlesNotifier.readAhead]), so the pick that starts it finds it
  /// read.
  void readSubtitlesAhead(PlaybackModel next) {
    if (!_appDrawsPictureSubtitles) return;
    ref
        .read(pgsSubtitlesProvider.notifier)
        .readAhead(next, next.defaultSubStream, includeDvd: _player?.needsBitmapOverlay ?? false);
  }

  /// Has the server get [playing]'s picture subtitles ready while it plays,
  /// where nothing could draw one while the app reads it (see
  /// [PgsSubtitlesNotifier.warmUp]): a pick later in the film then shows
  /// at once, not after the server's extraction. Not in a browser, which
  /// cannot let go of an answer before it has all of it; nor with subtitles
  /// off, when one is not likely to be picked. The server keeps what it
  /// extracted, so a film costs it one read of the file, ever.
  void prepareSubtitles(PlaybackModel playing) {
    if (kIsWeb || !picturesUnseenMeanwhile) return;
    final subtitle = playing.defaultSubStream;
    if (subtitle == null || subtitle.index == SubStreamModel.no().index) return;
    ref.read(pgsSubtitlesProvider.notifier).warmUp(playing, includeDvd: true);
  }

  /// Whether the app draws picture subtitles and nothing else can while it
  /// reads them (see [PgsSubtitles.unseenMeanwhile]): a television's direct
  /// output, a browser.
  bool get picturesUnseenMeanwhile => _appDrawsPictureSubtitles && (_player?.needsBitmapOverlay ?? false);

  /// Whether the subtitles' timing can be moved while playing (not while
  /// casting: the remote device draws them).
  bool get supportsSubtitleDelay => !isCasting && (_player?.supportsSubtitleDelay ?? false);

  /// While casting: whether the player waiting here can, so that a timing
  /// settled meanwhile is kept for it.
  bool get movesSubtitlesAfterCast => isCasting && (_previousPlayer?.supportsSubtitleDelay ?? false);

  /// The subtitle timing asked for last (see [setSubtitleTiming]): put back
  /// once a video is open, since the player starts every file at the timing
  /// the file has - and the item's own timing may have been settled while it
  /// was still opening.
  SubtitleTimeMap _subtitleTiming = SubtitleTimeMap.identity;

  /// Retimes the subtitles of what plays by [map] (see
  /// [BasePlayer.setSubtitleTiming]).
  Future<void> setSubtitleTiming(SubtitleTimeMap map) async {
    _subtitleTiming = map;
    await _player?.setSubtitleTiming(map);
  }

  Future<void> setDebanding(bool enabled) async => _player?.setDebanding(enabled);

  Future<void> setAudioOutput(String? name) async => _player?.setAudioOutput(name);

  Future<void> applySoundSettings(VideoPlayerSettingsModel settings) async => _player?.applySoundSettings(settings);

  void forgetLoadedSubtitles() => _player?.forgetLoadedSubtitles();

  /// Turns the player's own drawing of the chosen subtitle off (and on
  /// again) without changing which subtitle is chosen: the app draws it
  /// meanwhile, moved in time.
  Future<void> setNativeSubtitlesHidden(bool hidden) async {
    final playback = ref.read(playBackModel);
    if (playback == null) return;
    // Nothing of the app's is over Android's own player to draw it instead.
    if (_player is NativePlayer) return;
    if (hidden) {
      await _player?.setSubtitleTrack(SubStreamModel.no(), playback);
    } else {
      // Through the same choice as any other pick: a track the app draws
      // stays off in the player.
      await setSubtitleTrack(playback.mediaStreams?.currentSubStream, playback);
    }
  }

  /// Lowers what is heard to [factor] of the volume it plays at, for the
  /// sleep timer's fade; 1 puts it back. The setting itself is left alone.
  /// Not while casting: the device's own volume is not the app's to sink.
  Future<void> setOutputFade(double factor) async {
    if (isCasting) return;
    await _player?.setVolume(ref.read(videoPlayerSettingsProvider).volume * factor.clamp(0.0, 1.0));
  }

  Future<void> setVolume(double volume) async {
    // Do not pin local playback to full volume while casting: the remote
    // device is what "volume" means there, not this phone's system volume.
    // Nor on a television, whose own volume is out of reach: the player's
    // is the one there is (see usesSystemVolume).
    if (!isCasting && ref.read(videoPlayerSettingsProvider.notifier).usesSystemVolume) {
      // At full, or past it when boosted from Chudder's own slider.
      _player?.setVolume(volume > 100 ? volume : 100);
      return;
    }
    // Nothing to send to a cast device whose volume can't be set. The player
    // here is always told: the next track may well go by it.
    if (isCasting && !volumeCanBeSet) return;
    // Set from the app while casting (the mute button, a slider): the volume
    // keys carry on from here, not from where they last left it.
    if (isCasting) {
      _remoteVolumeSetAt = clock.now();
      _remoteVolumeLevel = volume.round().clamp(0, 100);
      _syncAndroidPlaybackInfo();
    }
    return _player?.setVolume(volume);
  }

  @override
  Future<void> seek(Duration position) {
    // A seek moves on from the load; see [reloadPosition].
    _loadedAt = null;
    // In a group a seek is the group's, whoever makes it: the double tap,
    // the skip keys, a chapter, the notification's scrubber all came
    // straight here and moved this player alone. It stalled on the new
    // position, told the group it was buffering, and everyone was paused -
    // at the old position, to which this player was then taken back.
    if (_groupOwnsTransport) {
      return _playerNotifier.userSeek(position);
    }
    _player?.seek(position);
    if (_player?.lastState.playing == false) {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: position));
      // Paused, the position stream has nothing to report, so the server
      // (and another app controlling this one) kept the old spot until play.
      final model = ref.read(playBackModel);
      if (model != null && !remoteReportsProgress) unawaited(_updatePositionWithRetry(model, position, false));
    }
    return super.seek(position);
  }

  /// A seek that is one of a quick run (see [BasePlayer.scrubTo]). In a
  /// group it is an ordinary, exact seek of the group's: every member has to
  /// land on the same frame.
  Future<void> scrubTo(Duration position) {
    _loadedAt = null;
    if (_groupOwnsTransport) return _playerNotifier.userSeek(position);
    final player = _player;
    if (player == null) return seek(position);
    unawaited(player.scrubTo(position));
    if (player.lastState.playing == false) {
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: position));
    }
    return super.seek(position);
  }

  /// Whether each seek of a quick run can go at once (see
  /// [BasePlayer.pacesScrubs]). Not in a group, where each is everybody's.
  bool get pacesScrubs => !_groupOwnsTransport && (_player?.pacesScrubs ?? false);

  /// Where a run of quick seeks is heading, while one is going on.
  Duration? get scrubTarget => _player?.scrubTarget;

  /// Where a run of quick seeks is heading, or where the film is: what the
  /// next skip counts from.
  Duration get seekBase => scrubTarget ?? _player?.lastState.position ?? Duration.zero;

  @override
  Future<void> setSpeed(double speed) {
    _player?.setSpeed(speed);
    return super.setSpeed(speed);
  }

  //Native player calls
  @override
  Future<void> loadNextVideo() async {
    final nextVideo = ref.read(playBackModel.select((value) => value?.nextVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    _log.info(
        'next asked: ${nextVideo == null ? 'nothing follows' : nextVideo.name}${buffering ? ', refused while buffering' : ''}');
    if (nextVideo != null && !buffering) ref.read(playbackModelHelper).loadNewVideo(nextVideo);
  }

  @override
  Future<void> onNextUpCountdownDone() async {
    // To a group the card is an offer only, as in the app's own player: the
    // group goes on at the end of the file.
    if (ref.read(isSyncPlayActiveProvider)) return;
    if (!await ref.read(autoAdvanceGateProvider).mayGoOn()) return;
    final nextVideo = ref.read(playBackModel)?.nextVideo;
    if (nextVideo != null) await ref.read(playbackModelHelper).loadNewVideo(nextVideo, finishedCurrent: true);
  }

  @override
  Future<void> loadPreviousVideo() async {
    final previousVideo = ref.read(playBackModel.select((value) => value?.previousVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    _log.info(
        'previous asked: ${previousVideo == null ? 'nothing before this' : previousVideo.name}${buffering ? ', refused while buffering' : ''}');
    if (previousVideo != null && !buffering) ref.read(playbackModelHelper).loadNewVideo(previousVideo);
  }

  @override
  void onStop() => stop();

  @override
  void swapAudioTrack(int value) async {
    final audio = audioTrackWithIndex(ref.read, value);
    if (audio != null) await selectAudioTrack(ref.read, audio);
  }

  @override
  void swapSubtitleTrack(int value) async {
    final subtitle = subtitleTrackWithIndex(ref.read, value);
    if (subtitle != null) await selectSubtitleTrack(ref.read, subtitle);
  }

  @override
  Future<void> loadProgram(GuideChannel selection) async {
    final channelId = selection.channelId;
    final model = await ref.read(liveTvProvider.notifier).fetchDashboard();
    final channel = model.channels.firstWhereOrNull((c) => c.id == channelId);
    if (channel != null) {
      await ref.read(playbackModelHelper).loadTVChannel(channel);
    }
  }

  @override
  Future<List<GuideProgram>> fetchProgramsForChannel(String channelId) async {
    final channel =
        (await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: channelId)).body as ChannelModel;

    final programs = await ref.read(liveTvProvider.notifier).fetchProgramsForChannel(channel);

    final context = ref.read(localizationContextProvider);

    return programs
        .map((p) => GuideProgram(
              id: p.id,
              channelId: channelId,
              name: p.name,
              startMs: p.startDate.millisecondsSinceEpoch,
              endMs: p.endDate.millisecondsSinceEpoch,
              primaryPoster: p.images?.primary?.path,
              overview: p.overview == null ? null : OverviewReading.plain(p.overview!),
              subTitle: context != null ? p.subLabel(context.localized) : null,
            ))
        .toList();
  }

  // SyncPlay-aware user actions from native player
  @override
  void onUserPlay() {
    _playerNotifier.userPlay();
  }

  @override
  void onUserPause() {
    _playerNotifier.userPause();
  }

  @override
  void onUserSeek(int positionMs) {
    _playerNotifier.userSeek(Duration(milliseconds: positionMs));
  }

  /// Whether there is a picture here to save: a cast device has it, and a
  /// browser has no folder to put it in.
  bool get canTakeScreenshot => !kIsWeb && !isCasting;

  Future<Uint8List?> takeScreenshot({bool subtitles = true}) {
    final player = _player;

    if (player == null) {
      return Future.value(null);
    }

    return subtitles ? player.takeScreenshot() : player.takeScreenshotWithoutSubtitles();
  }
}

/// The system's side of making this app the one its media keys, headset
/// buttons and media flyout talk to - what a press of play after a pause
/// does, and every other start with it (see
/// [MediaControlsWrapper._playbackBecameActive]).
abstract class SystemMediaKeys {
  /// Takes the keys from whatever played meanwhile. Without [audioFocus] -
  /// a cast, with nothing playing on this device - the other app's sound is
  /// left alone.
  Future<void> take({required bool audioFocus});

  /// Gives them up: playback here has stopped.
  Future<void> release();
}

/// Android: audio focus, which pauses the other app and moves the headset
/// buttons here. Windows: our media session made afresh, which Windows takes
/// as the latest player. Elsewhere the session audio_service keeps does it.
class _PlatformMediaKeys implements SystemMediaKeys {
  _PlatformMediaKeys(this._wrapper);

  final MediaControlsWrapper _wrapper;

  @override
  Future<void> take({required bool audioFocus}) async {
    final controls = _wrapper._windowsControls;
    await Future.wait([
      if (audioFocus) _wrapper._takeAudioFocus(),
      if (controls != null) _wrapper._reclaimWindowsMediaKeys(controls),
    ]);
  }

  @override
  Future<void> release() async {
    _wrapper.smtc?.disableSmtc();
    await _wrapper._releaseAudioFocus();
  }
}

/// What the system's media controls talk to. The transport commands go
/// through [VideoPlayerNotifier.mediaCommand], as the media keys the app
/// takes itself do, so each means the same both ways and is logged; a pause -
/// or a headset's play/pause - first passes [MediaControlsWrapper.startingGrace].
/// Everything else goes straight to the wrapper.
///
/// The transport overrides do not call through to the wrapper: the command
/// does that itself, once, as each command asks.
@visibleForTesting
class OutsideControls extends CompositeAudioHandler {
  OutsideControls(this._wrapper) : super(_wrapper);

  final MediaControlsWrapper _wrapper;

  Future<void> _command(MediaCommand command) =>
      _wrapper._playerNotifier.mediaCommand(command, MediaCommandSource.mediaSession);

  @override
  // ignore: must_call_super
  Future<void> play() async {
    if (!_wrapper.holdsOutsidePlay('play')) await _command(MediaCommand.play);
  }

  @override
  // ignore: must_call_super
  Future<void> pause() async {
    // A play held back is taken back by a pause.
    _wrapper._playHeldAt = null;
    if (!_wrapper.holdsOutsidePause('pause')) await _command(MediaCommand.pause);
  }

  /// A headset's button, and the media keys the app did not take itself.
  /// The session hands play, pause and play/pause over alike as the one
  /// button, so all of them toggle here.
  @override
  // ignore: must_call_super
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.media:
        if (_wrapper.holdsOutsidePause('headset button') || _wrapper.holdsOutsidePlay('media button')) return;
        await _command(MediaCommand.playPause);
      case MediaButton.next:
        await _command(MediaCommand.next);
      case MediaButton.previous:
        await _command(MediaCommand.previous);
    }
  }

  @override
  // ignore: must_call_super
  Future<void> stop() => _command(MediaCommand.stop);

  @override
  // ignore: must_call_super
  Future<void> skipToNext() => _command(MediaCommand.next);

  @override
  // ignore: must_call_super
  Future<void> skipToPrevious() => _command(MediaCommand.previous);

  @override
  // ignore: must_call_super
  Future<void> fastForward() => _command(MediaCommand.fastForward);

  @override
  // ignore: must_call_super
  Future<void> rewind() => _command(MediaCommand.rewind);

  /// The volume of a Linux desktop's media controls, 0 to 1: set when there is
  /// a value, and answered with what it is then. Theirs has nothing over 1.
  @override
  // ignore: must_call_super
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name != 'dbusVolume') return _wrapper.customAction(name, extras);
    final value = extras?['value'];
    if (value is double) {
      _wrapper.ref.read(videoPlayerSettingsProvider.notifier).setVolume(value.clamp(0.0, 1.0).toDouble() * 100);
    }
    return (_wrapper.ref.read(videoPlayerSettingsProvider).internalVolume / 100).clamp(0.0, 1.0).toDouble();
  }

  /// As picked in the app, within the same bounds. Not in the wrapper's own,
  /// which SyncPlay's small corrections go through as well.
  @override
  // ignore: must_call_super
  Future<void> setSpeed(double speed) async {
    if (!_wrapper.playbackRateSupported) return;
    _wrapper.ref.read(videoPlayerSettingsProvider.notifier).setSpeed(speed.clamp(0.25, 3.0).toDouble());
  }
}
