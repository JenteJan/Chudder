import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/frame_rate_request.dart';

/// The screen's side of a [FrameRateRequest]: every mode change asked of it.
class _Screen {
  final calls = <String>[];

  late final request = FrameRateRequest(
    name: 'display mode',
    apply: (fps) async => calls.add('match $fps'),
    clear: () async => calls.add('clear'),
  );
}

void main() {
  const film = 23.976;
  const grace = FrameRateRequest.defaultGrace;

  test('a film asks for its rate once, however often its picture reports in', () {
    fakeAsync((async) {
      final screen = _Screen();
      screen.request.want(film);
      screen.request.want(film);
      screen.request.want(film);
      async.flushMicrotasks();
      expect(screen.calls, ['match $film']);
      expect(screen.request.held, film);
    });
  });

  // The stop between one episode and the next (or the player set up again
  // for it) let go of the mode, and the next episode asked for it again: the
  // television out of 24 Hz and back, a black moment each way.
  test('the next episode at the same rate keeps the mode through the stop between them', () {
    fakeAsync((async) {
      final screen = _Screen();
      screen.request.want(film);
      screen.request.release();
      async.elapse(const Duration(milliseconds: 1500));
      screen.request.want(film);
      async.elapse(grace * 3);
      expect(screen.calls, ['match $film']);
      expect(screen.request.held, film);
      expect(screen.request.releasing, isFalse);
    });
  });

  test('an intro skipped asks nothing of the screen', () {
    fakeAsync((async) {
      final screen = _Screen();
      screen.request.want(film);
      // A seek: the picture reports its size again, the rate the same.
      screen.request.want(film);
      async.elapse(grace * 2);
      expect(screen.calls, ['match $film']);
    });
  });

  test('a next episode at another rate switches once, straight away', () {
    fakeAsync((async) {
      final screen = _Screen();
      screen.request.want(film);
      screen.request.release();
      async.elapse(const Duration(seconds: 1));
      screen.request.want(25);
      screen.request.want(25);
      async.elapse(grace * 2);
      expect(screen.calls, ['match $film', 'match 25.0']);
      expect(screen.request.held, 25);
    });
  });

  test('closing the player gives the screen its own rate back once the grace is over', () {
    fakeAsync((async) {
      final screen = _Screen();
      screen.request.want(film);
      screen.request.release();
      async.elapse(grace - const Duration(milliseconds: 1));
      expect(screen.calls, ['match $film']);
      // A second stop (the wrapper's and the player's) does not restart the wait.
      screen.request.release();
      async.elapse(const Duration(milliseconds: 1));
      expect(screen.calls, ['match $film', 'clear']);
      expect(screen.request.held, isNull);
      async.elapse(grace * 2);
      expect(screen.calls, ['match $film', 'clear']);
    });
  });

  test('a film after the screen was given back asks for its rate again', () {
    fakeAsync((async) {
      final screen = _Screen();
      screen.request.want(film);
      screen.request.release();
      async.elapse(grace);
      screen.request.want(film);
      async.flushMicrotasks();
      expect(screen.calls, ['match $film', 'clear', 'match $film']);
    });
  });

  test('nothing held, nothing to let go', () {
    fakeAsync((async) {
      final screen = _Screen();
      screen.request.release();
      screen.request.want(0);
      async.elapse(grace * 2);
      expect(screen.calls, isEmpty);
    });
  });

  test('a screen that refuses is logged, not thrown', () {
    fakeAsync((async) {
      final request = FrameRateRequest(
        name: 'display mode',
        apply: (_) async => throw StateError('no mode'),
        clear: () async => throw StateError('no mode'),
      );
      request.want(film);
      request.release();
      async.elapse(grace);
      expect(request.held, isNull);
    });
  });
}
