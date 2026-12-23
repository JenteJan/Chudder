import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:video_player/video_player.dart';

import 'package:chudder/wrappers/players/cast/airplay_receiver.dart';

/// What the `AVPlayer` behind an AirPlay session says of itself.
@immutable
class AirPlayOutputState {
  const AirPlayOutputState({
    this.ready = false,
    this.playing = false,
    this.waiting = false,
    this.completed = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.onTelevision,
    this.error,
  });

  final bool ready;
  final bool playing;

  /// Playing, but out of data for now.
  final bool waiting;
  final bool completed;
  final Duration position;
  final Duration duration;

  /// Whether a television shows the picture; null where the player does not
  /// tell (iOS, through the `video_player` plugin).
  final bool? onTelevision;
  final String? error;
}

/// An `AVPlayer` that can be sent to a television over AirPlay.
abstract class AirPlayOutput {
  /// macOS needs a player of our own: the system picker moves only the player
  /// it is bound to. On iOS the app's audio session carries any player along.
  factory AirPlayOutput() => Platform.isMacOS ? MacAirPlayOutput() : PluginAirPlayOutput();

  ValueListenable<AirPlayOutputState> get state;

  /// The system picker was closed, with or without a television chosen.
  Stream<void> get pickerClosed;

  /// Whether a subtitle in the playlist can be turned on from here. Without
  /// that `AVPlayer` picks one, or none, by the language of the device.
  bool get choosesSubtitle;

  /// Loads [url], paused at [start]; [state] is about this one from then on.
  /// [subtitle] is the one of the playlist's to show, counted from 0.
  Future<void> load(String url, {Duration start = Duration.zero, int? subtitle});

  /// Opens the system picker.
  Future<void> present();

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);

  /// [volume] from 0 to 1.
  Future<void> setVolume(double volume);
  Future<void> setSpeed(double speed);

  /// Ends the session and lets the television go.
  Future<void> dispose();
}

const _channel = MethodChannel('uk.jentejan.chudder/airplay');

/// What is on the network now that shows pictures over AirPlay. Takes a
/// second: nothing says that the last one has answered.
Future<List<AirPlayReceiver>> findAirPlayReceivers() async {
  final found = await _channel.invokeListMethod<Map<Object?, Object?>>('receivers') ?? const [];
  return [for (final txt in found) ?AirPlayReceiver.fromTxt(txt.cast<String, String>())];
}

/// The player in `macos/Runner/AirPlayRouteView.swift`.
class MacAirPlayOutput implements AirPlayOutput {
  MacAirPlayOutput() {
    _channel.setMethodCallHandler(_onCall);
  }

  final ValueNotifier<AirPlayOutputState> _state = ValueNotifier(const AirPlayOutputState(onTelevision: false));
  final StreamController<void> _pickerClosed = StreamController.broadcast();
  bool _disposed = false;

  @override
  ValueListenable<AirPlayOutputState> get state => _state;

  @override
  Stream<void> get pickerClosed => _pickerClosed.stream;

  Future<void> _onCall(MethodCall call) async {
    if (_disposed) return;
    switch (call.method) {
      case 'state':
        final values = (call.arguments as Map).cast<String, Object?>();
        Duration time(String key) => Duration(milliseconds: values[key] as int? ?? 0);
        _state.value = AirPlayOutputState(
          ready: values['ready'] == true,
          playing: values['playing'] == true,
          waiting: values['waiting'] == true,
          completed: values['completed'] == true,
          position: time('position'),
          duration: time('duration'),
          onTelevision: values['external'] == true,
          error: values['error'] as String?,
        );
      case 'pickerClosed':
        _pickerClosed.add(null);
    }
  }

  @override
  bool get choosesSubtitle => true;

  @override
  Future<void> load(String url, {Duration start = Duration.zero, int? subtitle}) async {
    await _channel.invokeMethod<void>('load', {'url': url, 'position': start.inMilliseconds, 'subtitle': subtitle});
    // What was said of the last stream, an error above all, is not this one's.
    _state.value = AirPlayOutputState(onTelevision: _state.value.onTelevision, position: start);
  }

  @override
  Future<void> present() => _channel.invokeMethod<void>('present');

  @override
  Future<void> play() => _channel.invokeMethod<void>('play');

  @override
  Future<void> pause() => _channel.invokeMethod<void>('pause');

  @override
  Future<void> seek(Duration position) => _channel.invokeMethod<void>('seek', {'position': position.inMilliseconds});

  @override
  Future<void> setVolume(double volume) => _channel.invokeMethod<void>('volume', {'volume': volume});

  @override
  Future<void> setSpeed(double speed) => _channel.invokeMethod<void>('speed', {'speed': speed});

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _channel.invokeMethod<void>('stop');
    await _pickerClosed.close();
  }
}

/// iOS: the `video_player` plugin's `AVPlayer`, which follows the route of the
/// app's audio session.
class PluginAirPlayOutput implements AirPlayOutput {
  final ValueNotifier<AirPlayOutputState> _state = ValueNotifier(const AirPlayOutputState());
  VideoPlayerController? _controller;

  @override
  ValueListenable<AirPlayOutputState> get state => _state;

  @override
  Stream<void> get pickerClosed => const Stream.empty();

  @override
  bool get choosesSubtitle => false;

  @override
  Future<void> load(String url, {Duration start = Duration.zero, int? subtitle}) async {
    await _disposeController();
    _state.value = AirPlayOutputState(position: start);
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    _controller = controller;
    controller.addListener(_onTick);
    try {
      await controller.initialize();
    } catch (_) {
      await _disposeController();
      rethrow;
    }
    if (start > Duration.zero) await controller.seekTo(start);
  }

  void _onTick() {
    final value = _controller?.value;
    if (value == null || !(value.isInitialized || value.hasError)) return;
    _state.value = AirPlayOutputState(
      ready: value.isInitialized,
      playing: value.isPlaying,
      waiting: value.isBuffering,
      completed: value.duration > Duration.zero && value.position >= value.duration,
      position: value.position,
      duration: value.duration,
      error: value.hasError ? value.errorDescription ?? 'unknown' : null,
    );
  }

  @override
  Future<void> present() => _channel.invokeMethod<void>('present');

  @override
  Future<void> play() async => _controller?.play();

  @override
  Future<void> pause() async => _controller?.pause();

  @override
  Future<void> seek(Duration position) async => _controller?.seekTo(position);

  @override
  Future<void> setVolume(double volume) async => _controller?.setVolume(volume);

  @override
  Future<void> setSpeed(double speed) async => _controller?.setPlaybackSpeed(speed);

  Future<void> _disposeController() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    controller.removeListener(_onTick);
    await controller.dispose();
  }

  @override
  Future<void> dispose() => _disposeController();
}
