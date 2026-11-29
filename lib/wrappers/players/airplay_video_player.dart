import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'package:logging/logging.dart';
import 'package:video_player/video_player.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/screens/video_player/components/casting_placeholder.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.airplay');

/// A [BasePlayer] that plays through `AVPlayer` (via the `video_player` plugin)
/// so iOS/macOS can route **video** out over AirPlay — the one API that does
/// AirPlay video. mpv/media-kit cannot AirPlay, so this is swapped in for the
/// AirPlay session exactly like the Chromecast/DLNA remote players.
///
/// Crucially, playback is *local* here: the phone's `AVPlayer` fetches the HLS
/// transcode and decodes/presents it; when the user selects an AirPlay route
/// (system picker / Control Center), `AVPlayer`'s external playback hands video
/// to the Apple TV automatically. So the device does the fetch (like DLNA's
/// proxy model) and the phone stays the Jellyfin session owner.
///
/// LIMITATIONS (see docs/CASTING.md):
/// - Needs a route selected by the user via the system AirPlay UI — there's no
///   public API to open it programmatically, so this player is started first
///   (swapping out mpv) and the route is chosen separately.
/// - Audio/subtitle *track switching* mid-play requires a fresh transcode URL
///   and is not wired (v1). The track baked into the transcode is what plays.
/// - No screenshots; playback rate works via AVPlayer but is ignored by some
///   AirPlay receivers.
/// Builds the AirPlay HLS transcode URL for the current item, optionally with a
/// specific audio/subtitle track (for switching mid-play).
typedef AirPlayStreamBuilder = Future<String?> Function({int? audioStreamIndex, int? subtitleStreamIndex});

class AirPlayVideoPlayer extends BasePlayer implements RemotePlayer {
  AirPlayVideoPlayer._(this._streamBuilder, this._image, this._onSessionEnded);

  /// Called when the AirPlay session ends out from under us — the stream errored
  /// or the route dropped (Apple TV turned off / deselected). Lets the app
  /// restore local playback instead of looking stuck on the casting placeholder.
  /// Fired at most once.
  final VoidCallback? _onSessionEnded;
  bool _sessionEnded = false;

  /// Builds the AirPlay-specific HLS transcode URL (with [airplayProfile]) for
  /// the *current* item, on demand at load time. We ignore the app's mpv URL and
  /// always play this. Lazy (not baked at connect) so connect-before-play and
  /// item switching work — uniform with the Chromecast/DLNA paths.
  final AirPlayStreamBuilder _streamBuilder;

  /// Item backdrop/poster shown behind the casting placeholder (matching the
  /// Chromecast/DLNA look) — the video plays on the Apple TV, not here.
  final ImageProvider? _image;

  // Selected tracks; switching one rebuilds the transcode and reloads.
  int? _audioStreamIndex;
  int? _subtitleStreamIndex;

  VideoPlayerController? _controller;
  final StreamController<PlayerState> _stateController = StreamController.broadcast();

  @override
  String get deviceName => 'AirPlay';

  // The phone's AVPlayer pulls the transcode; Jellyfin sees a stream being
  // fetched, not a separate receiver session, so the phone keeps reporting
  // progress (watched-state) — same as DLNA.
  @override
  bool get reportsOwnProgress => false;

  @override
  int? get remoteVolumeLevel => null;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => unknownVolumeControl;

  // Always the HLS transcode AVPlayer is fed.
  @override
  bool? get transcoding => true;

  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  static Future<AirPlayVideoPlayer> connect({
    required AirPlayStreamBuilder streamBuilder,
    ImageProvider? image,
    VoidCallback? onSessionEnded,
    int? initialAudioStreamIndex,
    int? initialSubtitleStreamIndex,
  }) async {
    _log.info('Preparing AirPlay (AVPlayer) session');
    return AirPlayVideoPlayer._(streamBuilder, image, onSessionEnded)
      // Start with the client's current track selection so the cast matches
      // what was playing locally (the HLS transcode bakes them in).
      .._audioStreamIndex = initialAudioStreamIndex
      .._subtitleStreamIndex = initialSubtitleStreamIndex;
  }

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async {}

  @override
  Future<void> open(BuildContext context) async {}

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    _log.info('loadVideo via AVPlayer (start ${startPosition.inSeconds}s, play=$play)');
    // Tear down the old controller and clear its completion/error BEFORE the
    // (slow) stream resolution below: the old controller's listener would
    // otherwise keep re-emitting the finished item's state during the await.
    await _disposeController();
    lastState = lastState.update(
        buffering: true, playing: play, position: startPosition, completed: false, error: false);
    _stateController.add(lastState);
    // Resolve the current item's HLS transcode now (lazy — supports
    // connect-before-play and switching items while connected), with the
    // currently-selected audio/subtitle tracks baked in.
    final streamUrl = await _streamBuilder(
      audioStreamIndex: _audioStreamIndex,
      subtitleStreamIndex: _subtitleStreamIndex,
    );
    if (streamUrl == null) {
      _log.warning('No AirPlay stream available for the current item; nothing to load.');
      lastState = lastState.update(buffering: false, playing: false, error: true);
      _stateController.add(lastState);
      return;
    }

    final controller = VideoPlayerController.networkUrl(Uri.parse(streamUrl));
    _controller = controller;
    controller.addListener(_onTick);
    try {
      await controller.initialize();
    } catch (error, stack) {
      // Surface a non-buffering state, then rethrow so the connect path's
      // try/catch (cast_provider.connect) handles the initial-load failure
      // cleanly — swallowing it here would hang the UI on the placeholder, and
      // tearing the session down mid-connect races that connect flow.
      _log.warning('AVPlayer failed to initialize the AirPlay stream', error, stack);
      await _disposeController();
      lastState = lastState.update(buffering: false, playing: false, error: true);
      _stateController.add(lastState);
      rethrow;
    }

    if (startPosition > Duration.zero) await controller.seekTo(startPosition);
    if (play) await controller.play();

    lastState = lastState.update(
      buffering: false,
      playing: controller.value.isPlaying,
      position: controller.value.position,
      duration: controller.value.duration,
    );
    _stateController.add(lastState);
  }

  void _onTick() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final value = controller.value;
    // AVPlayer surfaces a dropped route / failed stream as a player error; treat
    // it as the session ending so the app restores local playback rather than
    // sitting on the placeholder forever.
    if (value.hasError) {
      _log.warning('AVPlayer reported an error: ${value.errorDescription}');
      _signalEnded('player error');
      return;
    }
    lastState = lastState.update(
      playing: value.isPlaying,
      buffering: value.isBuffering,
      position: value.position,
      duration: value.duration,
      completed: value.duration > Duration.zero && value.position >= value.duration,
    );
    _stateController.add(lastState);
  }

  @override
  Future<void> play() async => _controller?.play();

  @override
  Future<void> pause() async => _controller?.pause();

  @override
  Future<void> playOrPause() async => lastState.playing ? pause() : play();

  @override
  Future<void> seek(Duration position) async => _controller?.seekTo(position);

  // BasePlayer volume is a 0–100 scale (see PlayerState); AVPlayer wants 0–1.
  @override
  Future<void> setVolume(double volume) async => _controller?.setVolume((volume / 100).clamp(0.0, 1.0));

  @override
  Future<void> setSpeed(double speed) async => _controller?.setPlaybackSpeed(speed);

  @override
  Future<void> loop(bool loop) async => _controller?.setLooping(loop);

  @override
  Future<void> stop() async {
    await _controller?.pause();
    await _controller?.seekTo(Duration.zero);
  }

  // Switching a track rebuilds the HLS transcode with the new track baked in
  // and reloads at the current position (null = "apply defaults" during load,
  // which the initial transcode already covers — no reload).
  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _audioStreamIndex ?? -1;
    _audioStreamIndex = model.index;
    await _reload();
    return model.index;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _subtitleStreamIndex ?? -1;
    _subtitleStreamIndex = model.index;
    await _reload();
    return model.index;
  }

  /// Points the per-item track overrides at the item about to be loaded —
  /// called right before [loadVideo] when the app switches items mid-cast, so
  /// the previous item's stream indexes (which may not exist, or mean a
  /// different track, on the new media source) aren't baked into its stream.
  void syncTrackSelection({int? audioStreamIndex, int? subtitleStreamIndex}) {
    _audioStreamIndex = audioStreamIndex;
    _subtitleStreamIndex = subtitleStreamIndex;
  }

  /// Rebuilds the stream (with the current track selection) and resumes at the
  /// current position.
  Future<void> _reload() async => loadVideo('', lastState.playing, startPosition: lastState.position);

  @override
  Future<Uint8List?> takeScreenshot() async => null;

  @override
  Widget? subtitles(bool showOverlay, {GlobalKey? controlsKey}) => null;

  // The video plays on the Apple TV (AVPlayer external playback), so we show
  // the same backdrop placeholder as the other cast targets rather than the
  // local AVPlayer texture.
  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) => CastingPlaceholder(key: key, deviceName: deviceName, image: _image);

  /// Fires [_onSessionEnded] once so the app can restore local playback.
  void _signalEnded(String why) {
    if (_sessionEnded) return;
    _sessionEnded = true;
    _log.info('AirPlay session ended ($why)');
    _onSessionEnded?.call();
  }

  Future<void> _disposeController() async {
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onTick);
      await controller.dispose();
    }
  }

  // The AVPlayer lives in this app; there is nothing to leave playing.
  @override
  bool get canLeavePlaying => false;

  @override
  Future<void> leave() => dispose();

  @override
  Future<void> dispose() async {
    await _disposeController();
    if (!_stateController.isClosed) await _stateController.close();
  }
}
