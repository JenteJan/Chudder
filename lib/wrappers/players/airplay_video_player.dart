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
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _log = Logger('Cast.airplay');

/// A [BasePlayer] that plays through `AVPlayer` ([AirPlayOutput]), the one API
/// that sends **video** out over AirPlay. mpv cannot, so this takes its place
/// for the session, like the Chromecast and DLNA players do.
///
/// The `AVPlayer` lives in this app: it is given an HLS stream, and the system
/// picker then hands the picture to a television. So this app stays the owner
/// of the Jellyfin session.
///
/// Nothing is played until a television has the picture: the film would
/// otherwise sound from this device behind the list of televisions. Closing that list without a choice, or
/// losing the television, ends the session.
///
/// A stream the television refuses, or never starts, is followed by one the
/// server changes more of (see [RemoteStreamLadder]).
///
/// Another audio or subtitle track is a new stream, loaded where the last one
/// was. There are no screenshots, and some televisions ignore the speed.
class AirPlayVideoPlayer extends BasePlayer implements RemotePlayer {
  AirPlayVideoPlayer._(this._output, this._streamBuilder, this._ladder, this._image, this._onSessionEnded) {
    _output.state.addListener(_onState);
    _pickerSub = _output.pickerClosed.listen((_) => _onPickerClosed());
  }

  /// How long a television gets to take the picture after the picker closes,
  /// or to come back after it was lost.
  @visibleForTesting
  static const televisionGrace = Duration(seconds: 4);

  /// How long a stream gets to start on the television before the next is
  /// tried. One that plays took ten seconds.
  @visibleForTesting
  static const startGrace = Duration(seconds: 30);

  final AirPlayOutput _output;
  late final StreamSubscription<void> _pickerSub;

  /// Called when the AirPlay session ends out from under us — the stream errored
  /// or the route dropped (television turned off / deselected). Lets the app
  /// restore local playback instead of looking stuck on the casting placeholder.
  /// Fired at most once.
  final VoidCallback? _onSessionEnded;
  bool _sessionEnded = false;

  /// Builds the stream for the *current* item, on demand at load time. We
  /// ignore the app's mpv URL and always play this. Lazy (not baked at connect)
  /// so connect-before-play and item switching work — uniform with the
  /// Chromecast/DLNA paths.
  final RemoteStreamBuilder _streamBuilder;
  final RemoteStreamLadder _ladder;

  /// Item backdrop/poster shown behind the casting placeholder (matching the
  /// Chromecast/DLNA look) — the video plays on the television, not here.
  final ImageProvider? _image;

  // Selected tracks; switching one rebuilds the transcode and reloads.
  int? _audioStreamIndex;
  int? _subtitleStreamIndex;

  /// The quality picked; null for the best there is.
  int? _maxBitrate;

  bool _loaded = false;
  bool _looping = false;

  /// Counts the loads: a newer one leaves an older with nothing to do.
  int _loads = 0;
  Duration _startPosition = Duration.zero;

  /// The stream loaded last runs, so what goes wrong after it is not its form.
  bool _started = false;
  Timer? _startTimer;
  bool _subtitlePicked = false;

  /// Whether this is to play as soon as a television has the picture.
  bool _wantsPlaying = false;
  bool _wasOnTelevision = false;
  Timer? _televisionTimer;

  /// Set while the television is still to be chosen (see [takeTelevision]).
  Completer<void>? _choosing;

  /// What [takeTelevision] loaded is still what is to be played.
  bool _prepared = false;

  bool get _televisionReady => _output.state.value.onTelevision;

  final StreamController<PlayerState> _stateController = StreamController.broadcast();

  @override
  String get deviceName => 'AirPlay';

  // This app's AVPlayer is given the stream; Jellyfin sees a stream being
  // fetched, not a separate receiver session, so the app keeps reporting
  // progress (watched-state) — same as DLNA.
  @override
  bool get reportsOwnProgress => false;

  @override
  int? get remoteVolumeLevel => null;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => unknownVolumeControl;

  // A playlist of the server's making, also where it keeps the picture.
  @override
  bool? get transcoding => true;

  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  static Future<AirPlayVideoPlayer> connect({
    required RemoteStreamBuilder streamBuilder,
    RemoteStreamLadder? ladder,
    ImageProvider? image,
    VoidCallback? onSessionEnded,
    int? initialAudioStreamIndex,
    int? initialSubtitleStreamIndex,
    int? initialMaxBitrate,
    AirPlayOutput? output,
  }) async {
    _log.info('Preparing AirPlay (AVPlayer) session');
    return AirPlayVideoPlayer._(
        output ?? AirPlayOutput(), streamBuilder, ladder ?? RemoteStreamLadder(), image, onSessionEnded)
      // Start with the client's current track selection so the cast matches
      // what was playing locally (the stream is made for them).
      .._audioStreamIndex = initialAudioStreamIndex
      .._subtitleStreamIndex = initialSubtitleStreamIndex
      .._maxBitrate = initialMaxBitrate;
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
    final load = ++_loads;
    _startTimer?.cancel();
    _started = false;
    _startPosition = startPosition;
    _wantsPlaying = play;
    lastState = lastState.update(
      buffering: true,
      playing: play,
      position: startPosition,
      completed: false,
      error: false,
    );
    _stateController.add(lastState);
    // Resolve the current item's stream now (lazy — supports
    // connect-before-play and switching items while connected), with the
    // currently-selected audio/subtitle tracks.
    final stream = await _ladder.open((step) => _streamBuilder(
          audioStreamIndex: _audioStreamIndex,
          subtitleStreamIndex: _subtitleStreamIndex,
          maxBitrate: _maxBitrate,
          step: step,
          subtitlePicked: _subtitlePicked,
        ));
    if (load != _loads) return;
    if (stream == null) {
      _log.warning('No AirPlay stream available for the current item; nothing to load.');
      lastState = lastState.update(buffering: false, playing: false, error: true);
      _stateController.add(lastState);
      return;
    }

    _subtitleStreamIndex = stream.subtitleStreamIndex ?? _subtitleStreamIndex;
    try {
      await _output.load(stream.url, start: startPosition, subtitle: stream.playlistSubtitle);
    } catch (error, stack) {
      if (load != _loads) return;
      if (_ladder.onceMore(StreamFailure.refused) || _ladder.failed(StreamFailure.refused)) {
        _log.warning('AVPlayer does not play ${stream.format} (${stream.step.name}): $error');
        return loadVideo(url, _wantsPlaying, startPosition: startPosition);
      }
      // Surface a non-buffering state, then rethrow so the connect path's
      // try/catch (cast_provider.connect) handles the initial-load failure
      // cleanly; tearing the session down mid-connect races that connect flow.
      _log.warning('AVPlayer failed to load the AirPlay stream', error, stack);
      lastState = lastState.update(buffering: false, playing: false, error: true);
      _stateController.add(lastState);
      rethrow;
    }
    if (load != _loads) return;
    _loaded = true;
    if (_wantsPlaying && _televisionReady) await _output.play();
    _onState();
  }

  /// Opens the system picker for the television.
  Future<void> chooseTelevision() => _output.present();

  /// Loads the film paused at [start], opens the system picker and completes
  /// once a television has the picture. The picker may be closed and opened
  /// again ([chooseTelevision]) meanwhile; [dispose] gives up.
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

  /// The stream was refused or does not start: the next one, where the film
  /// was to start. False when there is none, or this one did play.
  bool _changeStream(String why, StreamFailure cause) {
    final tried = _ladder.current;
    if (_started) return false;
    final again = _ladder.onceMore(cause);
    if (!again && !_ladder.failed(cause)) return false;
    _log.warning(
      'No picture from ${tried?.format} (${tried?.step.name}): $why - '
      '${again ? 'once more' : 'having the server change more of it'}',
    );
    unawaited(loadVideo('', _wantsPlaying, startPosition: _startPosition).catchError((Object error) {
      _doneChoosing(error);
      _signalEnded('no stream that plays');
    }));
    return true;
  }

  /// Whether the stream runs, and what is to happen if it does not.
  void _watchStart(AirPlayOutputState state) {
    if (_started || !state.onTelevision || !_wantsPlaying) {
      _startTimer?.cancel();
      _startTimer = null;
      return;
    }
    if (state.ready && state.playing && state.position - _startPosition > const Duration(seconds: 3)) {
      _started = true;
      _startTimer?.cancel();
      _startTimer = null;
      _ladder.played();
      return;
    }
    if (_startTimer?.isActive ?? false) return;
    _startTimer = Timer(startGrace, () {
      if (!_sessionEnded) _changeStream('not started after ${startGrace.inSeconds}s', StreamFailure.slow);
    });
  }

  void _onState() {
    if (!_loaded || _sessionEnded) return;
    final state = _output.state.value;
    if (state.error case final error? when _changeStream(error, StreamFailure.refused)) return;
    _watchStart(state);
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
    if (state.onTelevision) {
      _televisionTimer?.cancel();
      if (!_wasOnTelevision) {
        _wasOnTelevision = true;
        _log.info('A television has the picture');
        _doneChoosing();
        if (_wantsPlaying) unawaited(_output.play());
      }
    } else if (_wasOnTelevision && state.ready) {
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
  Future<void> seek(Duration position) {
    if (!_started) _startPosition = position;
    return _output.seek(position);
  }

  // BasePlayer volume is a 0–100 scale (see PlayerState); AVPlayer wants 0–1.
  @override
  Future<void> setVolume(double volume) => _output.setVolume((volume / 100).clamp(0.0, 1.0));

  @override
  bool get canTurnAudioOff => false;

  @override
  void subtitlesRelisted({int? from, int? to}) {
    if (from != null && to != null && _subtitleStreamIndex == from) _subtitleStreamIndex = to;
  }

  @override
  Future<void> setSpeed(double speed) => _output.setSpeed(speed);

  @override
  Future<void> loop(bool loop) async => _looping = loop;

  @override
  Future<void> stop() async {
    await pause();
    await _output.seek(Duration.zero);
  }

  // Switching a track makes a stream with it and loads that at the current
  // position (null = "apply defaults" during load, which the first stream
  // already covers — no reload).
  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _audioStreamIndex ?? -1;
    if (model.index == _audioStreamIndex) return model.index;
    _audioStreamIndex = model.index;
    await _reload();
    return model.index;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (model == null) return _subtitleStreamIndex ?? -1;
    if (model.index == _subtitleStreamIndex) return model.index;
    _subtitleStreamIndex = model.index;
    _subtitlePicked = true;
    await _reload();
    return _subtitleStreamIndex ?? model.index;
  }

  /// Caps the stream, from the quality picker; null lifts it.
  Future<void> setMaxBitrate(int? maxBitrate) async {
    if (_maxBitrate == maxBitrate) return;
    _maxBitrate = maxBitrate;
    await _reload();
  }

  /// Points the per-item track overrides at the item about to be loaded —
  /// called right before [loadVideo] when the app switches items mid-cast, so
  /// the previous item's stream indexes (which may not exist, or mean a
  /// different track, on the new media source) aren't baked into its stream.
  void syncTrackSelection({int? audioStreamIndex, int? subtitleStreamIndex, int? maxBitrate}) {
    _ladder.newItem();
    _maxBitrate = maxBitrate;
    _subtitlePicked = false;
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
    _loads++;
    _doneChoosing(StateError('No television was chosen'));
    _televisionTimer?.cancel();
    _startTimer?.cancel();
    _output.state.removeListener(_onState);
    final picker = _pickerSub.cancel();
    await _output.dispose();
    await picker;
    if (!_stateController.isClosed) await _stateController.close();
    await _ladder.conversions?.over(close: true);
  }
}
