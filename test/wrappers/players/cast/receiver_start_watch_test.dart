// When a receiver that says nothing is asked for its item again.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/receiver_start_watch.dart';

void main() {
  /// The seconds at which it was asked again, and when it was given up on.
  (List<int>, int?) run({
    required bool? Function(int second) server,
    bool Function(int second)? linkDown,
    int? startsAt,
    int seconds = 400,
  }) => fakeAsync((async) {
    final asks = <int>[];
    int? gaveUp;
    var now = 0;
    final watch = ReceiverStartWatch(
      ask: () {
        asks.add(now);
        return true;
      },
      giveUp: () => gaveUp = now,
      serverAnswers: () => switch (server(now)) {
        final answers? => Future.value(answers),
        null => null,
      },
      linkDown: () => linkDown?.call(now) ?? false,
    )..begin();
    for (; now < seconds; now++) {
      if (now == startsAt) watch.stop();
      async.elapse(const Duration(seconds: 1));
    }
    watch.stop();
    return (asks, gaveUp);
  });

  test('a server that comes back decides', () {
    final (asks, gaveUp) = run(server: (s) => s < 1 || s > 20, startsAt: 60);
    expect(asks.first, inInclusiveRange(21, 24));
    expect(asks, hasLength(2));
    expect(gaveUp, isNull);
  });

  test('a receiver that is slow with the server there is asked once more, and given up on in time', () {
    final (asks, gaveUp) = run(server: (_) => true);
    expect(asks.first, inInclusiveRange(20, 23));
    expect(asks, hasLength(2));
    expect(gaveUp, inInclusiveRange(50, 54));
    expect(run(server: (_) => true, startsAt: 19).$1, isEmpty);
  });

  test('with the server out of sight it goes by steps, for some minutes', () {
    final (asks, gaveUp) = run(server: (_) => false);
    expect(asks.first, inInclusiveRange(8, 11));
    expect(asks.length, inInclusiveRange(7, 10));
    expect(gaveUp, inInclusiveRange(238, 246));
  });

  test('nothing goes out over a link that is down', () {
    final (asks, _) = run(server: (_) => false, linkDown: (s) => s < 60, startsAt: 65);
    expect(asks, [greaterThanOrEqualTo(60)]);
  });
}
