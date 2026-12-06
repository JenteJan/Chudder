import 'dart:io';

import 'package:media_kit/media_kit.dart' as mpv;

/// Reads an mpv property straight from the native player.
///
/// The web build swaps this file for `stubs/web/mpv_properties_web.dart`:
/// media_kit's web player has no mpv underneath and no property calls.
Future<String> getMpvProperty(mpv.NativePlayer platform, String name) => platform.getProperty(name);

/// Sets an mpv property straight on the native player.
Future<void> setMpvProperty(mpv.NativePlayer platform, String name, String value) => platform.setProperty(name, value);

/// The folder the app's subtitle font ships in, as a path mpv can read, or
/// null where there is none: on Android and iOS the assets live inside the
/// package, where mpv cannot open them.
String? bundledSubtitleFontsDir() {
  final exe = File(Platform.resolvedExecutable).parent.path;
  final assets = switch (Platform.operatingSystem) {
    'windows' || 'linux' => '$exe/data/flutter_assets',
    'macos' => '$exe/../Frameworks/App.framework/Resources/flutter_assets',
    _ => null,
  };
  if (assets == null) return null;
  final dir = Directory('$assets/assets/fonts/opensans');
  return dir.existsSync() ? dir.path : null;
}
