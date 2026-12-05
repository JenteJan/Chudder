import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'support/sup_writer.dart';

Duration seconds(double value) => Duration(microseconds: (value * 1000000).round());

/// The RGBA of pixel ([x], [y]) of [bitmap].
List<int> pixel(PgsBitmap bitmap, int x, int y) {
  final at = (y * bitmap.width + x) * 4;
  return bitmap.rgba.sublist(at, at + 4);
}

void main() {
  test('a line shown and cleared is one display set with a start and an end', () {
    final sup = SupWriter()
      ..simpleSet(1.5, x: 300, y: 950, width: 6, height: 2)
      ..clear(3.25);
    final timeline = PgsParser.parse(sup.bytes());
    expect(timeline.sets, hasLength(1));
    final set = timeline.sets.single;
    expect(set.start, seconds(1.5));
    expect(set.end, seconds(3.25));
    expect((set.canvasWidth, set.canvasHeight), (1920, 1080));
    expect(timeline.canvasSize, (1920, 1080));
    final object = set.objects.single;
    expect((object.x, object.y, object.width, object.height), (300, 950, 6, 2));
    final bitmap = set.decode().single;
    expect(bitmap.rgba, hasLength(6 * 2 * 4));
    expect(pixel(bitmap, 5, 1), [255, 255, 255, 255]);
  });

  test('timestamps are 90 kHz ticks', () {
    expect(PgsParser.ptsToDuration(90000), const Duration(seconds: 1));
    expect(PgsParser.ptsToDuration(90), const Duration(milliseconds: 1));
    // A two hour film fits without overflow.
    expect(PgsParser.ptsToDuration(90000 * 7200), const Duration(hours: 2));
  });

  test('several objects in several windows, with transparent and coloured pixels', () {
    final t = SupWriter.pts(10);
    final top = Uint8List(4 * 2)..setAll(0, [0, 1, 1, 0, 2, 2, 2, 2]);
    final bottom = Uint8List(3 * 1)..setAll(0, [1, 0, 2]);
    final sup = SupWriter()
      ..pcs(
        t,
        objects: const [
          TestComposition(objectId: 1, windowId: 0, x: 100, y: 50),
          TestComposition(objectId: 2, windowId: 1, x: 800, y: 1000),
        ],
      )
      ..wds(t, [(0, 100, 50, 4, 2), (1, 800, 1000, 3, 1)])
      ..pds(t, {1: SupWriter.white, 2: SupWriter.red})
      ..ods(t, id: 1, width: 4, height: 2, pixels: top)
      ..ods(t, id: 2, width: 3, height: 1, pixels: bottom)
      ..end(t)
      ..clear(12);
    final set = PgsParser.parse(sup.bytes()).sets.single;
    expect(set.objects.map((o) => (o.objectId, o.windowId, o.x, o.y)), [(1, 0, 100, 50), (2, 1, 800, 1000)]);
    final bitmaps = set.decode();
    expect(pixel(bitmaps[0], 0, 0), [0, 0, 0, 0]);
    expect(pixel(bitmaps[0], 1, 0), [255, 255, 255, 255]);
    final red = pixel(bitmaps[0], 0, 1);
    expect(red[0], greaterThan(250));
    expect(red[1], lessThan(5));
    expect(red[3], 255);
    expect(pixel(bitmaps[1], 1, 0), [0, 0, 0, 0]);
  });

  test('semi-transparent entries come out premultiplied, or straight when asked', () {
    final t = SupWriter.pts(1);
    final sup = SupWriter()
      ..pcs(t, objects: const [TestComposition(objectId: 0, x: 0, y: 0)])
      ..pds(t, {1: (235, 128, 128, 128)})
      ..ods(t, id: 0, width: 1, height: 1, pixels: Uint8List.fromList([1]))
      ..end(t);
    final set = PgsParser.parse(sup.bytes()).sets.single;
    expect(pixel(set.decode().single, 0, 0), [128, 128, 128, 128]);
    expect(pixel(set.decode(premultiplied: false).single, 0, 0), [255, 255, 255, 128]);
  });

  test('a cropped object shows only its crop, at the composition position', () {
    const width = 10, height = 6;
    final pixels = Uint8List(width * height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        pixels[y * width + x] = x < 5 ? 1 : 2;
      }
    }
    final t = SupWriter.pts(2);
    final sup = SupWriter()
      ..pcs(t, objects: const [TestComposition(objectId: 3, x: 40, y: 60, crop: (4, 2, 3, 2))])
      ..pds(t, {1: SupWriter.white, 2: SupWriter.black})
      ..ods(t, id: 3, width: width, height: height, pixels: pixels)
      ..end(t);
    final object = PgsParser.parse(sup.bytes()).sets.single.objects.single;
    expect((object.x, object.y, object.width, object.height), (40, 60, 3, 2));
    expect((object.cropX, object.cropY), (4, 2));
    final bitmap = object.decode();
    expect(pixel(bitmap, 0, 0), [255, 255, 255, 255]);
    expect(pixel(bitmap, 1, 0), [0, 0, 0, 255]);
    expect(pixel(bitmap, 2, 1), [0, 0, 0, 255]);
  });

  test('a crop past the object is cut to the object', () {
    final t = SupWriter.pts(2);
    final sup = SupWriter()
      ..pcs(t, objects: const [TestComposition(objectId: 0, x: 0, y: 0, crop: (2, 1, 50, 50))])
      ..pds(t, {1: SupWriter.white})
      ..ods(t, id: 0, width: 4, height: 3, pixels: Uint8List(12)..fillRange(0, 12, 1))
      ..end(t);
    final object = PgsParser.parse(sup.bytes()).sets.single.objects.single;
    expect((object.width, object.height), (2, 2));
  });

  test('an object split over several segments is put back together', () {
    const width = 300, height = 40;
    final pixels = Uint8List(width * height);
    for (var i = 0; i < pixels.length; i++) {
      pixels[i] = (i * 7 ~/ 3) % 3;
    }
    final t = SupWriter.pts(5);
    final sup = SupWriter()
      ..pcs(t, objects: const [TestComposition(objectId: 0, x: 0, y: 0)])
      ..pds(t, {1: SupWriter.white, 2: SupWriter.black})
      ..ods(t, id: 0, width: width, height: height, pixels: pixels, parts: 4)
      ..end(t);
    final bitmap = PgsParser.parse(sup.bytes()).sets.single.decode().single;
    for (var i = 0; i < pixels.length; i++) {
      final alpha = bitmap.rgba[i * 4 + 3];
      expect(alpha, pixels[i] == 0 ? 0 : 255, reason: 'pixel $i');
    }
  });

  test('a normal composition moves an object sent earlier in the epoch', () {
    final sup = SupWriter()..simpleSet(1, objectId: 4, x: 10, y: 20);
    final t = SupWriter.pts(2);
    sup
      ..pcs(t, state: PgsCompositionState.normal, objects: const [TestComposition(objectId: 4, x: 500, y: 600)])
      ..end(t)
      ..clear(3);
    final timeline = PgsParser.parse(sup.bytes());
    expect(timeline.sets, hasLength(2));
    expect(timeline.sets[0].end, seconds(2));
    expect((timeline.sets[1].objects.single.x, timeline.sets[1].objects.single.y), (500, 600));
    expect(timeline.sets[1].end, seconds(3));
  });

  test('a palette update recolours what is on screen', () {
    final sup = SupWriter()..simpleSet(1, objectId: 0);
    final t = SupWriter.pts(1.5);
    sup
      ..pcs(
        t,
        state: PgsCompositionState.normal,
        paletteUpdate: true,
        objects: const [TestComposition(objectId: 0, x: 100, y: 900)],
      )
      ..pds(t, {1: SupWriter.black}, version: 1)
      ..end(t)
      ..clear(2);
    final timeline = PgsParser.parse(sup.bytes());
    expect(timeline.sets, hasLength(2));
    expect(pixel(timeline.sets[0].decode().single, 0, 0), [255, 255, 255, 255]);
    expect(pixel(timeline.sets[1].decode().single, 0, 0), [0, 0, 0, 255]);
  });

  test('an epoch start forgets the objects and palettes before it', () {
    final sup = SupWriter()..simpleSet(1, objectId: 0);
    final t = SupWriter.pts(2);
    sup
      ..pcs(t, state: PgsCompositionState.epochStart, objects: const [TestComposition(objectId: 0, x: 0, y: 0)])
      ..end(t);
    final timeline = PgsParser.parse(sup.bytes());
    // The second set names an object that no longer exists: it clears.
    expect(timeline.sets, hasLength(1));
    expect(timeline.sets.single.end, seconds(2));
  });

  test('an acquisition point repeating the screen carries it on', () {
    final sup = SupWriter()
      ..simpleSet(1)
      ..simpleSet(2, state: PgsCompositionState.acquisitionPoint)
      ..simpleSet(3, state: PgsCompositionState.acquisitionPoint, x: 101)
      ..clear(4);
    final timeline = PgsParser.parse(sup.bytes());
    expect(timeline.sets.map((s) => (s.start, s.end)), [(seconds(1), seconds(3)), (seconds(3), seconds(4))]);
    final unmerged = PgsParser.parse(sup.bytes(), mergeRepeats: false);
    expect(unmerged.sets, hasLength(3));
  });

  test('two sets at the same moment: the later one is what shows', () {
    final sup = SupWriter()
      ..simpleSet(1, x: 1)
      ..simpleSet(1, x: 2)
      ..clear(2);
    final timeline = PgsParser.parse(sup.bytes());
    expect(timeline.sets, hasLength(1));
    expect(timeline.sets.single.objects.single.x, 2);
  });

  test('the last line with nothing after it stays up', () {
    final timeline = PgsParser.parse((SupWriter()..simpleSet(7)).bytes());
    expect(timeline.sets.single.end, isNull);
    expect(timeline.indexAt(const Duration(hours: 3)), 0);
  });

  test('palette entries never defined are transparent', () {
    final t = SupWriter.pts(1);
    final sup = SupWriter()
      ..pcs(t, objects: const [TestComposition(objectId: 0, x: 0, y: 0)])
      ..pds(t, {1: SupWriter.white})
      ..ods(t, id: 0, width: 2, height: 1, pixels: Uint8List.fromList([1, 77]))
      ..end(t);
    final bitmap = PgsParser.parse(sup.bytes()).sets.single.decode().single;
    expect(pixel(bitmap, 1, 0), [0, 0, 0, 0]);
  });

  test('a standard definition canvas reads its palette as BT.601', () {
    final t = SupWriter.pts(1);
    final sup = SupWriter()
      ..pcs(t, width: 720, height: 576, objects: const [TestComposition(objectId: 0, x: 0, y: 0)])
      ..pds(t, {1: (81, 90, 240, 255)})
      ..ods(t, id: 0, width: 1, height: 1, pixels: Uint8List.fromList([1]))
      ..end(t);
    final set = PgsParser.parse(sup.bytes()).sets.single;
    expect((set.canvasWidth, set.canvasHeight), (720, 576));
    final rgba = pixel(set.decode().single, 0, 0);
    expect(rgba[0], greaterThan(250));
    expect(rgba[1], lessThan(4));
    expect(rgba[2], lessThan(4));
  });

  test('forced objects are marked', () {
    final t = SupWriter.pts(1);
    final sup = SupWriter()
      ..pcs(t, objects: const [TestComposition(objectId: 0, x: 0, y: 0, forced: true)])
      ..pds(t, {1: SupWriter.white})
      ..ods(t, id: 0, width: 1, height: 1, pixels: Uint8List.fromList([1]))
      ..end(t);
    final set = PgsParser.parse(sup.bytes()).sets.single;
    expect(set.forced, isTrue);
    expect(set.decode().single.forced, isTrue);
  });

  test('windows clip only when asked', () {
    final t = SupWriter.pts(1);
    final sup = SupWriter()
      ..pcs(t, objects: const [TestComposition(objectId: 0, x: 10, y: 10)])
      ..wds(t, [(0, 12, 10, 3, 10)])
      ..pds(t, {1: SupWriter.white})
      ..ods(t, id: 0, width: 8, height: 2, pixels: Uint8List(16)..fillRange(0, 16, 1))
      ..end(t);
    final loose = PgsParser.parse(sup.bytes()).sets.single.objects.single;
    expect((loose.x, loose.width), (10, 8));
    final clipped = PgsParser.parse(sup.bytes(), clipToWindows: true).sets.single.objects.single;
    expect((clipped.x, clipped.y, clipped.width, clipped.height, clipped.cropX), (12, 10, 3, 2, 2));
  });

  test('damage between segments is skipped and a cut-off end is dropped', () {
    final sup = SupWriter()..simpleSet(1);
    sup.raw([1, 2, 3, 0x50, 0x00, 9, 9]);
    sup
      ..simpleSet(2, x: 400)
      ..clear(3);
    final whole = sup.bytes();
    final timeline = PgsParser.parse(whole);
    expect(timeline.sets.map((s) => s.objects.single.x), [100, 400]);
    // Cut in the middle of the last segment.
    final cut = PgsParser.parse(Uint8List.sublistView(whole, 0, whole.length - 3));
    expect(cut.sets, hasLength(2));
    expect(cut.sets.last.end, isNull);
  });

  test('an empty or foreign file is an empty timeline', () {
    expect(PgsParser.parse(Uint8List(0)).isEmpty, isTrue);
    expect(PgsParser.parse(Uint8List.fromList(List.filled(100, 7))).isEmpty, isTrue);
  });

  group('timeline lookups', () {
    late PgsTimeline timeline;
    setUp(() {
      final sup = SupWriter()
        ..simpleSet(1)
        ..clear(2)
        ..simpleSet(5)
        ..simpleSet(6, x: 200)
        ..clear(8);
      timeline = PgsParser.parse(sup.bytes());
    });

    test('indexAt', () {
      expect(timeline.indexAt(seconds(0.5)), -1);
      expect(timeline.indexAt(seconds(1)), 0);
      expect(timeline.indexAt(seconds(1.999)), 0);
      expect(timeline.indexAt(seconds(2)), -1);
      expect(timeline.indexAt(seconds(5.5)), 1);
      expect(timeline.indexAt(seconds(6)), 2);
      expect(timeline.indexAt(seconds(9)), -1);
      expect(timeline.at(seconds(6))?.objects.single.x, 200);
    });

    test('nextIndexAfter and nextChangeAfter', () {
      expect(timeline.nextIndexAfter(seconds(0)), 0);
      expect(timeline.nextIndexAfter(seconds(3)), 1);
      expect(timeline.nextIndexAfter(seconds(7)), -1);
      expect(timeline.nextChangeAfter(seconds(0)), seconds(1));
      expect(timeline.nextChangeAfter(seconds(1.2)), seconds(2));
      expect(timeline.nextChangeAfter(seconds(3)), seconds(5));
      expect(timeline.nextChangeAfter(seconds(5.5)), seconds(6));
      expect(timeline.nextChangeAfter(seconds(7)), seconds(8));
      expect(timeline.nextChangeAfter(seconds(9)), isNull);
    });
  });

  test('parses in the background', () async {
    final sup = SupWriter()
      ..simpleSet(1)
      ..clear(2);
    final timeline = await parsePgsInBackground(sup.bytes());
    expect(timeline.sets.single.decode().single.width, 8);
  });
}
