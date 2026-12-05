import 'dart:typed_data';

/// Thrown for object data that cannot be a PGS picture.
class PgsFormatException implements Exception {
  const PgsFormatException(this.message);
  final String message;

  @override
  String toString() => 'PgsFormatException: $message';
}

/// Decodes PGS run-length encoded picture data into one palette index a
/// pixel, [width] by [height], row after row.
///
/// The code, per run:
/// * `CCCCCCCC` (not zero): one pixel of colour C.
/// * `00000000 00000000`: end of the line.
/// * `00000000 00LLLLLL`: L pixels of colour 0.
/// * `00000000 01LLLLLL LLLLLLLL`: L pixels of colour 0.
/// * `00000000 10LLLLLL CCCCCCCC`: L pixels of colour C.
/// * `00000000 11LLLLLL LLLLLLLL CCCCCCCC`: L pixels of colour C.
///
/// Encoders are not always exact: a line that runs long is cut at the edge
/// and one that ends short is left transparent (index 0, which is how a
/// missing end of line reads in other decoders too), rather than throwing
/// the whole subtitle away for it.
Uint8List decodePgsRle(Uint8List data, int width, int height) {
  if (width <= 0 || height <= 0) throw PgsFormatException('picture of $width x $height');
  final pixels = Uint8List(width * height);
  var i = 0;
  var x = 0;
  var line = 0;
  final end = data.length;
  while (i < end && line < height) {
    var color = data[i++];
    var run = 1;
    if (color == 0) {
      if (i >= end) break;
      final flags = data[i++];
      run = flags & 0x3f;
      if (flags & 0x40 != 0) {
        if (i >= end) break;
        run = run << 8 | data[i++];
      }
      if (flags & 0x80 != 0) {
        if (i >= end) break;
        color = data[i++];
      } else {
        color = 0;
      }
      if (run == 0) {
        // End of line: whatever is left of it stays transparent.
        x = 0;
        line++;
        continue;
      }
    }
    if (x < width) {
      final take = run < width - x ? run : width - x;
      if (color != 0) {
        final start = line * width + x;
        pixels.fillRange(start, start + take, color);
      }
      x += run;
    }
  }
  return pixels;
}

/// Encodes palette indices the way [decodePgsRle] reads them: for writing
/// test streams, and for anything that wants to make a .sup.
Uint8List encodePgsRle(Uint8List pixels, int width, int height) {
  final buffer = <int>[];
  for (var line = 0; line < height; line++) {
    var x = 0;
    while (x < width) {
      final color = pixels[line * width + x];
      var run = 1;
      while (x + run < width && pixels[line * width + x + run] == color && run < 0x3fff) {
        run++;
      }
      if (color != 0 && run <= 2) {
        // A single pixel costs one byte; two of them two.
        for (var k = 0; k < run; k++) {
          buffer.add(color);
        }
      } else if (color == 0) {
        buffer.add(0);
        if (run < 64) {
          buffer.add(run);
        } else {
          buffer
            ..add(0x40 | run >> 8)
            ..add(run & 0xff);
        }
      } else {
        buffer.add(0);
        if (run < 64) {
          buffer
            ..add(0x80 | run)
            ..add(color);
        } else {
          buffer
            ..add(0xc0 | run >> 8)
            ..add(run & 0xff)
            ..add(color);
        }
      }
      x += run;
    }
    buffer
      ..add(0)
      ..add(0);
  }
  return Uint8List.fromList(buffer);
}
