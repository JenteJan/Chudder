// The Search tab's field, typed into and then covered: an item opened from
// the search, a page deeper from there, back to the item, and back to the
// search. Only pressing the tab asks to type again.
//
// On a phone the keyboard came up over the item, and again on the way back
// to the search: a covered page hands its last focus back once it is on top
// again, and the field was built anew - running its first-build focus - each
// time the back arrow beside it came or went.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';

import 'harness/screen_app.dart';

/// Every field, the covered pages' too.
Finder get _fields => find.byType(EditableText, skipOffstage: false);

bool _fieldFocused() => _fields.evaluate().any((element) => (element.widget as EditableText).focusNode.hasFocus);

/// The search page's own field: the first one, under everything else.
State get _searchField => (_fields.evaluate().first as StatefulElement).state;

StackRouter _searchStack(ScreenRender r) =>
    r.router.innerRouterOf<TabsRouter>(HomeRoute.name)!.stackRouterOfIndex(HomeTabs.search.index)!;

/// How the item is opened, with the keyboard still up.
enum _Open {
  /// A suggestion under the field, picked.
  suggestion,

  /// A result tapped: a finger on a poster leaves the field its focus.
  result,
}

void main() {
  for (final open in _Open.values) {
    renderScreen(
      'search_field_covered ${open.name}',
      sizes: [ScreenSize.phone, if (open == _Open.result) ScreenSize.desktop],
      (r) => _goDeeperAndBack(r, open),
    );
  }
}

Future<void> _goDeeperAndBack(ScreenRender r, _Open open) async {
  await r.open('/search');
  final field = _searchField;
  await r.tester.tap(find.byType(TextField).first);
  await r.tester.enterText(find.byType(TextField).first, 'the');
  await r.settle(rounds: 16);
  expect(_fieldFocused(), isTrue, reason: 'typing in the field');

  Iterable<String> shows() =>
      r.tester.testTextInput.log.map((call) => call.method).where((method) => method == 'TextInput.show');

  switch (open) {
    case _Open.suggestion:
      // The suggestion, not the poster of the same name: the grid follows
      // the typing too.
      final suggestion = find.text('The Lantern Keeper').evaluate().firstWhere(
        (element) => element.findAncestorWidgetOfExactType<PosterWidget>() == null,
      );
      await r.tester.tap(find.byElementPredicate((element) => element == suggestion), warnIfMissed: false);
    case _Open.result:
      unawaited(_searchStack(r).push(DetailsRoute(id: 'movie-0')));
  }
  await r.settle();
  expect(_searchStack(r).topRoute.name, DetailsRoute.name, reason: 'the item is open');
  expect(_fieldFocused(), isFalse, reason: 'the field is under the item');
  r.tester.testTextInput.log.clear();

  // Deeper, then back to the item.
  unawaited(_searchStack(r).push(DetailsRoute(id: 'person-0')));
  await r.settle();
  await r.tester.binding.handlePopRoute();
  await r.settle();
  expect(_searchStack(r).stack, hasLength(2), reason: 'back on the item');
  expect(_fieldFocused(), isFalse, reason: 'the covered field took the selection back');
  expect(shows(), isEmpty, reason: 'the keyboard came up over the item');

  // Back to the search itself: the page and its results, no keyboard.
  await r.tester.binding.handlePopRoute();
  await r.settle();
  expect(_searchStack(r).topRoute.name, LibrarySearchRoute.name);
  expect(identical(_searchField, field), isTrue, reason: 'the field was built anew on the way');
  expect(_fieldFocused(), isFalse, reason: 'back on the search is not asking to type');
  expect(shows(), isEmpty, reason: 'the keyboard came up on the way back to the search');

  // Pressing the tab is asking to type, as before.
  showHomeTab(r.router, HomeTabs.search);
  r.tester.binding.scheduleFrame();
  await r.settle();
  expect(_fieldFocused(), isTrue, reason: 'pressing Search gives the field the selection');
}
