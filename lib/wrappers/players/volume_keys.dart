import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A phone's volume keys, taken by the player while an HDR picture is on
/// screen: Android's own volume panel makes such a picture dark for as long as
/// it is up (see VolumeKeys in Kotlin).
abstract final class VolumeKeys {
  static const _channel = MethodChannel('uk.jentejan.chudder/volume_keys');

  /// Takes the keys; [onVolume] hears the volume (0-100) after each press,
  /// also one that changed nothing.
  static void take(ValueChanged<double> onVolume) {
    if (!_here) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'volume') onVolume((call.arguments as num).toDouble());
    });
    _say(true);
  }

  /// Gives them back to Android.
  static void giveBack() {
    if (!_here) return;
    _channel.setMethodCallHandler(null);
    _say(false);
  }

  /// Whether [step] does anything.
  static bool get canStep => _here;

  /// One step of the system's own volume, with its panel. On a television box
  /// whose sound goes out over HDMI Android passes it on to the TV or receiver
  /// (CEC), where the box's settings let it; the app can't see whether they do.
  static void step({required bool up}) {
    if (!_here) return;
    unawaited(_channel.invokeMethod<void>('step', up).catchError((Object _) {}));
  }

  static bool get _here => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void _say(bool taken) => unawaited(_channel.invokeMethod<void>('take', taken).catchError((Object _) {}));
}
