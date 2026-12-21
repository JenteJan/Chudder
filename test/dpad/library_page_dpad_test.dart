// A remote on a library's own page: the search row, the filter chips (each
// its own chip now, the toggles among them), the page's actions as named
// chips, the grid and the side bar - every one reachable from where the page
// starts, in every look.
//
// The whole app round the page, from the screen renders' harness: the chips
// and actions read the library's real state, which needs a server.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/library_search/widgets/library_filter_chips.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_items.dart';
import 'package:chudder/util/global_rect.dart';
import 'package:chudder/widgets/shared/anchored_popover.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

/// The page's actions, under the filter chips.
Finder get _actions => find.descendant(of: find.byType(LibraryAppBar), matching: find.byType(Wrap)).last;

Rect _rect(Element element) => (element.renderObject! as RenderBox).localToGlobal(Offset.zero) & element.size!;

String _name(Element button) => find
    .descendant(of: find.byElementPredicate((element) => identical(element, button)), matching: find.byType(Text))
    .evaluate()
    .map((element) => (element.widget as Text).data)
    .join(' ');

/// What the button that has the selection says.
String? _focusedName() {
  Element? button;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((ancestor) {
    if (ancestor.widget is LookButton) button = ancestor;
    return button == null;
  });
  return button == null ? null : _name(button!);
}

void main() {
  renderScreen('library page dpad', sizes: const [ScreenSize.tv, ScreenSize.tvSmall], (r) async {
    await r.open('/dashboard');
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
    // Onto the first chip, the way up from the grid lands there.
    await press(r, LogicalKeyboardKey.arrowUp, 3);
    // Along each of the two rows and back, a press at a time: right is the
    // next one on the line, never the row or the search field above, however
    // close together the lines are.
    for (final row in [find.byType(LibraryFilterChips), _actions]) {
      final buttons = [
        for (final element in find.descendant(of: row, matching: find.byType(LookButton)).evaluate())
          if ((element.widget as LookButton).onTap != null) element,
      ]..sort((a, b) => _rect(a).left.compareTo(_rect(b).left));
      expect(buttons.length, greaterThan(2));
      final names = buttons.map(_name).toList();
      focusNodeIn(find.byElementPredicate((element) => identical(element, buttons.first))).requestFocus();
      await r.settle(rounds: 2);
      final along = [_focusedName()];
      for (var i = 1; i < 3; i++) {
        await press(r, LogicalKeyboardKey.arrowRight);
        along.add(_focusedName());
      }
      await press(r, LogicalKeyboardKey.arrowLeft);
      along.add(_focusedName());
      expect(along, [...names.take(3), names[1]]);
    }
    await press(r, LogicalKeyboardKey.arrowLeft);

    final walk = await walkDpad(r.tester);
    walk.expectAllReachable(within: find.byType(LibraryFilterChips));
    walk.expectAllReachable(within: find.byType(LibraryAppBar), except: {'TextField', 'Search'});
    // The library's own entry is the one lit on the bar, and a remote gets to it.
    expect(find.byType(ViewNavigationItem), findsWidgets);
    walk.expectAllReachable(within: find.byType(ViewNavigationItem));

    // Every chip's menu opens inside the screen, wherever along the row its
    // chip is, and down goes through it one choice at a time.
    final screen = Offset.zero & (r.tester.view.physicalSize / r.tester.view.devicePixelRatio);
    final chips = find.descendant(of: find.byType(LibraryFilterChips), matching: find.byType(AnchoredPopover));
    var walked = 0;
    for (final chip in chips.evaluate().toList()) {
      final button = find.descendant(
        of: find.byElementPredicate((element) => identical(element, chip)),
        matching: find.byType(LookButton),
      );
      if (r.tester.widget<LookButton>(button.first).onTap == null) continue;
      focusNodeIn(button.first).requestFocus();
      await r.settle(rounds: 2);
      await press(r, LogicalKeyboardKey.select);
      await r.settle(rounds: 2);
      final options = find.byType(PopoverOption).evaluate().toList();
      if (options.isNotEmpty) {
        for (final option in options) {
          final rect = globalRectOf(option.renderObject)!;
          expect(rect.left >= screen.left && rect.right <= screen.right, isTrue, reason: '${_name(chip)}: $rect');
        }
        final names = options.map(_name).toList();
        final start = names.indexOf(_focusedName() ?? '');
        if (start >= 0) {
          final seen = [_focusedName()];
          for (var i = start + 1; i < names.length; i++) {
            await press(r, LogicalKeyboardKey.arrowDown);
            seen.add(_focusedName());
          }
          expect(seen, names.sublist(start), reason: 'one press, one choice');
          if (seen.length > 3) walked++;
        }
      }
      await press(r, LogicalKeyboardKey.escape);
      await r.settle(rounds: 2);
    }
    expect(walked, greaterThan(0), reason: 'the sort menu at least');
  });
}
