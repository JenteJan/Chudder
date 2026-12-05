// A film's ⋯ menu on its own page, opened with the remote: no "Show details"
// for the page you are on, and the selection visibly on an entry as it opens.
// test/dpad/dialog_first_entry_dpad_test.dart covers entries that come late.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/look_button.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('details_menu', sizes: [ScreenSize.tv], (r) async {
    await r.open('/details?id=movie-0');
    final more = find.byTooltip('More options');
    expect(more, findsWidgets);
    // The button's own node, as a remote reaches it, and select pressed on it.
    final inMore = find.descendant(of: more.first, matching: find.byType(Focus)).evaluate().toSet();
    FocusManager.instance.rootScope.descendants
        .firstWhere((node) => inMore.contains(node.context) && node.canRequestFocus && !node.skipTraversal)
        .requestFocus();
    await r.settle(rounds: 2);
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    await r.capture('details_menu_open');

    expect(find.text('Favorite'), findsOneWidget, reason: 'the menu is open');
    expect(find.text('Show details'), findsNothing, reason: 'the page it would open is this one');
    final focused = FocusManager.instance.primaryFocus;
    expect(
      focused?.context?.findAncestorWidgetOfExactType<LookButton>(),
      isNotNull,
      reason: 'the selection is on an entry that shows it, not on $focused',
    );
  });
}
