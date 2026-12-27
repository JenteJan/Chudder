// Back on Settings with a search typed in empties the search, wherever the
// selection is and however far the results are scrolled: the field is a row
// of the list, and a list drops the rows that are far out of sight.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/settings_search.dart';

import 'harness/screen_app.dart';

TextEditingController _typed(ScreenRender r) =>
    r.tester.widget<SettingsSearchField>(find.byType(SettingsSearchField, skipOffstage: false)).controller;

/// 'video' has more results than fit a window, and none of them a row of
/// shortcuts: those are wider than the list beside the page on a desktop.
Future<TextEditingController> _search(ScreenRender r) async {
  await r.open('/settings');
  final controller = _typed(r);
  await r.tester.enterText(
    find.descendant(of: find.byType(SettingsSearchField), matching: find.byType(TextField)),
    'video',
  );
  await r.settle();
  expect(controller.text, 'video');
  return controller;
}

void main() {
  const sizes = [ScreenSize.phone, ScreenSize.desktop];

  renderScreen('settings_back_clears_search', sizes: sizes, (r) async {
    final controller = await _search(r);
    await r.router.maybePopTop();
    await r.settle();
    expect(controller.text, isEmpty);
    expect(r.router.currentPath, contains('settings'), reason: 'and stays on the page');
  });

  renderScreen('settings_back_clears_search_scrolled', sizes: sizes, (r) async {
    final controller = await _search(r);
    // Let go of the field, as a tap or a scroll on the results does.
    FocusManager.instance.primaryFocus?.unfocus();
    await r.settle();
    final list = find.ancestor(of: find.byType(SettingsSearchField), matching: find.byType(Scrollable)).first;
    r.tester.state<ScrollableState>(list).position.jumpTo(3000);
    await r.settle();
    expect(
      find.byType(SettingsSearchField, skipOffstage: false),
      findsNothing,
      reason: 'far enough down for the list to have dropped the field',
    );
    await r.router.maybePopTop();
    await r.settle();
    expect(controller.text, isEmpty);
    expect(r.router.currentPath, contains('settings'), reason: 'and stays on the page');
  });
}
