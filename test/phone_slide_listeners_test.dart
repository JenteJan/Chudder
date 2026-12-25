// The phone's page slide is built again for every frame of it, and leaves
// nothing listening behind on the page's animation.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/page_transition.dart';

class _Counted extends AnimationController {
  _Counted({required super.vsync, super.duration});

  int statusListeners = 0;

  @override
  void addStatusListener(AnimationStatusListener listener) {
    statusListeners++;
    super.addStatusListener(listener);
  }

  @override
  void removeStatusListener(AnimationStatusListener listener) {
    statusListeners--;
    super.removeStatusListener(listener);
  }
}

void main() {
  testWidgets('it eases in and out as before, with no more listeners at the end than at the start', (tester) async {
    final animation = _Counted(vsync: tester, duration: appPageDuration);
    addTearDown(animation.dispose);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) =>
                appPageTransition(context, animation, kAlwaysDismissedAnimation, const SizedBox()),
          ),
        ),
      ),
    );
    double left() => tester.widget<SlideTransition>(find.byType(SlideTransition)).position.value.dx;
    final before = animation.statusListeners;

    animation.forward();
    await tester.pump();
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(left(), moreOrLessEquals(1 - Curves.easeOutCubic.transform(animation.value)));
    }
    await tester.pumpAndSettle();
    expect(left(), 0);

    animation.reverse();
    await tester.pump();
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(left(), moreOrLessEquals(1 - Curves.easeInCubic.transform(animation.value)));
    }
    await tester.pumpAndSettle();
    expect(left(), 1);
    expect(animation.statusListeners, before);
  });
}
