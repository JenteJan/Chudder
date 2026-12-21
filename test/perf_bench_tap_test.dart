// The bench's tap: a click as a person makes it, on what is really there.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/perf_bench/bench_steps.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/input_detector.dart';

Widget _app({required VoidCallback onTap, required List<String> inputs, bool covered = false}) => MaterialApp(
      home: InputDetector(
        isDesktop: true,
        htpcMode: false,
        child: (input, _) {
          inputs.add(input.name);
          return Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                height: 300,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: FocusButton(
                        key: const Key('target'),
                        onTap: onTap,
                        onLongPress: () {},
                        child: const ColoredBox(color: Colors.red),
                      ),
                    ),
                    if (covered)
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {},
                          child: const SizedBox.expand(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

void main() {
  testWidgets('a tap on a desktop is a mouse click and leaves the app in pointer mode', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      var taps = 0;
      final inputs = <String>[];
      await tester.pumpWidget(_app(onTap: () => taps++, inputs: inputs));
      final box = tester.renderObject<RenderBox>(find.byKey(const Key('target')));

      expect(benchTap(box), isNull);
      await tester.pumpAndSettle();
      expect(benchTap(box, at: const Offset(0.5, 0.3)), isNull);
      await tester.pumpAndSettle();

      expect(taps, 2);
      expect(inputs.toSet(), {'pointer'}, reason: 'the first tap switched the app to touch');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a tap on something covered says so and clicks nothing', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_app(onTap: () => taps++, inputs: [], covered: true));
    final box = tester.renderObject<RenderBox>(find.byKey(const Key('target')));

    expect(benchTap(box), contains('covered by'));
    await tester.pumpAndSettle();
    expect(taps, 0);
  });
}
