// Down at the last row of a grid whose next page is on its way: the selection
// waits there for it, and goes on into it, instead of leaving for what stands
// below the grid only until the page is in.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/shared/grid_focus_traveler.dart';

import 'dpad_walk.dart';

void main() {
  testWidgets('down waits for the next page, and leaves the grid at its real end', (tester) async {
    final items = ValueNotifier(8);
    addTearDown(items.dispose);
    var coming = true;
    await tester.pumpWidget(
      dpadApp(
        child: FocusTraversalGroup(
          policy: GlobalFallbackTraversalPolicy(),
          child: ValueListenableBuilder(
            valueListenable: items,
            builder: (context, count, _) => CustomScrollView(
              slivers: [
                GridFocusTraveler(
                  itemCount: count,
                  itemKey: ValueKey.new,
                  moreComing: () => coming,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisExtent: 100),
                  itemBuilder: (context, _, index) =>
                      TextButton(key: ValueKey('item $index'), onPressed: () {}, child: Text('item $index')),
                ),
                SliverToBoxAdapter(child: TextButton(onPressed: () {}, child: const Text('studio'))),
              ],
            ),
          ),
        ),
      ),
    );
    String? selected() => (find
            .descendant(of: find.byWidget(FocusManager.instance.primaryFocus!.context!.widget), matching: find.byType(Text))
            .evaluate()
            .firstOrNull
            ?.widget as Text?)
        ?.data;
    Future<void> down() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 100));
    }

    focusNodeIn(find.byKey(const ValueKey('item 5'))).requestFocus();
    await tester.pump();
    await down();
    expect(selected(), 'item 5', reason: 'more is on its way');

    items.value = 12;
    coming = false;
    await tester.pump();
    await down();
    expect(selected(), 'item 9');
    await down();
    expect(selected(), 'studio', reason: 'nothing more is coming');
  });
}
