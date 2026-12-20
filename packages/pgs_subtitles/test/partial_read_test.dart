import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'support/sup_writer.dart';
import 'support/vobsub_writer.dart';

/// A track still being downloaded is read as far as it has come: the lines
/// it holds whole show while the rest arrives.
void main() {
  Duration ms(int value) => Duration(milliseconds: value);

  group('DVD (Matroska) cut short', () {
    // Three clusters of one line each, at 1 s, 3 s and 5 s, a second long.
    final file = matroska(
      clusters: [
        for (final at in [1000, 3000, 5000]) (at, blockGroup(1, 0, spu([1, 1, 2, 2], 2), duration: 1000)),
      ],
    );

    test('every cut reads without an error, and never more than the whole file has', () {
      final whole = parseVobSub(file);
      expect(whole.sets.map((set) => set.start), [ms(1000), ms(3000), ms(5000)]);
      var before = 0;
      for (var length = 0; length <= file.length; length++) {
        final part = parseVobSubPrefix(Uint8List.sublistView(file, 0, length));
        expect(part.sets.length, greaterThanOrEqualTo(before), reason: 'cut at $length');
        expect(part.sets.length, lessThanOrEqualTo(whole.sets.length));
        for (var i = 0; i < part.sets.length; i++) {
          expect(part.sets[i].start, whole.sets[i].start, reason: 'cut at $length');
          expect(part.sets[i].end, whole.sets[i].end, reason: 'cut at $length');
        }
        before = part.sets.length;
      }
      expect(before, 3);
    });

    test('a cut in the third cluster: the first two lines are read', () {
      final cut = Uint8List.sublistView(file, 0, file.length - 6);
      final part = parseVobSubPrefix(cut);
      expect(part.sets.map((set) => set.start), [ms(1000), ms(3000)]);
      expect(part.sets.first.objects.single.decode().width, 2);
      // The whole file's reader still refuses it.
      expect(() => parseVobSub(cut), throwsFormatException);
    });

    test('clusters of unknown size, cut short, read the same way', () {
      final open = matroska(
        unknownClusterSize: true,
        clusters: [
          for (final at in [1000, 3000]) (at, blockGroup(1, 0, spu([1, 1, 2, 2], 2), duration: 1000)),
        ],
      );
      expect(parseVobSubPrefix(Uint8List.sublistView(open, 0, open.length - 3)).sets.map((set) => set.start), [
        ms(1000),
      ]);
      expect(parseVobSubPrefix(open).sets, hasLength(2));
    });

    test('before the track header is in: nothing yet', () {
      expect(parseVobSubPrefix(Uint8List.sublistView(file, 0, 40)).isEmpty, isTrue);
      expect(parseVobSubPrefix(Uint8List(0)).isEmpty, isTrue);
    });
  });

  group('PGS cut short', () {
    final sup = (SupWriter()
          ..simpleSet(1, x: 300, y: 950, width: 6, height: 2)
          ..clear(2)
          ..simpleSet(3, x: 300, y: 950, width: 6, height: 2)
          ..clear(4))
        .bytes();

    test('settled: a line whose end has not come in yet is left out, not shown for good', () {
      final whole = PgsParser.parse(sup);
      expect(whole.sets, hasLength(2));
      var before = 0;
      for (var length = 0; length <= sup.length; length++) {
        final part = PgsParser.parse(Uint8List.sublistView(sup, 0, length)).settled;
        expect(part.sets.every((set) => set.end != null), isTrue, reason: 'cut at $length');
        expect(part.sets.length, greaterThanOrEqualTo(before));
        for (var i = 0; i < part.sets.length; i++) {
          expect(part.sets[i].end, whole.sets[i].end);
        }
        before = part.sets.length;
      }
      expect(before, 2);
    });

    test('a whole stream ending on a line with no end keeps it', () {
      final open = (SupWriter()..simpleSet(1, x: 0, y: 0, width: 2, height: 2)).bytes();
      final timeline = PgsParser.parse(open);
      expect(timeline.sets.single.end, isNull);
      expect(timeline.settled.isEmpty, isTrue);
    });
  });
}
