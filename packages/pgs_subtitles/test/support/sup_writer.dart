import 'dart:typed_data';

import 'package:pgs_subtitles/pgs_subtitles.dart';

/// A composition object of a presentation segment, for [SupWriter.pcs].
class TestComposition {
  const TestComposition({
    required this.objectId,
    this.windowId = 0,
    required this.x,
    required this.y,
    this.crop,
    this.forced = false,
  });

  final int objectId;
  final int windowId;
  final int x;
  final int y;
  final (int, int, int, int)? crop;
  final bool forced;
}

/// Writes PGS segments the way a disc stores them, for tests.
class SupWriter {
  final BytesBuilder _out = BytesBuilder();

  /// Seconds as 90 kHz ticks.
  static int pts(double seconds) => (seconds * 90000).round();

  void raw(List<int> bytes) => _out.add(bytes);

  void segment(int type, int pts, List<int> body) {
    _out.add([
      0x50, 0x47, //
      (pts >> 24) & 0xff, (pts >> 16) & 0xff, (pts >> 8) & 0xff, pts & 0xff,
      0, 0, 0, 0,
      type,
      (body.length >> 8) & 0xff, body.length & 0xff,
      ...body,
    ]);
  }

  void pcs(
    int pts, {
    int width = 1920,
    int height = 1080,
    int number = 0,
    int state = PgsCompositionState.epochStart,
    bool paletteUpdate = false,
    int paletteId = 0,
    List<TestComposition> objects = const [],
  }) {
    final body = <int>[
      ..._u16(width),
      ..._u16(height),
      0x10,
      ..._u16(number),
      state,
      paletteUpdate ? 0x80 : 0x00,
      paletteId,
      objects.length,
    ];
    for (final object in objects) {
      body
        ..addAll(_u16(object.objectId))
        ..add(object.windowId)
        ..add((object.crop != null ? 0x80 : 0) | (object.forced ? 0x40 : 0))
        ..addAll(_u16(object.x))
        ..addAll(_u16(object.y));
      final crop = object.crop;
      if (crop != null) {
        body
          ..addAll(_u16(crop.$1))
          ..addAll(_u16(crop.$2))
          ..addAll(_u16(crop.$3))
          ..addAll(_u16(crop.$4));
      }
    }
    segment(PgsSegmentType.presentation, pts, body);
  }

  void wds(int pts, List<(int, int, int, int, int)> windows) {
    final body = <int>[windows.length];
    for (final (id, x, y, w, h) in windows) {
      body
        ..add(id)
        ..addAll(_u16(x))
        ..addAll(_u16(y))
        ..addAll(_u16(w))
        ..addAll(_u16(h));
    }
    segment(PgsSegmentType.window, pts, body);
  }

  /// [entries]: entry id to (Y, Cb, Cr, alpha).
  void pds(int pts, Map<int, (int, int, int, int)> entries, {int id = 0, int version = 0}) {
    final body = <int>[id, version];
    entries.forEach((entry, color) {
      final (y, cb, cr, alpha) = color;
      // Stored as Y, Cr, Cb, alpha.
      body.addAll([entry, y, cr, cb, alpha]);
    });
    segment(PgsSegmentType.palette, pts, body);
  }

  /// An object from palette indices, cut into [parts] segments.
  void ods(
    int pts, {
    required int id,
    required int width,
    required int height,
    required Uint8List pixels,
    int parts = 1,
  }) {
    final rle = encodePgsRle(pixels, width, height);
    final length = rle.length + 4;
    final first = <int>[
      (length >> 16) & 0xff, (length >> 8) & 0xff, length & 0xff, //
      ..._u16(width),
      ..._u16(height),
    ];
    final chunk = (rle.length / parts).ceil();
    for (var part = 0; part < parts; part++) {
      final from = part * chunk;
      final to = (from + chunk).clamp(0, rle.length);
      final flags = (part == 0 ? 0x80 : 0) | (part == parts - 1 ? 0x40 : 0);
      segment(PgsSegmentType.object, pts, [..._u16(id), 0, flags, if (part == 0) ...first, ...rle.sublist(from, to)]);
    }
  }

  void end(int pts) => segment(PgsSegmentType.end, pts, const []);

  /// A whole display set of one object of [color] (an entry of palette 0).
  void simpleSet(
    double seconds, {
    int objectId = 0,
    int x = 100,
    int y = 900,
    int width = 8,
    int height = 4,
    int color = 1,
    int state = PgsCompositionState.epochStart,
    int canvasWidth = 1920,
    int canvasHeight = 1080,
  }) {
    final t = pts(seconds);
    pcs(
      t,
      width: canvasWidth,
      height: canvasHeight,
      state: state,
      objects: [TestComposition(objectId: objectId, x: x, y: y)],
    );
    wds(t, [(0, x, y, width, height)]);
    pds(t, {color: white});
    ods(
      t,
      id: objectId,
      width: width,
      height: height,
      pixels: Uint8List(width * height)..fillRange(0, width * height, color),
    );
    end(t);
  }

  /// A display set that clears the screen.
  void clear(double seconds, {int canvasWidth = 1920, int canvasHeight = 1080}) {
    final t = pts(seconds);
    pcs(t, width: canvasWidth, height: canvasHeight, state: PgsCompositionState.normal);
    wds(t, [(0, 0, 0, 1, 1)]);
    end(t);
  }

  Uint8List bytes() => _out.toBytes();

  static List<int> _u16(int value) => [(value >> 8) & 0xff, value & 0xff];

  /// Opaque white, black and red in limited range BT.709 (Y, Cb, Cr, alpha).
  static const white = (235, 128, 128, 255);
  static const black = (16, 128, 128, 255);
  static const red = (63, 102, 240, 255);
}
