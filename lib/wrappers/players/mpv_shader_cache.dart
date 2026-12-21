import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Where mpv's renderer (libplacebo, for gpu-next and gpu) keeps the shaders,
/// lookup tables and pipelines it has built, so that a new video output
/// reuses them instead of building them again. A film player makes one for
/// every film: the output goes with the film.
///
/// mpv's own default lies in a config folder libmpv has not got (its log
/// reads `cache path: '' -> '-'`), so nothing was kept and every output
/// compiled from nothing before its first picture. Measured on an M1 Max
/// (gpu-next through MoltenVK, a local HDR10 file, a new process each time):
/// the first picture came after 190 ms without the cache and 105 ms with it.
/// In the app the first film after a launch spent 290 ms on one pipeline.
/// For gpu-next only: libplacebo keeps its cache within a size, while the
/// older gpu renderer writes a file per shader and never clears any.
class MpvShaderCache {
  MpvShaderCache._();

  static Future<String?>? _directory;

  /// The folder, made on first use; null where there is none to be had (the
  /// web, a test without a file system), asked for again next time.
  static Future<String?> directory() async {
    final path = await (_directory ??= _make());
    if (path == null) _directory = null;
    return path;
  }

  static Future<String?> _make() async {
    if (kIsWeb) return null;
    try {
      final dir = Directory(p.join((await getApplicationCacheDirectory()).path, 'mpv-shaders'));
      await dir.create(recursive: true);
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  /// The mpv options that keep the cache in [directory]. They count from the
  /// next video output on, so they are set before a file is opened.
  static Map<String, String> options(String directory) => {
    'gpu-shader-cache': 'yes',
    'gpu-shader-cache-dir': directory,
  };

  @visibleForTesting
  static void debugReset() => _directory = null;
}
