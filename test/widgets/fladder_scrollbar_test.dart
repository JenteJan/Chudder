import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/fladder_scrollbar.dart';

/// The library grid's thumb for touch and remote layouts: it has to follow the
/// list without rebuilding it, drag the list when held, and stay out of a
/// remote's way.
void main() {
  Future<ScrollController> pump(
    WidgetTester tester, {
    void Function()? onBuild,
  }) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FladderScrollbar(
            controller: controller,
            child: Builder(
              builder: (context) {
                onBuild?.call();
                return ListView.builder(
                  controller: controller,
                  itemCount: 200,
                  itemBuilder: (context, index) => SizedBox(
                    height: 50,
                    child: TextButton(
                      onPressed: () {},
                      child: Text('Item $index'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    return controller;
  }

  testWidgets('scrolling repaints the thumb without rebuilding the list', (
    tester,
  ) async {
    var builds = 0;
    final controller = await pump(tester, onBuild: () => builds++);
    final before = builds;
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    expect(builds, before);
  });

  testWidgets('dragging the thumb scrolls the list', (tester) async {
    final controller = await pump(tester);
    // A small scroll first shows the thumb, which hides when idle.
    controller.jumpTo(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final size = tester.getSize(find.byType(Scaffold));
    final gesture = await tester.startGesture(Offset(size.width - 3, 4));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(1000));
  });

  testWidgets('the bar takes no focus from a remote', (tester) async {
    await pump(tester);
    Focus.of(tester.element(find.text('Item 0'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focused),
        matching: find.text('Item 1'),
      ),
      findsOneWidget,
    );
  });
}
