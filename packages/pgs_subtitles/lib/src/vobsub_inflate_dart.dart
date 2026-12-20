import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Undoes Matroska's zlib content compression (ContentCompAlgo 0) in Dart,
/// where there is no dart:io (the web), up to [limit] bytes: more is a
/// format error, raised as the limit is passed rather than once it is all in
/// memory (a few kilobytes of zlib can stand for gigabytes).
///
/// Checked as dart:io's decoder checks it: the zlib header, a stream that
/// ends, and its Adler-32.
Uint8List inflateZlibInDart(Uint8List data, int limit) {
  // The header: deflate, a window of at most 32 KiB, a valid check, and no
  // preset dictionary (which Matroska has no way to carry).
  if (data.length < 6) throw const FormatException('Invalid zlib data: too short');
  final cmf = data[0], flg = data[1];
  if (cmf & 0x0f != 8 || cmf >> 4 > 7 || (cmf << 8 | flg) % 31 != 0 || flg & 0x20 != 0) {
    throw const FormatException('Invalid zlib data: header');
  }
  // Inflated straight into the limited buffer, so the limit holds while it
  // inflates (archive's own limit is checked once a whole stream is out).
  final out = _LimitedOutput(limit);
  // A Matroska frame holds one zlib stream, its Adler-32 the last four
  // bytes: kept from the decoder, which reads a little ahead.
  final input = InputMemoryStream(Uint8List.sublistView(data, 2, data.length - 4));
  final Inflate inflate;
  try {
    inflate = Inflate.stream(input, output: out, throwOnError: true);
  } on FormatException {
    rethrow;
  } on Object catch (error) {
    // The decoder's own range and type errors on data it cannot follow.
    throw FormatException('Invalid zlib data: $error');
  }
  if (!inflate.isFinished) throw const FormatException('Invalid zlib data: cut short');
  final end = data.length - 4;
  // Multiplied, not shifted: the same unsigned number in JavaScript.
  final adler = ((data[end] * 256 + data[end + 1]) * 256 + data[end + 2]) * 256 + data[end + 3];
  final bytes = out.getBytes();
  if (getAdler32(bytes) != adler) throw const FormatException('Invalid zlib data: checksum');
  // A copy: the buffer grows in doublings, and each picture keeps its bytes.
  return Uint8List.fromList(bytes);
}

class _LimitedOutput extends OutputMemoryStream {
  _LimitedOutput(this.limit) : super(size: 4096);

  final int limit;

  void _room(int count) {
    if (length + count > limit) throw FormatException('zlib data inflates past $limit bytes');
  }

  @override
  void writeByte(int value) {
    _room(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _room(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _room(stream.length);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _room(count);
    super.writeBackReference(distance, count);
  }
}
