import 'dart:typed_data';

/// No zlib without dart:io (the web): such a track cannot be read there.
Uint8List inflateZlib(Uint8List data, int limit) =>
    throw const FormatException('zlib is not available on this platform');
