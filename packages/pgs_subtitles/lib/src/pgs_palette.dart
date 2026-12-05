import 'dart:typed_data';

/// Which YCbCr matrix a palette was written in.
///
/// Blu-ray graphics follow the video they were authored with: BT.709 for
/// high definition, BT.601 for standard definition. The stream does not say
/// which, so the size of the presentation decides, as it does in FFmpeg.
enum PgsColorMatrix {
  bt601,
  bt709;

  /// The matrix for a presentation [height] lines tall.
  static PgsColorMatrix forHeight(int height) => height > 0 && height <= 576 ? bt601 : bt709;
}

/// Converts one palette entry, in limited ("studio") range YCbCr as PGS
/// stores it, to a straight (not premultiplied) 0xAARRGGBB colour.
int pgsYCbCrToArgb(int y, int cb, int cr, int alpha, PgsColorMatrix matrix) {
  final luma = (y - 16) * (255 / 219);
  final blue = (cb - 128) * (255 / 224);
  final red = (cr - 128) * (255 / 224);
  final double r, g, b;
  switch (matrix) {
    case PgsColorMatrix.bt709:
      r = luma + 1.5748 * red;
      g = luma - 0.187324 * blue - 0.468124 * red;
      b = luma + 1.8556 * blue;
    case PgsColorMatrix.bt601:
      r = luma + 1.402 * red;
      g = luma - 0.344136 * blue - 0.714136 * red;
      b = luma + 1.772 * blue;
  }
  return (alpha & 0xff) << 24 | _clamp(r) << 16 | _clamp(g) << 8 | _clamp(b);
}

int _clamp(double value) {
  final rounded = value.round();
  return rounded < 0 ? 0 : (rounded > 255 ? 255 : rounded);
}

/// A palette of 256 straight 0xAARRGGBB colours. Entries a palette segment
/// never defined are fully transparent.
class PgsPalette {
  PgsPalette(this.id, this.version, Uint32List colors) : assert(colors.length == 256), _colors = colors;

  /// An empty palette: every entry transparent.
  PgsPalette.empty(this.id) : version = 0, _colors = Uint32List(256);

  final int id;
  final int version;
  final Uint32List _colors;

  /// The colour of entry [index], as 0xAARRGGBB (straight alpha).
  int operator [](int index) => _colors[index];

  /// A copy of this palette with [entries] (entry id to colour) changed: a
  /// palette segment updates the palette it names, and what was drawn with
  /// the palette before keeps the colours it had.
  PgsPalette withEntries(int version, Map<int, int> entries) {
    final colors = Uint32List.fromList(_colors);
    entries.forEach((index, color) => colors[index] = color);
    return PgsPalette(id, version, colors);
  }

  /// The palette as little-endian RGBA words, ready to be written into a
  /// byte buffer four bytes a pixel: premultiplied by alpha when
  /// [premultiplied], which is what Flutter's raw RGBA images expect.
  Uint32List toRgbaWords({required bool premultiplied}) {
    final words = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      final color = _colors[i];
      final a = color >>> 24;
      var r = (color >> 16) & 0xff, g = (color >> 8) & 0xff, b = color & 0xff;
      if (premultiplied && a != 255) {
        r = (r * a + 127) ~/ 255;
        g = (g * a + 127) ~/ 255;
        b = (b * a + 127) ~/ 255;
      }
      words[i] = a << 24 | b << 16 | g << 8 | r;
    }
    return words;
  }

  /// Whether both palettes give every entry the same colour.
  bool sameColorsAs(PgsPalette other) {
    if (identical(_colors, other._colors)) return true;
    for (var i = 0; i < 256; i++) {
      if (_colors[i] != other._colors[i]) return false;
    }
    return true;
  }
}
