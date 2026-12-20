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

  test('a film asks for its rate once, however often its picture reports in', () async {
    final screen = _Screen();
    await screen.request.want(film);
    await screen.request.want(film);
    await screen.request.want(film);
    expect(screen.calls, ['match $film']);
    expect(screen.request.held, film);
  });

  // Nothing between items lets go: the next episode at the same rate asks
  // nothing of the screen, where the stop between them used to drop the
  // television out of 24 Hz and back.
  test('the next episode at the same rate asks nothing of the screen', () async {
    final screen = _Screen();
    await screen.request.want(film);
    await screen.request.want(film);
    expect(screen.calls, ['match $film']);
  });

  test('a next episode at another rate switches once, straight to it', () async {
    final screen = _Screen();
    await screen.request.want(film);
    await screen.request.want(25);
    await screen.request.want(25);
    expect(screen.calls, ['match $film', 'match 25.0']);
    expect(screen.request.held, 25);
  });

  test('the end of the session gives the screen its own rate back at once, once', () async {
    final screen = _Screen();
    await screen.request.want(film);
    await screen.request.release();
    await screen.request.release();
    expect(screen.calls, ['match $film', 'clear']);
    expect(screen.request.held, isNull);
  });

  test('a film after the session ended asks for its rate again', () async {
    final screen = _Screen();
    await screen.request.want(film);
    await screen.request.release();
    await screen.request.want(film);
    expect(screen.calls, ['match $film', 'clear', 'match $film']);
  });

  test('nothing held, nothing to let go', () async {
    final screen = _Screen();
    await screen.request.release();
    await screen.request.leftApp();
    await screen.request.backInApp();
    await screen.request.want(0);
    expect(screen.calls, isEmpty);
  });

  test('a screen that refuses is logged, not thrown', () async {
    final request = FrameRateRequest(
      name: 'display mode',
      apply: (_) async => throw StateError('no mode'),
      clear: () async => throw StateError('no mode'),
    );
    await request.want(film);
    await request.release();
    expect(request.held, isNull);
  });

  group('leaving the app', () {
    test('a film left open behind the launcher lets go at once and asks again when the app is back', () async {
      final screen = _Screen();
      await screen.request.want(film);
      await screen.request.leftApp();
      expect(screen.calls, ['match $film', 'clear']);
      expect(screen.request.parked, film);
      // Hidden then paused: the second is nothing new.
      await screen.request.leftApp();
      await screen.request.backInApp();
      expect(screen.calls, ['match $film', 'clear', 'match $film']);
      expect(screen.request.held, film);
    });

    test('a rate wanted while away is only noted, and asked for on return', () async {
      final screen = _Screen();
      await screen.request.leftApp();
      await screen.request.want(film);
      expect(screen.calls, isEmpty);
      await screen.request.backInApp();
      expect(screen.calls, ['match $film']);
    });

    test('the session ended while away: nothing comes back', () async {
      final screen = _Screen();
      await screen.request.want(film);
      await screen.request.leftApp();
      await screen.request.release();
      await screen.request.backInApp();
      expect(screen.calls, ['match $film', 'clear']);
      expect(screen.request.held, isNull);
    });
  });
}
