import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'package:logging/logging.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/screens/video_player/components/casting_placeholder.dart';
import 'package:chudder/wrappers/players/airplay_output.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.airplay');

/// Builds the AirPlay HLS transcode URL for the current item, optionally with a
/// specific audio/subtitle track (for switching mid-play).
typedef AirPlayStreamBuilder = Future<String?> Function({int? audioStreamIndex, int? subtitleStreamIndex});

/// A [BasePlayer] that plays through `AVPlayer` ([AirPlayOutput]), the one API
/// that sends **video** out over AirPlay. mpv cannot, so this takes its place
/// for the session, like the Chromecast and DLNA players do.
///
/// The `AVPlayer` lives in this app: it is given an HLS stream, and the system
/// picker then hands the picture to a television. So this app stays the owner
/// of the Jellyfin session.
///
/// Where the player tells whether a television has the picture (macOS), nothing
/// is played until one does: the film would otherwise sound from the computer
/// behind the list of televisions. Closing that list without a choice, or
/// losing the television, ends the session.
///
/// Another audio or subtitle track is a new stream, loaded where the last one
/// was. There are no screenshots, and some televisions ignore the speed.
class AirPlayVideoPlayer extends BasePlayer implements RemotePlayer {
  AirPlayVideoPlayer._(this._output, this._streamBuilder, this._image, this._onSessionEnded) {
    _output.state.addListener(_onState);
    _pickerSub = _output.pickerClosed.listen((_) => _onPickerClosed());
  }

  /// How long a television gets to take the picture after the picker closes,
  /// or to come back after it was lost.
  @visibleForTesting
  static const televisionGrace = Duration(seconds: 4);

  final AirPlayOutput _output;
  late final StreamSubscription<void> _pickerSub;

  /// Called when the AirPlay session ends out from under us — the stream errored
  /// or the route dropped (television turned off / deselected). Lets the app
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
  /// Chromecast/DLNA look) — the video plays on the television, not here.
  final ImageProvider? _image;

  // Selected tracks; switching one rebuilds the transcode and reloads.
  int? _audioStreamIndex;
  int? _subtitleStreamIndex;

  bool _loaded = false;
  bool _looping = false;

  /// Whether this is to play as soon as a television has the picture.
  bool _wantsPlaying = false;
  bool _wasOnTelevision = false;
  Timer? _televisionTimer;

  /// Set while the television is still to be chosen (see [takeTelevision]).
  Completer<void>? _choosing;

  /// What [takeTelevision] loaded is still what is to be played.
  bool _prepared = false;

  /// False only where the player tells that no television has the picture.
  bool get _televisionReady => _output.state.value.onTelevision ?? true;

  final StreamController<PlayerState> _stateController = StreamController.broadcast();

  @override
  String get deviceName => 'AirPlay';

  // This app's AVPlayer pulls the transcode; Jellyfin sees a stream being
  // fetched, not a separate receiver session, so the app keeps reporting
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
    AirPlayOutput? output,
  }) async {
    _log.info('Preparing AirPlay (AVPlayer) session');
    return AirPlayVideoPlayer._(output ?? AirPlayOutput(), streamBuilder, image, onSessionEnded)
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
    if (_prepared && _loaded) {
      _prepared = false;
      _wantsPlaying = play;
      if ((_output.state.value.position - startPosition).abs() > const Duration(seconds: 2)) {
        await _output.seek(startPosition);
      }
      if (play && _televisionReady) await _output.play();
      _onState();
      return;
    }
    _log.info('loadVideo via AVPlayer (start ${startPosition.inSeconds}s, play=$play)');
    // What the last item still reports is not this one's, also during the
    // (slow) stream resolution below.
    _loaded = false;
    _wantsPlaying = play;
    lastState = lastState.update(
      buffering: true,
      playing: play,
      position: startPosition,
      completed: false,
      error: false,
    );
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

    try {
      await _output.load(streamUrl, start: startPosition);
    } catch (error, stack) {
      // Surface a non-buffering state, then rethrow so the connect path's
      // try/catch (cast_provider.connect) handles the initial-load failure
      // cleanly; tearing the session down mid-connect races that connect flow.
      _log.warning('AVPlayer failed to load the AirPlay stream', error, stack);
      lastState = lastState.update(buffering: false, playing: false, error: true);
      _stateController.add(lastState);
      rethrow;
    }
    _loaded = true;
    if (_wantsPlaying && _televisionReady) await _output.play();
    _onState();
  }

  /// Opens the system picker for the television.
  Future<void> chooseTelevision() => _output.present();

  /// Loads the film paused at [start], opens the system picker and completes
  /// once a television has the picture. The picker may be closed and opened
  /// again ([chooseTelevision]) meanwhile; [dispose] gives up.
  ///
  /// Only where the player tells about televisions (macOS).
  Future<void> takeTelevision(Duration start) async {
    final choosing = _choosing = Completer<void>();
    // Given up while the stream was still being made.
    unawaited(choosing.future.catchError((_) {}));
    await loadVideo('', false, startPosition: start);
    if (!_loaded && !choosing.isCompleted) throw StateError('No stream for AirPlay');
    if (!choosing.isCompleted) await chooseTelevision();
    await choosing.future;
    _prepared = true;
  }

  void _doneChoosing([Object? error]) {
    final choosing = _choosing;
    _choosing = null;
    if (choosing == null || choosing.isCompleted) return;
    error == null ? choosing.complete() : choosing.completeError(error);
  }

  void _onState() {
    if (!_loaded || _sessionEnded) return;
    final state = _output.state.value;
    if (state.error != null && _choosing != null) {
      _log.warning('AVPlayer reported an error: ${state.error}');
      _doneChoosing(StateError(state.error!));
      return;
    }
    if (state.error != null) {
      _log.warning('AVPlayer reported an error: ${state.error}');
      _signalEnded('player error');
      return;
    }
    if (state.onTelevision == true) {
      _televisionTimer?.cancel();
      if (!_wasOnTelevision) {
        _wasOnTelevision = true;
        _log.info('A television has the picture');
        _doneChoosing();
        if (_wantsPlaying) unawaited(_output.play());
      }
    } else if (state.onTelevision == false && _wasOnTelevision && state.ready) {
      // Not while the next film is still on its way to the television.
      _wasOnTelevision = false;
      _log.info('The television let the picture go');
      unawaited(_output.pause());
      _awaitTelevision();
    }
    if (state.completed && _looping) {
      unawaited(_output.seek(Duration.zero).then((_) => _output.play()));
      return;
    }
    lastState = lastState.update(
      playing: _televisionReady ? state.playing : _wantsPlaying,
      buffering: !state.ready || state.waiting || !_televisionReady,
      position: state.ready ? state.position : null,
      duration: state.duration > Duration.zero ? state.duration : null,
      completed: state.completed,
    );
    _stateController.add(lastState);
  }

  void _onPickerClosed() {
    if (_loaded && !_televisionReady && _choosing == null) _awaitTelevision();
  }

  /// Ends the session unless a television takes the picture in time.
  void _awaitTelevision() {
    _televisionTimer?.cancel();
    _televisionTimer = Timer(televisionGrace, () {
      if (!_televisionReady) _signalEnded('no television has the picture');
    });
  }

  @override
  Future<void> play() async {
    _wantsPlaying = true;
    if (_televisionReady) await _output.play();
  }

  @override
  Future<void> pause() async {
    _wantsPlaying = false;
    await _output.pause();
    _onState();
  }

  @override
  Future<void> playOrPause() async => lastState.playing ? pause() : play();

  @override
  Future<void> seek(Duration position) => _output.seek(position);

  // BasePlayer volume is a 0–100 scale (see PlayerState); AVPlayer wants 0–1.
  @override
  Future<void> setVolume(double volume) => _output.setVolume((volume / 100).clamp(0.0, 1.0));

  @override
  Future<void> setSpeed(double speed) => _output.setSpeed(speed);

  @override
  Future<void> loop(bool loop) async => _looping = loop;

  @override
  Future<void> stop() async {
    await pause();
    await _output.seek(Duration.zero);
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

  // The video plays on the television (AVPlayer external playback), so we show
  // the same backdrop placeholder as the other cast targets.
  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) =>
      CastingPlaceholder(key: key, deviceName: deviceName, image: _image);

  /// Fires [_onSessionEnded] once so the app can restore local playback.
  void _signalEnded(String why) {
    if (_sessionEnded) return;
    _sessionEnded = true;
    _log.info('AirPlay session ended ($why)');
    _onSessionEnded?.call();
  }

  // The AVPlayer lives in this app; there is nothing to leave playing.
  @override
  bool get canLeavePlaying => false;

  @override
  Future<void> leave() => dispose();

  @override
  Future<void> dispose() async {
    _loaded = false;
    _doneChoosing(StateError('No television was chosen'));
    _televisionTimer?.cancel();
    _output.state.removeListener(_onState);
    final picker = _pickerSub.cancel();
    await _output.dispose();
    await picker;
    if (!_stateController.isClosed) await _stateController.close();
  }
}
