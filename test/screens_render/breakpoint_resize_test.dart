// What crossing the phone breakpoint costs with every tab opened once.
//
// At 600 wide the page transitions change kind - the desktop's zoom on one
// side, the phone's slide on the other - and a transition of another kind
// round a page is a new parent for it: Home, with every tab opened in it,
// moved, and a moved subtree builds again everything in it that reads
// anything inherited - ~11,000 widgets in the tabs behind the one in front,
// in one frame. A page now keeps the kind it was opened with, and a hidden
// tab keeps still through it (HoldWhileHidden).
//
// Run on its own to see the numbers:
// flutter test test/screens_render/breakpoint_resize_test.dart

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/tab_stack.dart';
import 'package:chudder/screens/dashboard/dashboard_screen.dart';
import 'package:chudder/screens/home_screen.dart';

import 'harness/screen_app.dart';

Element _page(Type type) => find.byType(type, skipOffstage: false).evaluate().first;

/// Whether [element] is in a tab behind the one in front.
bool _inHiddenTab(Element element) {
  var hidden = false;
  element.visitAncestorElements((ancestor) {
    if (ancestor.widget is TabStack) {
      hidden = !Visibility.of(ancestor);
      return false;
    }
    return true;
  });
  return hidden;
}

void main() {
  renderScreen(
    'breakpoint resize: every tab opened, then across 600',
    sizes: const [ScreenSize.desktop],
    (r) async {
      await r.open('/dashboard', layoutFollowsWindow: true);
      for (final tab in [HomeTabs.library, HomeTabs.favorites, HomeTabs.search, HomeTabs.dashboard]) {
        showHomeTab(r.router, tab);
        r.tester.binding.scheduleFrame();
        await r.settle();
      }
      final dashboard = _page(DashboardScreen);
      final tabsBefore = find.byType(TabStack, skipOffstage: false).evaluate().toList();
      final start = r.tester.view.physicalSize;
      final ratio = r.tester.view.devicePixelRatio;

      var hiddenBuilds = 0;
      var allBuilds = 0;
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, _) {
        allBuilds++;
        if (_inHiddenTab(element)) hiddenBuilds++;
      };
      // Across the line and back, with a step on each side.
      final widths = <double>[640, 601, 599, 560, 599, 601, 640];
      final perStep = <String>[];
      try {
        for (final w in widths) {
          final before = allBuilds;
          final hiddenBefore = hiddenBuilds;
          r.tester.view.physicalSize = Size(w * ratio, start.height);
          await r.tester.pump(const Duration(milliseconds: 16));
          await r.tester.pump(const Duration(milliseconds: 16));
          perStep.add('$w: ${allBuilds - before} built, ${hiddenBuilds - hiddenBefore} in hidden tabs');
        }
      } finally {
        debugOnRebuildDirtyWidget = previous;
      }
      // ignore: avoid_print
      print('breakpoint resize:\n  ${perStep.join('\n  ')}');
      r.tester.view.physicalSize = start;
      await r.settle(rounds: 2);

      final tabsAfter = find.byType(TabStack, skipOffstage: false).evaluate().toList();
      expect(tabsBefore.every(tabsAfter.contains), isTrue, reason: 'a tab was built anew');
      expect(identical(_page(DashboardScreen), dashboard), isTrue,
          reason: 'the dashboard was built anew crossing the breakpoint');
      // The holds of the hidden tabs hear each step - a build each - and
      // nothing under them.
      expect(hiddenBuilds, lessThanOrEqualTo(widths.length * 4),
          reason: 'the hidden tabs were built again: ${perStep.join('; ')}');
    },
  );
}
