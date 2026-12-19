import 'dart:io';
import 'dart:typed_data';

/// Undoes Matroska's zlib content compression (ContentCompAlgo 0).
Uint8List inflateZlib(Uint8List data) {
  try {
    return Uint8List.fromList(ZLibDecoder().convert(data));
  } on Exception catch (error) {
    throw FormatException('Invalid zlib data: $error');
  }
}
