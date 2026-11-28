// Wave 4 of the details pages and shared widgets, by remote: a sortable
// list's arrows stay pressable at the list's ends, so pressing "up" on the
// first row does not drop the remote's selection out of the list.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/sortable_item_list.dart';

import 'dpad_walk.dart';

void main() {
  testWidgets('sortable list: the end arrows keep the selection and change nothing', (tester) async {
    var items = ['One', 'Two', 'Three'];
    var reorders = 0;
    await pumpDpad(
      tester,
      child: StatefulBuilder(
        builder: (context, setState) => SortableItemList<String>(
          items: items,
          itemBuilder: (item) => Text(item),
          onIncludeChange: (_) {},
          onReorder: (updated) => setState(() {
            reorders++;
            items = updated;
          }),
        ),
      ),
    );

    // Every arrow is pressable, the ends included.
    final arrows = tester.widgetList<LookIconButton>(find.byType(LookIconButton)).toList();
    expect(arrows, hasLength(6));
    expect(arrows.every((arrow) => arrow.onTap != null), isTrue);

    // "Up" on the first row: selected, pressed, still selected, list as it was.
    final firstUp = find.byType(LookIconButton).first;
    Focus.of(tester.element(find.descendant(of: firstUp, matching: find.byType(Icon)).first)).requestFocus();
    await tester.pump();
    final before = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 200));
    expect(reorders, 0);
    expect(items, ['One', 'Two', 'Three']);
    expect(FocusManager.instance.primaryFocus, same(before));

    // "Down" on the first row still moves it.
    await tester.tap(find.byType(LookIconButton).at(1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(items, ['Two', 'One', 'Three']);

    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(SortableItemList<String>));
  });
}
