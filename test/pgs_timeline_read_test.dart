// A PGS track read the way the web reads it - on the UI thread, with no
// isolate - is read a step at a time with the event loop let in, and gives
// the same timeline as a read in one go.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/util/background_work.dart';

/// [count] lines of a large picture each, its data cut over several object
/// segments: about 200 KB a line. The pictures are never decoded here, so
/// their run-length data can be any bytes.
Uint8List _track(int count) {
  final out = BytesBuilder(copy: false);
  void segment(int type, int pts, List<int> body) => out
    ..add([
      0x50, 0x47, //
      (pts >> 24) & 0xff, (pts >> 16) & 0xff, (pts >> 8) & 0xff, pts & 0xff,
      0, 0, 0, 0,
      type,
      (body.length >> 8) & 0xff, body.length & 0xff,
    ])
    ..add(body);
  final part = Uint8List(65000)..fillRange(0, 65000, 1);
  for (var line = 0; line < count; line++) {
    for (final (start, on) in [(line * 4 + 1, true), (line * 4 + 3, false)]) {
      final pts = start * 90000;
      // 1920x1080, epoch start, palette 0, one object (or none) at 400, 800.
      segment(PgsSegmentType.presentation, pts, [
        0x07, 0x80, 0x04, 0x38, 0x10, 0, 0, on ? 0x80 : 0x00, 0, 0, //
        if (on) ...[1, 0, 0, 0, 0, 0x01, 0x90, 0x03, 0x20] else 0,
      ]);
      segment(PgsSegmentType.window, pts, [1, 0, 0x01, 0x90, 0x03, 0x20, 0x03, 0xe8, 0x00, 0xc8]);
      if (on) {
        segment(PgsSegmentType.palette, pts, [0, 0, 1, 235, 128, 128, 255]);
        const parts = 3;
        for (var i = 0; i < parts; i++) {
          final flags = (i == 0 ? 0x80 : 0) | (i == parts - 1 ? 0x40 : 0);
          const length = parts * 65000 + 4;
          segment(PgsSegmentType.object, pts, [
            0, 0, 0, flags, //
            if (i == 0) ...[(length >> 16) & 0xff, (length >> 8) & 0xff, length & 0xff, 0x03, 0xe8, 0x00, 0xc8],
            ...part,
          ]);
        }
      }
      segment(PgsSegmentType.end, pts, const []);
    }
  }
  return out.toBytes();
}

void main() {
  setUp(() => backgroundWorkInline = true);
  tearDown(() => backgroundWorkInline = false);

  test('a large track is read with the event loop let in, to the same timeline', () async {
    final sup = _track(210);
    expect(sup.length, greaterThan(36 * 1024 * 1024));

    var turns = 0;
    var done = false;
    void tick() {
      turns++;
      if (!done) Timer.run(tick);
    }

    Timer.run(tick);
    final timeline = await parsePgsTimelineInBackground(sup);
    done = true;

    final whole = PgsParser.parse(sup);
    expect(timeline.sets, hasLength(210));
    expect(
      [for (final set in timeline.sets) (set.start, set.end, set.objects.single.x, set.objects.single.rle.length)],
      [for (final set in whole.sets) (set.start, set.end, set.objects.single.x, set.objects.single.rle.length)],
    );
    // The event loop got in more than once while it was read.
    expect(turns, greaterThan(1));
  });
}
