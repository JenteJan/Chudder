import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'support/sup_writer.dart';

/// [bytes] through a scanner in chunks of [size].
List<Duration> scan(Uint8List bytes, int size) {
  final scanner = PgsStartScanner();
  for (var at = 0; at < bytes.length; at += size) {
    scanner.add(Uint8List.sublistView(bytes, at, (at + size).clamp(0, bytes.length)));
  }
  return scanner.starts;
}

List<Duration> parsed(Uint8List bytes) => [for (final set in PgsParser.parse(bytes).sets) set.start];

void main() {
  test('the same starts as the parser, however the bytes are cut', () {
    final sup = SupWriter()
      ..simpleSet(1.5)
      ..clear(3.25)
      // An acquisition point repeating the screen: no new start.
      ..simpleSet(5)
      ..simpleSet(6, state: PgsCompositionState.acquisitionPoint)
      // Moved: a new start without a clear.
      ..simpleSet(7, state: PgsCompositionState.acquisitionPoint, x: 300)
      ..clear(8)
      // Two at the same moment: one start.
      ..simpleSet(9, x: 1)
      ..simpleSet(9, x: 2)
      ..clear(10)
      // A new picture in the same object, within the epoch.
      ..simpleSet(11, width: 8)
      ..simpleSet(12, width: 12, state: PgsCompositionState.normal)
      ..clear(13);
    // Damage between sets is skipped over.
    sup.raw([1, 2, 3, 0x50]);
    final t = SupWriter.pts(20);
    sup
      ..pcs(t, objects: const [TestComposition(objectId: 0, x: 0, y: 0)])
      ..pds(t, {1: SupWriter.white})
      ..ods(t, id: 0, width: 300, height: 40, pixels: Uint8List(12000)..fillRange(0, 12000, 1), parts: 4)
      ..end(t)
      ..clear(21);
    final bytes = sup.bytes();
    final expected = parsed(bytes);
    expect(expected, hasLength(7));
    for (final size in [1, 2, 7, 13, 14, 100, 4096, bytes.length]) {
      expect(scan(bytes, size), expected, reason: 'chunks of $size');
    }
  });

  test('an object the epoch no longer has, or no palette, shows nothing', () {
    final sup = SupWriter()..simpleSet(1, objectId: 0);
    final t = SupWriter.pts(2);
    sup
      ..pcs(t, state: PgsCompositionState.epochStart, objects: const [TestComposition(objectId: 0, x: 0, y: 0)])
      ..end(t);
    expect(scan(sup.bytes(), 5), parsed(sup.bytes()));
    expect(scan(sup.bytes(), 5), [const Duration(seconds: 1)]);
  });

  test('a fade - the same picture recoloured - is the same line, not a new start', () {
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
    expect(scan(sup.bytes(), 64), [const Duration(seconds: 1)]);
  });
}
