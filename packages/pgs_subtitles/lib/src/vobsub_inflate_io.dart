import 'dart:io';
import 'dart:typed_data';

/// Undoes Matroska's zlib content compression (ContentCompAlgo 0), up to
/// [limit] bytes: more is a format error, raised before it is all in
/// memory (a few kilobytes of zlib can stand for gigabytes).
Uint8List inflateZlib(Uint8List data, int limit) {
  final out = _LimitedSink(limit);
  try {
    ZLibDecoder().startChunkedConversion(out)
      ..add(data)
      ..close();
  } on FormatException {
    rethrow;
  } on Exception catch (error) {
    throw FormatException('Invalid zlib data: $error');
  }
  return out.bytes.takeBytes();
}

class _LimitedSink implements Sink<List<int>> {
  _LimitedSink(this.limit);

  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > limit) throw FormatException('zlib data inflates past $limit bytes');
    bytes.add(chunk);
  }

  @override
  void close() {}
}
