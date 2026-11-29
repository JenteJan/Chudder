// A list of options in a dialog, on a phone on its side: more rows than fit,
// and a finger drags the list to the last of them. Wrapped in the dialog's
// own scroll view, the list had no height to scroll in and the drag only
// glowed.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/option_dialogue.dart';

import '../dpad/dpad_walk.dart';

void main() {
  testWidgets('dragging the options reaches the last one', (tester) async {
    final items = [for (var i = 0; i < 30; i++) 'Option $i'];
    String? tapped;
    await openDpad(
      tester,
      (context) => openMultiSelectOptions<String>(
        context,
        label: 'Theme mode',
        selected: const [],
        items: items,
        itemBuilder: (item, selected, onTap) => ListTile(
          title: Text(item),
          onTap: () {
            tapped = item;
            onTap();
          },
        ),
      ),
      size: const Size(800, 360),
    );
    expect(find.text('Option 29').hitTestable(), findsNothing, reason: 'below the fold to begin with');

    await tester.drag(find.text('Option 3'), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.text('Option 29').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Option 29'));
    await tester.pump();
    expect(tapped, 'Option 29');
  });
}
