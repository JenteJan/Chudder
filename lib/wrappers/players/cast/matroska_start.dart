import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// The time of the first frame in [head], the first bytes of a Matroska
/// file; null when they do not reach it.
Duration? matroskaStart(Uint8List head) {
  const segment = 0x18538067, info = 0x1549A966, cluster = 0x1F43B675, group = 0xA0;
  const timestampScale = 0x2AD7B1, clusterTime = 0xE7, simpleBlock = 0xA3, block = 0xA1;
  var at = 0;

  /// The number at [at], its length told by the first byte's leading zeros;
  /// an id keeps the bit that ends them.
  int? number({required bool id}) {
    if (at >= head.length || head[at] == 0) return null;
    var length = 1;
    for (var bit = 0x80; head[at] & bit == 0; bit >>= 1) {
      length++;
    }
    if (at + length > head.length) return null;
    var value = id ? head[at] : head[at] & ((1 << (8 - length)) - 1);
    for (var i = 1; i < length; i++) {
      value = (value << 8) | head[at + i];
    }
    at += length;
    return value;
  }

  int? unsigned(int length) {
    if (length > 8 || at + length > head.length) return null;
    var value = 0;
    for (var i = 0; i < length; i++) {
      value = (value << 8) | head[at + i];
    }
    return value;
  }

  var scale = 1000000;
  int? base;
  while (true) {
    final id = number(id: true);
    final size = id == null ? null : number(id: false);
    if (size == null) return null;
    switch (id) {
      case segment || info || cluster || group:
        // What is inside comes next.
        continue;
      case timestampScale:
        scale = unsigned(size) ?? scale;
      case clusterTime:
        base = unsigned(size);
      case simpleBlock || block when base != null:
        if (number(id: false) == null || at + 2 > head.length) return null;
        final offset = ByteData.sublistView(head, at, at + 2).getInt16(0);
        return Duration(microseconds: (base + offset) * scale ~/ 1000);
    }
    at += size;
  }
}

/// Where in the film the conversion at [url] begins, one that runs on the
/// film's own times (see withFilmTimes). Read from its first bytes; the server
/// gives the device that asks next the same conversion. Null when it does not
/// say within [limit].
Future<Duration?> readConversionStart(String url, {Duration limit = const Duration(seconds: 8)}) async {
  const enough = 1 << 20;
  final client = HttpClient()..connectionTimeout = limit;
  Future<Duration?> read() async {
    final response = await (await client.getUrl(Uri.parse(url))).close();
    if (response.statusCode != HttpStatus.ok) return null;
    final head = BytesBuilder();
    await for (final part in response) {
      head.add(part);
      final start = matroskaStart(head.toBytes());
      if (start != null || head.length > enough) return start;
    }
    return null;
  }

  try {
    return await read().timeout(limit);
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}
