// A details page's overview, selected with a remote: the mark stands clear of
// the words instead of hugging them, and the words stay where they were.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/media/expanding_text.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';

import 'dpad_walk.dart';

void main() {
  testWidgets('the overview mark has room round the text', (tester) async {
    await pumpDpad(
      tester,
      child: Padding(
        padding: const EdgeInsets.all(48),
        child: ExpandingText(text: 'A long overview of the film. ' * 20),
      ),
    );
    final text = find.byType(ExpandingText);
    final before = tester.getRect(text);
    // The only stop on the page: the first press lands on it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused?.findAncestorWidgetOfExactType<ExpandingText>(), isNotNull, reason: 'the overview is selected');
    expect(tester.getRect(text), before, reason: 'the words keep their place');
    // The ring, or glass's glow: whichever the look marks focus with.
    final marks = find.descendant(
      of: text,
      matching: find.byWidgetPredicate((w) => w is FocusRing || w is LookFocusMark),
    );
    expect(marks, findsOneWidget);
    final ring = tester.getRect(marks);
    expect(ring.left, lessThan(before.left - 4));
    expect(ring.top, lessThan(before.top - 4));
    expect(ring.right, greaterThan(before.right + 4));
    expect(ring.bottom, greaterThan(before.bottom + 4));
  });
}
