// A run of quick seeks goes to mpv as one exact seek, keyframe seeks to the
// newest target while the pressing goes on, and one exact seek at the end -
// never as a queue of exact seeks that each throw the last one away.

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/scrub_seeker.dart';

/// A player whose seeks take [exactTakes] / [keyframeTakes] to land.
class _Player {
  _Player({required this.exactTakes, required this.keyframeTakes});

  final Duration exactTakes;
  final Duration keyframeTakes;
  final sent = <(int, SeekPrecision)>[];

  ScrubSeeker seeker() => ScrubSeeker(
    send: (target, precision) async => sent.add((target.inSeconds, precision)),
    landed: (target, precision, abandoned) async {
      final takes = precision == SeekPrecision.exact
          ? exactTakes
          : keyframeTakes;
      final end = clock.now().add(takes);
      // Polled, as LibMPV asks mpv.
      while (clock.now().isBefore(end) && !abandoned()) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
    },
  );
}

void main() {
  const ms = Duration(milliseconds: 1);

  test('a single press is one exact seek, and the run ends', () {
    fakeAsync((async) {
      final player = _Player(exactTakes: ms * 400, keyframeTakes: ms * 80);
      final seeker = player.seeker();
      seeker.scrub(const Duration(seconds: 70));
      expect(seeker.target, const Duration(seconds: 70));
      async.elapse(const Duration(seconds: 2));
      expect(player.sent, [(70, SeekPrecision.exact)]);
      expect(seeker.active, isFalse);
    }, initialTime: DateTime(2026));
  });

  test(
    'ten presses 100 ms apart: keyframe seeks to the newest, then one exact seek to the last',
    () {
      fakeAsync((async) {
        final player = _Player(exactTakes: ms * 1500, keyframeTakes: ms * 150);
        final seeker = player.seeker();
        for (var i = 0; i < 10; i++) {
          seeker.scrub(Duration(seconds: 100 + 10 * i));
          async.elapse(ms * 100);
        }
        expect(seeker.target, const Duration(seconds: 190));
        async.elapse(const Duration(seconds: 3));
        final sent = player.sent;
        expect(sent.first, (100, SeekPrecision.exact));
        expect(sent.last, (190, SeekPrecision.exact));
        // Only the newest each time: fewer seeks than presses, none exact in between.
        expect(sent.length, lessThan(10));
        expect(
          sent
              .sublist(1, sent.length - 1)
              .every((s) => s.$2 == SeekPrecision.keyframe),
          isTrue,
        );
        // Each keyframe seek went to a newer target than the one before.
        for (var i = 1; i < sent.length - 1; i++) {
          expect(sent[i].$1, greaterThan(sent[i - 1].$1));
        }
        expect(seeker.active, isFalse);
      }, initialTime: DateTime(2026));
    },
  );

  test('an exact seek still decoding is given up for the next press', () {
    fakeAsync((async) {
      final player = _Player(
        exactTakes: const Duration(seconds: 3),
        keyframeTakes: ms * 100,
      );
      final seeker = player.seeker();
      seeker.scrub(const Duration(seconds: 100));
      async.elapse(ms * 200);
      seeker.scrub(const Duration(seconds: 110));
      // Not three seconds later, when the first would have landed.
      async.elapse(ms * 100);
      expect(player.sent, [
        (100, SeekPrecision.exact),
        (110, SeekPrecision.keyframe),
      ]);
      async.elapse(const Duration(seconds: 5));
      expect(player.sent.last, (110, SeekPrecision.exact));
    }, initialTime: DateTime(2026));
  });

  test(
    'cancel ends the run without another seek, and the next run starts exact',
    () {
      fakeAsync((async) {
        final player = _Player(exactTakes: ms * 300, keyframeTakes: ms * 100);
        final seeker = player.seeker();
        seeker.scrub(const Duration(seconds: 10));
        async.elapse(ms * 50);
        seeker.scrub(const Duration(seconds: 20));
        seeker.cancel();
        expect(seeker.active, isFalse);
        async.elapse(const Duration(seconds: 2));
        expect(player.sent, [(10, SeekPrecision.exact)]);
        seeker.scrub(const Duration(seconds: 30));
        async.elapse(const Duration(seconds: 2));
        expect(player.sent.last, (30, SeekPrecision.exact));
        expect(seeker.active, isFalse);
      }, initialTime: DateTime(2026));
    },
  );
}
