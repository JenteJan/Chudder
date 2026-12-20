import 'dart:typed_data';

import 'vobsub_inflate_dart.dart';

/// Matroska's zlib where there is no dart:io (the web): in Dart.
Uint8List inflateZlib(Uint8List data, int limit) => inflateZlibInDart(data, limit);
