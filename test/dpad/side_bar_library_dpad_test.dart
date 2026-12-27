// A remote on the side bar's libraries: OK on one opens it on the Library
// tab; OK held (or the menu key) opens its menu, whose "Remove from sidebar"
// takes it off the bar with the selection left on the bar; and the Library
// tab's card of that library puts it back, from its own menu held open the
// same way. Every entry of the bar and of the Library tab's page stays within
// reach.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/screens/shared/look_style.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

final _rail = find.byKey(const Key('navigation_rail'));

Finder _entry(String label) => find.descendant(
  of: _rail,
  matching: find.byWidgetPredicate((widget) => widget is NavigationButton && widget.label == label),
);

/// The selection on the entry [label] of the bar.
Future<void> _onEntry(ScreenRender r, String label) async {
  focusNodeIn(_entry(label)).requestFocus();
  await r.settle(rounds: 2);
}

/// The entry the selection is drawn on, if it is drawn on the bar.
Iterable<String?> _ringed() => find
    .descendant(of: _rail, matching: find.byWidgetPredicate((widget) => widget is LookFocusMark && widget.visible))
    .evaluate()
    .map((mark) => mark.findAncestorWidgetOfExactType<NavigationButton>()?.label);

/// OK held down for a long press, as a remote sends it.
Future<void> _holdOk(ScreenRender r) async {
  await r.tester.sendKeyDownEvent(LogicalKeyboardKey.select);
  await r.tester.pump(const Duration(milliseconds: 700));
  await r.tester.sendKeyUpEvent(LogicalKeyboardKey.select);
  await r.settle();
}

/// The row [text] of the sheet open now, pressed with OK.
Future<void> _pickRow(ScreenRender r, String text) async {
  final row = find.text(text);
  expect(row, findsOneWidget, reason: '"$text" offered');
  focusNodeIn(find.ancestor(of: row, matching: find.byType(LookButton)).first).requestFocus();
  await r.settle(rounds: 2);
  await press(r, LogicalKeyboardKey.select);
  await r.settle();
}

void main() {
  renderScreen('side bar library dpad', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/dashboard');
    final tabs = r.router.innerRouterOf<TabsRouter>(HomeRoute.name)!;

    // OK on Movies: the Library tab, with Movies shown.
    await _onEntry(r, 'Movies');
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    expect(tabs.activeIndex, HomeTabs.library.index);
    expect(tabs.stackRouterOfIndex(HomeTabs.library.index)!.stack.map((page) => page.name), [
      LibraryRoute.name,
      LibrarySearchRoute.name,
    ]);
    // The selection is on the page now, and the bar draws none of its own.
    await press(r, LogicalKeyboardKey.arrowRight);
    final onPage = FocusManager.instance.primaryFocus!.context!;
    expect(find.descendant(of: _rail, matching: find.byWidget(onPage.widget)), findsNothing);
    expect(_ringed(), isEmpty, reason: 'the entry let go of the selection');

    // OK held on Shows: its menu, not the library.
    await _onEntry(r, 'Shows');
    await _holdOk(r);
    expect((tabs.stackRouterOfIndex(HomeTabs.library.index)!.stackData.last.args as LibrarySearchRouteArgs).parentId, [
      'lib-movies',
    ], reason: 'a long OK opens no library');
    await _pickRow(r, 'Remove from sidebar');
    expect(_entry('Shows'), findsNothing, reason: 'taken off the bar');
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(
      focused != null && find.descendant(of: _rail, matching: find.byWidget(focused.widget)).evaluate().isNotEmpty,
      isTrue,
      reason: 'the selection stays on the bar',
    );

    // Held open and closed again, the entry's next OK opens the library: the
    // release went to the menu, and the entry took that OK for its own.
    await _onEntry(r, 'Collections');
    await _holdOk(r);
    expect(find.text('Remove from sidebar'), findsOneWidget);
    await r.tester.binding.handlePopRoute();
    await r.settle();
    await _onEntry(r, 'Collections');
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    expect((tabs.stackRouterOfIndex(HomeTabs.library.index)!.stackData.last.args as LibrarySearchRouteArgs).parentId, [
      'lib-collections',
    ], reason: 'one OK, right after the menu');

    // The menu key on Collections: the same menu.
    await _onEntry(r, 'Collections');
    await press(r, LogicalKeyboardKey.contextMenu);
    await r.settle();
    expect(find.text('Remove from sidebar'), findsOneWidget);
    await r.tester.binding.handlePopRoute();
    await r.settle();
    expect(_entry('Collections'), findsOneWidget, reason: 'closing the menu leaves it');

    // Every entry of the bar can be reached.
    await _onEntry(r, 'Movies');
    final barWalk = await walkDpad(r.tester);
    barWalk.expectAllReachable(within: _rail);

    // The Library tab's own page: Shows's card, its menu held open, puts it
    // back on the bar.
    showHomeTab(r.router, HomeTabs.library);
    await r.settle();
    showHomeTab(r.router, HomeTabs.library);
    await r.settle();
    expect(find.byType(LibraryScreen), findsOneWidget);
    final card = find.descendant(of: find.byType(LibraryRow), matching: find.byKey(const Key('lib-shows')));
    focusNodeIn(card).requestFocus();
    await r.settle(rounds: 2);
    await _holdOk(r);
    await _pickRow(r, 'Add to sidebar');
    expect(_entry('Shows'), findsOneWidget, reason: 'back on the bar');
    expect(r.container.read(barArrangementProvider(BarKind.television)).shows('${BarKeys.library}lib-shows'), isTrue);

    // And everything on the Library tab's page is within reach.
    focusNodeIn(card).requestFocus();
    await r.settle(rounds: 2);
    final pageWalk = await walkDpad(r.tester);
    pageWalk.expectAllReachable(within: find.byType(LibraryRow));
  });
}
