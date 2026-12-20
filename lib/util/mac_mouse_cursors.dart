import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Hands Flutter's cursor channel on macOS to the app's own host
/// (macos/Runner/MouseCursorHost.swift). The engine's falls back to the arrow
/// for the diagonal resize cursors the floating player's corners ask for, and
/// shows its edges with the divider cursors; the host gives both the
/// system's frame-resize cursors and keeps the engine's for every other kind.
///
/// Asked once Dart runs: the engine sets up its own handler when it starts,
/// and the last handler set on the channel is the one that answers.
class MacMouseCursors {
  MacMouseCursors._();

  static const _channel = MethodChannel('uk.jentejan.chudder/mouse_cursor');

  static Future<void> install() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      await _channel.invokeMethod<bool>('install');
    } on MissingPluginException {
      // A window without the host: the engine's cursors stay.
    } on PlatformException {
      // Same.
    }
  }
}
