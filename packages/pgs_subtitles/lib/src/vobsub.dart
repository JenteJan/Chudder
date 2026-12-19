import 'dart:convert';
import 'dart:typed_data';

import 'pgs_palette.dart';
import 'pgs_timeline.dart';

/// Jellyfin delivers Stream.dvdsub as Matroska with a single S_VOBSUB
/// track. Only unpack the subtitle blocks, never the corresponding movie.
PgsTimeline parseVobSub(Uint8List bytes) {
  final segment = _elements(bytes).firstWhere((e) => e.id == 0x18538067).data;
  int? track;
  var scale = 1000000; // Nanoseconds per Matroska tick.
  var width = 720, height = 576;
  List<int>? palette;
  final sets = <PgsDisplaySet>[];
  for (final element in _elements(segment)) {
    switch (element.id) {
      case 0x1549a966: // Info
        for (final field in _elements(element.data)) {
          if (field.id == 0x2ad7b1) scale = _uint(field.data);
        }
      case 0x1654ae6b: // Tracks
        for (final entry in _elements(element.data)) {
          if (entry.id != 0xae) continue;
          final fields = {for (final e in _elements(entry.data)) e.id: e.data};
          if (ascii.decode(fields[0x86] ?? const []) != 'S_VOBSUB') continue;
          if (track != null || fields.containsKey(0x6d80)) {
            throw const FormatException('Unsupported DVD tracks');
          }
          track = _uint(fields[0xd7] ?? Uint8List(0));
          final header = latin1.decode(fields[0x63a2] ?? const []);
          final size = RegExp(r'size:\s*(\d+)x(\d+)').firstMatch(header);
          if (size != null) {
            width = int.parse(size[1]!);
            height = int.parse(size[2]!);
          }
          final colors = RegExp(r'palette:\s*([^\r\n]+)').firstMatch(header);
          palette = colors?[1]
              ?.split(',')
              .map((s) => int.parse(s.trim(), radix: 16))
              .toList();
          if (width <= 0 ||
              height <= 0 ||
              width > 4096 ||
              height > 4096 ||
              palette?.length != 16) {
            throw const FormatException('Invalid DVD canvas or palette');
          }
        }
      case 0x1f43b675: // Cluster
        var base = 0;
        for (final child in _elements(element.data)) {
          if (child.id == 0xe7) base = _uint(child.data);
          if (child.id != 0xa0 && child.id != 0xa3) continue;
          Uint8List? block;
          int? duration;
          if (child.id == 0xa3) {
            block = child.data;
          } else {
            for (final field in _elements(child.data)) {
              if (field.id == 0xa1) block = field.data;
              if (field.id == 0x9b) duration = _uint(field.data);
            }
          }
          if (block == null || track == null || palette == null) continue;
          final (number, offset) = _vint(block, 0);
          if (number != track) continue;
          if (block[offset + 2] & 6 != 0) {
            throw const FormatException('Laced DVD subtitle');
          }
          final ticks = base + ByteData.sublistView(block).getInt16(offset);
          final start = Duration(microseconds: ticks * scale ~/ 1000);
          final length = duration == null
              ? null
              : Duration(microseconds: duration * scale ~/ 1000);
          final picture = _picture(
            Uint8List.sublistView(block, offset + 3),
            palette,
          );
          if (picture == null) continue;
          final end =
              start + (length ?? picture.stop ?? const Duration(seconds: 5));
          final show = start + picture.delay;
          if (end <= show) continue;
          if (sets.length >= 50000) {
            throw const FormatException('Too many DVD subtitles');
          }
          sets.add(
            PgsDisplaySet(
              start: show,
              end: end,
              canvasWidth: width,
              canvasHeight: height,
              objects: [picture.object],
              stretchToVideo: true,
            ),
          );
        }
    }
  }
  sets.sort((a, b) => a.start.compareTo(b.start));
  return PgsTimeline(sets);
}

int _uint(Uint8List data) {
  if (data.isEmpty || data.length > 8) {
    throw const FormatException('Invalid Matroska integer');
  }
  return data.fold<int>(0, (n, byte) => n * 256 + byte);
}

(int, int) _vint(Uint8List data, int at, {bool id = false}) {
  final first = data[at++];
  if (first == 0) throw const FormatException('Invalid Matroska marker');
  final count = 8 - first.bitLength;
  var value = id ? first : first ^ (128 >> count);
  for (var i = 0; i < count; i++) {
    value = value * 256 + data[at++];
  }
  if (!id && value == (1 << (7 * (count + 1))) - 1) value = -1;
  return (value, at);
}

Iterable<({int id, Uint8List data})> _elements(Uint8List data) sync* {
  var pos = 0;
  while (pos < data.length) {
    final (id, next) = _vint(data, pos, id: true);
    final (size, start) = _vint(data, next);
    final end = size == -1 ? data.length : start + size;
    if (end > data.length) {
      throw const FormatException('Truncated Matroska element');
    }
    yield (id: id, data: Uint8List.sublistView(data, start, end));
    pos = end;
  }
}

// A DVD SPU contains two compressed fields followed by a linked sequence
// of timed commands. DVD command dates are in units of 1024 / 90000 s.
({PgsObjectPlacement object, Duration delay, Duration? stop})? _picture(
  Uint8List packet,
  List<int> palette,
) {
  final view = ByteData.sublistView(packet);
  final size = view.getUint16(0);
  final controls = view.getUint16(2);
  if (size > packet.length || controls < 4 || controls >= size) return null;
  var pos = controls;
  var x = 0, y = 0, w = 0, h = 0, even = 0, odd = 0;
  var colors = 0, alpha = 0;
  var forced = false;
  var delay = Duration.zero;
  Duration? stop;
  while (pos + 4 <= size) {
    final date = Duration(microseconds: view.getUint16(pos) * 1024000 ~/ 90);
    final next = view.getUint16(pos + 2);
    var i = pos + 4;
    commands:
    while (i < size) {
      switch (packet[i++]) {
        case 0:
        case 1:
          forced = packet[i - 1] == 0;
          delay = date;
        case 2:
          stop = date;
        case 3:
          colors = view.getUint16(i);
          i += 2;
        case 4:
          // Keep the visible palette if the final command fades it away.
          final value = view.getUint16(i);
          if (value != 0) alpha = value;
          i += 2;
        case 5:
          x = view.getUint16(i) >> 4;
          w = (view.getUint16(i + 1) & 4095) - x + 1;
          y = view.getUint16(i + 3) >> 4;
          h = (view.getUint16(i + 4) & 4095) - y + 1;
          i += 6;
        case 6:
          even = view.getUint16(i);
          odd = view.getUint16(i + 2);
          i += 4;
        default:
          break commands;
      }
    }
    if (next < i || next <= pos) break;
    pos = next;
  }
  if (alpha == 0 ||
      w <= 0 ||
      h <= 0 ||
      w * h > 4096 * 2160 ||
      even < 4 ||
      even >= controls ||
      (h > 1 && (odd < 4 || odd >= controls))) {
    return null;
  }
  final argb = Uint32List(256);
  for (var i = 0; i < 4; i++) {
    final opacity = ((alpha >> (4 * i)) & 15) * 17;
    argb[i] = (opacity << 24) | (palette[(colors >> (4 * i)) & 15] & 0xffffff);
  }
  final object = _DvdPicture(
    x,
    y,
    w,
    h,
    // A copy: a view would carry the whole download into every decode.
    Uint8List.fromList(Uint8List.sublistView(packet, 0, controls)),
    PgsPalette(0, 0, argb),
    forced,
    even,
    odd,
  );
  return (object: object, delay: delay, stop: stop);
}

class _DvdPicture extends PgsObjectPlacement {
  _DvdPicture(
    int x,
    int y,
    int w,
    int h,
    Uint8List data,
    PgsPalette palette,
    bool forced,
    this.even,
    this.odd,
  ) : super(
        objectId: 0,
        windowId: 0,
        x: x,
        y: y,
        width: w,
        height: h,
        cropX: 0,
        cropY: 0,
        objectWidth: w,
        objectHeight: h,
        rle: data,
        palette: palette,
        forced: forced,
      );

  final int even;
  final int odd;

  @override
  Uint8List decodeIndices() {
    final pixels = Uint8List(width * height);
    for (var field = 0; field < 2; field++) {
      var cursor = (field == 0 ? even : odd) * 2;
      for (var row = field; row < height; row += 2) {
        var col = 0;
        while (col < width) {
          var code = 0;
          // Each run uses one to four nibbles. Its low two bits select
          // the color and a zero length fills the remainder of this row.
          for (var limit = 4; limit <= 256; limit *= 4) {
            if (cursor >= rle.length * 2) return pixels;
            final byte = rle[cursor >> 1];
            code = (code << 4) | (cursor.isEven ? byte >> 4 : byte & 15);
            cursor++;
            if (code >= limit) break;
          }
          final count = code >> 2;
          final end = count == 0 || col + count > width ? width : col + count;
          pixels.fillRange(row * width + col, row * width + end, code & 3);
          col = end;
        }
        if (cursor.isOdd) cursor++;
      }
    }
    return pixels;
  }
}
