// Stand-in artwork for the screen renders: every picture the app asks the
// server for is a small PNG on disk instead, painted in a colour of its own
// (seeded by the item's id), so a row of cards reads as a row of different
// films rather than a row of blanks. Pure Dart, so it can be written while a
// widget test's clock is fake.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart' show addTearDown;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/image_provider.dart';

final Directory _artDir = Directory('${Directory.systemTemp.path}/chudder_screens_art_v1')..createSync(recursive: true);

enum ArtShape { poster, backdrop, square, thumb, logo }

/// Real pictures standing in for the painted ones, by id and shape - see
/// [useRealArt].
final Map<(String, ArtShape), String> _realArt = {};

/// Answers [id]'s picture of [shape] with the file at [path] (one of the
/// Blender films in fixtures/blender) for the rest of the running test. A
/// backdrop's id is the item's with its index: `movie-0-0`.
void useRealArt(String id, ArtShape shape, String path) {
  if (_realArt.isEmpty) addTearDown(_realArt.clear);
  _realArt[(id, shape)] = File(path).absolute.path;
}

/// A file for [id]'s picture of [shape], painted on first use.
String artFile(String id, ArtShape shape) {
  if (_realArt[(id, shape)] case final path?) return path;
  final file = File('${_artDir.path}/${id.replaceAll(RegExp(r'[^\w-]+'), '_')}_${shape.name}.png');
  if (!file.existsSync()) {
    final (w, h) = switch (shape) {
      ArtShape.poster => (200, 300),
      ArtShape.backdrop => (640, 360),
      ArtShape.square => (240, 240),
      ArtShape.thumb => (400, 225),
      ArtShape.logo => (400, 140),
    };
    file.writeAsBytesSync(_paint(id, w, h, shape));
  }
  return file.path;
}

/// Answers the image URLs with files from [artFile].
class FileArtImages extends ImageNotifier {
  FileArtImages({required super.ref});

  @override
  ImageUrls get urls => const _FileArtUrls();
}

class _FileArtUrls extends ImageUrls {
  const _FileArtUrls() : super(null);

  @override
  String item(
    String? itemId, {
    ImageType type = ImageType.primary,
    int maxHeight = 576,
    int maxWidth = 384,
    int quality = 90,
    bool bound = false,
    ImageFormat? format,
    String? tag,
  }) {
    if (itemId == null) return '';
    return artFile(itemId, _shapeFor(itemId, type));
  }

  @override
  String itemOriginal(String? itemId, {ImageType type = ImageType.primary, String? tag}) =>
      itemId == null ? '' : artFile(itemId, _shapeFor(itemId, type));

  @override
  String backdrop(
    String itemId,
    int index,
    String hash, {
    int maxHeight = 576,
    int maxWidth = 384,
    int quality = 90,
  }) => artFile('$itemId-$index', ArtShape.backdrop);

  @override
  String backdropOriginal(String itemId, int index, String hash) => artFile('$itemId-$index', ArtShape.backdrop);

  @override
  String chapter(String itemId, int index, {int maxHeight = 576, int maxWidth = 384, int quality = 90}) =>
      artFile('$itemId-chapter-$index', ArtShape.thumb);
}

/// Square art for music and wide stills for episodes, by the id's prefix the
/// fake catalogue gives them.
ArtShape _shapeFor(String id, ImageType type) {
  if (type == ImageType.thumb) return ArtShape.thumb;
  if (type == ImageType.backdrop) return ArtShape.backdrop;
  if (type == ImageType.logo) return ArtShape.logo;
  if (id.startsWith('album') || id.startsWith('artist') || id.startsWith('track') || id.startsWith('ch-')) {
    return ArtShape.square;
  }
  if (id.startsWith('ep-')) return ArtShape.thumb;
  if (id.startsWith('lib-')) return ArtShape.thumb;
  return ArtShape.poster;
}

int _seed(String id) {
  var h = 2166136261;
  for (final c in id.codeUnits) {
    h = ((h ^ c) * 16777619) & 0x7fffffff;
  }
  return h;
}

(double, double, double) _hsv(double h, double s, double v) {
  final i = (h * 6).floor() % 6;
  final f = h * 6 - (h * 6).floor();
  final p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s);
  return switch (i) {
    0 => (v, t, p),
    1 => (q, v, p),
    2 => (p, v, t),
    3 => (p, q, v),
    4 => (t, p, v),
    _ => (v, p, q),
  };
}

/// A two-colour gradient with a low sun and a horizon, so it reads as a
/// picture: enough shape to judge how text and scrims sit on art.
Uint8List _paint(String id, int w, int h, ArtShape shape) {
  final rnd = math.Random(_seed(id));
  final hue = rnd.nextDouble();
  final top = _hsv(hue, 0.55 + rnd.nextDouble() * 0.3, 0.55 + rnd.nextDouble() * 0.35);
  final bottom = _hsv((hue + 0.12 + rnd.nextDouble() * 0.2) % 1, 0.7, 0.18 + rnd.nextDouble() * 0.15);
  final sun = _hsv((hue + 0.5) % 1, 0.35, 1);
  final sx = (0.2 + rnd.nextDouble() * 0.6) * w, sy = (0.25 + rnd.nextDouble() * 0.3) * h;
  final sr = (0.12 + rnd.nextDouble() * 0.1) * math.min(w, h);
  final horizon = (0.55 + rnd.nextDouble() * 0.2) * h;
  final waves = 2 + rnd.nextInt(4);
  final raw = BytesBuilder();
  final row = Uint8List(1 + w * 3);
  for (var y = 0; y < h; y++) {
    row[0] = 0;
    for (var x = 0; x < w; x++) {
      final t = (y / h) * 0.8 + (x / w) * 0.2;
      var r = top.$1 + (bottom.$1 - top.$1) * t;
      var g = top.$2 + (bottom.$2 - top.$2) * t;
      var b = top.$3 + (bottom.$3 - top.$3) * t;
      final d = math.sqrt((x - sx) * (x - sx) + (y - sy) * (y - sy));
      if (d < sr * 2.2) {
        final k = d < sr ? 0.85 : 0.85 * math.pow(1 - (d - sr) / (sr * 1.2), 2).clamp(0, 1);
        r += (sun.$1 - r) * k;
        g += (sun.$2 - g) * k;
        b += (sun.$3 - b) * k;
      }
      final ridge = horizon + math.sin(x / w * math.pi * waves + hue * 10) * h * 0.05;
      if (y > ridge) {
        r *= 0.35;
        g *= 0.35;
        b *= 0.4;
      }
      final i = 1 + x * 3;
      row[i] = (r.clamp(0, 1) * 255).round();
      row[i + 1] = (g.clamp(0, 1) * 255).round();
      row[i + 2] = (b.clamp(0, 1) * 255).round();
    }
    raw.add(row);
  }
  return _png(w, h, raw.takeBytes());
}

Uint8List _png(int w, int h, Uint8List scanlines) {
  final out = BytesBuilder();
  out.add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final typeBytes = type.codeUnits;
    final len = ByteData(4)..setUint32(0, data.length);
    out.add(len.buffer.asUint8List());
    final body = [...typeBytes, ...data];
    out.add(body);
    final crc = ByteData(4)..setUint32(0, _crc32(body));
    out.add(crc.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 2)
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  chunk('IHDR', ihdr.buffer.asUint8List());
  chunk('IDAT', ZLibCodec(level: 6).encode(scanlines));
  chunk('IEND', const []);
  return out.takeBytes();
}

final List<int> _crcTable = List.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
  }
  return c;
});

int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}
