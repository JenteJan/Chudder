import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:logging/logging.dart';

import 'package:chudder/wrappers/players/cast/airplay_receiver.dart';

final _log = Logger('Cast.airplay');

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
    this.onTelevision = false,
    this.error,
  });

  final bool ready;
  final bool playing;

  /// Playing, but out of data for now.
  final bool waiting;
  final bool completed;
  final Duration position;
  final Duration duration;

  /// Whether a television shows the picture.
  final bool onTelevision;
  final String? error;
}

/// An `AVPlayer` that can be sent to a television over AirPlay.
abstract class AirPlayOutput {
  factory AirPlayOutput() = NativeAirPlayOutput;

  ValueListenable<AirPlayOutputState> get state;

  /// The system picker was closed, with or without a television chosen.
  Stream<void> get pickerClosed;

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

/// Whether an AirPlay session is on. iOS has one audio session for the whole
/// app, and the television is chosen for it: the player for this device, which
/// is paused for the cast, is not to switch it off meanwhile.
bool get airPlayHoldsAudio => NativeAirPlayOutput._holder != null;

/// The player in `darwin/AirPlayController.swift`, for iOS and macOS.
class NativeAirPlayOutput implements AirPlayOutput {
  NativeAirPlayOutput() {
    _channel.setMethodCallHandler(_onCall);
  }

  /// The one that loaded something and was not disposed of.
  static NativeAirPlayOutput? _holder;

  final ValueNotifier<AirPlayOutputState> _state = ValueNotifier(const AirPlayOutputState());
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
  Future<void> load(String url, {Duration start = Duration.zero, int? subtitle}) async {
    if (!_disposed) _holder = this;
    final subtitles =
        await _channel.invokeMethod<int>('load', {'url': url, 'position': start.inMilliseconds, 'subtitle': subtitle});
    if (subtitle != null) _log.info('Subtitle ${subtitle + 1} of the ${subtitles ?? 0} in the playlist');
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
    try {
      await _channel.invokeMethod<void>('stop');
    } finally {
      if (_holder == this) _holder = null;
    }
    await _pickerClosed.close();
  }
}
