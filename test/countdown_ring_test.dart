// The ring round a countdown button moves on in steps too small to see, and
// no more often than that takes; faded out it draws nothing, and the
// countdown goes on.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/progress_floating_button.dart';

void main() {
  Future<void> pump(WidgetTester tester, RestartableTimerController controller, {bool visible = true}) =>
      tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Center(child: ProgressFloatingButton(controller: controller, visible: visible)),
          ),
        ),
      );

  double ring(WidgetTester tester) =>
      tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).value!;

  /// The frames asked for while [time] passes in steps of 5 ms.
  Future<int> framesIn(WidgetTester tester, Duration time) async {
    const step = Duration(milliseconds: 5);
    var frames = 0;
    for (var at = Duration.zero; at < time; at += step) {
      await tester.binding.delayed(step);
      if (!tester.binding.hasScheduledFrame) continue;
      frames++;
      await tester.pump();
    }
    return frames;
  }

  testWidgets('half a minute is told ten times a second, and is up in time', (tester) async {
    var up = 0;
    final controller = RestartableTimerController(
      const Duration(seconds: 30),
      onTimeout: () => up++,
      keepsScreenOn: false,
    );
    await pump(tester, controller);
    controller.play();
    await tester.pumpAndSettle(const Duration(milliseconds: 1));

    expect(await framesIn(tester, const Duration(seconds: 15)), inInclusiveRange(145, 152));
    expect(ring(tester), closeTo(0.5, 0.01));
    await framesIn(tester, const Duration(milliseconds: 14500));
    expect(up, 0);
    await framesIn(tester, const Duration(milliseconds: 700));
    expect(up, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('faded out it draws nothing, and shown again it is where the countdown is', (tester) async {
    var up = 0;
    final controller = RestartableTimerController(
      const Duration(seconds: 10),
      onTimeout: () => up++,
      keepsScreenOn: false,
    );
    await pump(tester, controller);
    controller.play();
    await tester.pumpAndSettle(const Duration(milliseconds: 1));
    await pump(tester, controller, visible: false);
    await tester.pumpAndSettle(const Duration(milliseconds: 1));

    expect(await framesIn(tester, const Duration(seconds: 5)), 0);
    await pump(tester, controller);
    expect(ring(tester), closeTo(0.5, 0.05));

    await pump(tester, controller, visible: false);
    await framesIn(tester, const Duration(seconds: 6));
    expect(up, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('another time picked while it counts goes for the steps too', (tester) async {
    final controller = RestartableTimerController(const Duration(seconds: 60), keepsScreenOn: false);
    await pump(tester, controller);
    controller.play();
    controller.setDuration(const Duration(seconds: 3));
    controller.reset();
    await tester.pumpAndSettle(const Duration(milliseconds: 1));
    expect(await framesIn(tester, const Duration(seconds: 1)), greaterThan(25));
    await tester.pumpWidget(const SizedBox());
  });
}
