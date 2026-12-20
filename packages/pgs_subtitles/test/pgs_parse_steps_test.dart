import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'support/sup_writer.dart';

/// Everything a timeline holds, to compare two of them.
List<Object?> _describe(PgsTimeline timeline) => [
  for (final set in timeline.sets)
    [
      set.start,
      set.end,
      set.canvasWidth,
      set.canvasHeight,
      for (final object in set.objects)
        [object.objectId, object.x, object.y, object.width, object.height, object.cropX, object.cropY, object.rle],
    ],
];

PgsTimeline _stepped(Uint8List bytes, {bool mergeRepeats = true, bool clipToWindows = false}) {
  final parse = PgsParse(bytes, mergeRepeats: mergeRepeats, clipToWindows: clipToWindows);
  for (final _ in parse.steps()) {}
  return parse.result;
}

/// An object segment written by hand: [SupWriter.segment] spreads its body
/// into a list, too slow for tens of megabytes.
void _rawSegment(SupWriter writer, int type, int pts, Uint8List body) {
  writer
    ..raw([
      0x50, 0x47, //
      (pts >> 24) & 0xff, (pts >> 16) & 0xff, (pts >> 8) & 0xff, pts & 0xff,
      0, 0, 0, 0,
      type,
      (body.length >> 8) & 0xff, body.length & 0xff,
    ])
    ..raw(body);
}

/// A film's worth of large pictures, about [megabytes] in all, each object
/// cut into the largest segments PGS allows.
Uint8List _largeTrack(int megabytes) {
  const width = 1000, height = 200;
  // Every pixel another colour than the last: the run-length code gains
  // nothing, so the object is as large as it gets.
  final pixels = Uint8List(width * height);
  for (var i = 0; i < pixels.length; i++) {
    pixels[i] = 1 + i % 3;
  }
  final rle = encodePgsRle(pixels, width, height);
  final writer = SupWriter();
  var size = 0;
  for (var line = 0; size < megabytes * 1024 * 1024; line++) {
    final t = SupWriter.pts(line * 4.0 + 1);
    writer
      ..pcs(t, objects: [const TestComposition(objectId: 0, x: 400, y: 800)])
      ..wds(t, [(0, 400, 800, width, height)])
      ..pds(t, {1: SupWriter.white, 2: SupWriter.white, 3: SupWriter.white});
    final length = rle.length + 4;
    const chunk = 65000;
    for (var from = 0; from < rle.length; from += chunk) {
      final to = (from + chunk).clamp(0, rle.length);
      final first = from == 0;
      final last = to == rle.length;
      _rawSegment(
        writer,
        PgsSegmentType.object,
        t,
        Uint8List.fromList([
          0, 0, 0, (first ? 0x80 : 0) | (last ? 0x40 : 0), //
          if (first) ...[(length >> 16) & 0xff, (length >> 8) & 0xff, length & 0xff, 0x03, 0xe8, 0x00, 0xc8],
          ...rle.sublist(from, to),
        ]),
      );
    }
    writer
      ..end(t)
      ..clear(line * 4.0 + 3);
    size += rle.length + 200;
  }
  return writer.bytes();
}

void main() {
  group('a stepped read gives the same timeline', () {
    final fixtures = <String, Uint8List Function()>{
      'a few lines': () =>
          (SupWriter()
                ..simpleSet(1)
                ..clear(2)
                ..simpleSet(3, x: 200, width: 16, height: 8, color: 2)
                ..simpleSet(5, x: 300, state: PgsCompositionState.normal)
                ..clear(6))
              .bytes(),
      'an object over several segments': () {
        final writer = SupWriter();
        final t = SupWriter.pts(1);
        writer
          ..pcs(t, objects: [const TestComposition(objectId: 3, x: 10, y: 20)])
          ..wds(t, [(0, 10, 20, 64, 32)])
          ..pds(t, {1: SupWriter.white})
          ..ods(t, id: 3, width: 64, height: 32, pixels: Uint8List(64 * 32)..fillRange(0, 64 * 32, 1), parts: 3)
          ..end(t)
          ..clear(2);
        return writer.bytes();
      },
      'damage between the lines': () {
        final writer = SupWriter()..simpleSet(1);
        writer.raw(List.filled(200 * 1024, 0x50));
        writer
          ..clear(2)
          ..raw([1, 2, 3])
          ..simpleSet(3)
          ..clear(4);
        return writer.bytes();
      },
      'cut short': () {
        final bytes =
            (SupWriter()
                  ..simpleSet(1)
                  ..clear(2)
                  ..simpleSet(3))
                .bytes();
        return Uint8List.sublistView(bytes, 0, bytes.length - 5);
      },
      'repeats': () =>
          (SupWriter()
                ..simpleSet(1)
                ..simpleSet(2, state: PgsCompositionState.acquisitionPoint)
                ..clear(3))
              .bytes(),
    };

    for (final MapEntry(key: name, value: bytes) in fixtures.entries) {
      test(name, () {
        final sup = bytes();
        for (final merge in [true, false]) {
          for (final clip in [true, false]) {
            expect(
              _describe(_stepped(sup, mergeRepeats: merge, clipToWindows: clip)),
              _describe(PgsParser.parse(sup, mergeRepeats: merge, clipToWindows: clip)),
            );
          }
        }
        expect(_stepped(sup).sets, isNotEmpty);
      });
    }
  });

  test('a long stretch of damage is looked through a piece at a time', () {
    final writer = SupWriter()..simpleSet(1);
    writer.raw(Uint8List(1024 * 1024));
    writer
      ..simpleSet(3, x: 200)
      ..clear(4);
    final parse = PgsParse(writer.bytes());
    final steps = parse.steps().length;
    // 1 MB of zeros in 64 KB pieces, besides the segments themselves.
    expect(steps, greaterThanOrEqualTo(16));
    expect(parse.result.sets, hasLength(2));
  });

  test('a large track is read in short steps', () {
    final sup = _largeTrack(40);
    final parse = PgsParse(sup);
    var steps = 0;
    var longest = Duration.zero;
    final total = Stopwatch()..start();
    final watch = Stopwatch()..start();
    for (final _ in parse.steps()) {
      steps++;
      if (watch.elapsed > longest) longest = watch.elapsed;
      watch.reset();
    }
    total.stop();
    final timeline = parse.result;
    // ignore: avoid_print
    print(
      'PGS ${(sup.length / 1024 / 1024).toStringAsFixed(1)} MB: $steps steps, '
      'longest ${longest.inMicroseconds} us, all ${total.elapsedMilliseconds} ms, ${timeline.sets.length} lines',
    );
    // Step count, not wall time: a timing limit flakes on a busy machine.
    // The printed longest step is the number to watch.
    expect(steps, greaterThan(600));
    expect(_describe(timeline), _describe(PgsParser.parse(sup)));
  });
}
