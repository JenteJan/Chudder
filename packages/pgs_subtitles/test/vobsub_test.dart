import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

List<int> _element(int id, List<int> data) => [
  if (id > 0xffffff) id >> 24,
  if (id > 0xffff) (id >> 16) & 255,
  if (id > 0xff) (id >> 8) & 255,
  id & 255,
  0x40 | (data.length >> 8),
  data.length & 255,
  ...data,
];

// Two rows of four pixels. The first is red, the second is a half-opacity
// green. The second field uses the explicit fill-to-end code.
Uint8List _sample({bool forced = false, bool invalidOffsets = false}) {
  final palette = [
    '000000',
    'ff0000',
    '00ff00',
    ...List.filled(13, '000000'),
  ].join(', ');
  final track = _element(0xae, [
    ..._element(0xd7, [1]),
    ..._element(0x86, ascii.encode('S_VOBSUB')),
    ..._element(0x63a2, ascii.encode('size: 720x480\npalette: $palette\n')),
  ]);
  final spu = [
    0,
    0,
    0,
    7,
    0x11,
    0,
    2,
    0,
    0,
    0,
    7,
    forced ? 0 : 1,
    3,
    0x02,
    0x10,
    4,
    0x08,
    0xf0,
    5,
    0,
    0xa0,
    13,
    0,
    0x50,
    6,
    6,
    0,
    4,
    0,
    invalidOffsets ? 9 : 5,
    255,
  ];
  spu[1] = spu.length;
  final block = _element(0xa0, [
    ..._element(0xa1, [0x81, 0xff, 0xf6, 0, ...spu]),
    ..._element(0x9b, [0x03, 0xe8]),
  ]);
  return Uint8List.fromList(
    _element(0x18538067, [
      ..._element(0x1654ae6b, track),
      ..._element(0x1f43b675, [
        ..._element(0xe7, [110]),
        ...block,
      ]),
    ]),
  );
}

void main() {
  test('signed block time, seek, clear, forced flag and both fields', () {
    final timeline = parseVobSub(_sample(forced: true));
    expect(timeline.canvasSize, (720, 480));
    expect(timeline.at(const Duration(milliseconds: 99)), isNull);
    final set = timeline.at(const Duration(milliseconds: 100))!;
    expect(set.forced, isTrue);
    expect(timeline.at(const Duration(milliseconds: 1100)), isNull);
    expect(timeline.at(const Duration(seconds: 1)), same(set));
    final pic = set.decode().single;
    expect((pic.x, pic.y, pic.width, pic.height), (10, 5, 4, 2));
    expect(pic.rgba, [
      for (var i = 0; i < 4; i++) ...[255, 0, 0, 255],
      for (var i = 0; i < 4; i++) ...[0, 136, 0, 136],
    ]);
  });

  test('a picture holds its own packet, not the whole download', () {
    // Each set goes to an isolate to be decoded, and a view takes all of
    // its buffer along.
    final bytes = _sample();
    final rle = parseVobSub(bytes).sets.single.objects.single.rle;
    expect(rle.buffer.lengthInBytes, lessThan(bytes.length));
    expect(parseVobSub(bytes).sets.single.decode().single.rgba.length, 4 * 2 * 4);
  });

  testWidgets('a DVD canvas is stretched over the picture, whatever its pixel shape', (tester) async {
    // 720x480 stored, shown at 16:9: DVD pixels are not square.
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final position = ValueNotifier(Duration.zero);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PgsSubtitleView(
          timeline: parseVobSub(_sample()),
          position: position,
          decodeInBackground: false,
          videoRect: (_) => const Rect.fromLTWH(0, 0, 1920, 1080),
        ),
      ),
    );
    await tester.runAsync(() async {
      position.value = const Duration(milliseconds: 500);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    final render = tester.renderObject<RenderPgsSubtitles>(find.byType(PgsSubtitleView));
    final rect = render.placedRects().single;
    const sx = 1920 / 720, sy = 1080 / 480;
    expect(rect.left, closeTo(10 * sx, 1e-6));
    expect(rect.top, closeTo(5 * sy, 1e-6));
    expect(rect.width, closeTo(4 * sx, 1e-6));
    expect(rect.height, closeTo(2 * sy, 1e-6));
  });

  test('invalid fields never produce a visible cue', () {
    expect(parseVobSub(_sample(invalidOffsets: true)).isEmpty, isTrue);
    expect(() => parseVobSub(_sample().sublist(0, 12)), throwsFormatException);
  });
}
