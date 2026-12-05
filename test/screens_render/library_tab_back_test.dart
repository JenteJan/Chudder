// A library opened from the side bar, a collection opened from it, then
// Back: the library is on screen again and its own entry is the lit one, and
// a press off the grid's left edge lands on that entry.
//
// On the television Back landed with Home lit - auto_route takes the query
// off every page of a stack when one is popped, and the entry was found by
// the address - and Left off the grid went to Home.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_bar.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('library_tab_back', sizes: [ScreenSize.tv], (r) async {
    await r.open('/dashboard');
    final collections = ViewModel.createEmpty('lib-collections', CollectionType.boxsets);
    await r.push(LibrarySearchRoute(parentId: [collections.id]).withFilter(collections.collectionType.defaultFilters));

    // The bar over the pages; Home keeps a drawer of its own out of sight.
    final lit = find.descendant(
      of: find.byKey(const Key('navigation_rail')),
      matching: find.byWidgetPredicate((widget) => widget is NavigationButton && widget.selected),
    );
    String litLabel() => r.tester.widget<NavigationButton>(lit).label ?? '';
    expect(lit, findsOneWidget);
    expect(litLabel(), 'Collections', reason: 'the library opened from the bar is lit');

    await r.push(DetailsRoute(id: 'boxset-0'));
    // The remote's Back, as Android hands it over.
    await r.tester.binding.handlePopRoute();
    await r.settle();

    expect(r.router.topRoute.name, LibrarySearchRoute.name, reason: 'back on the library');
    expect(lit, findsOneWidget, reason: 'one entry lit');
    expect(litLabel(), 'Collections', reason: 'still the library, not Home');

    // A poster of the grid takes the selection; Left off its edge goes to
    // the library's entry, not to the top of the bar.
    final poster = find.text('The Northlight Collection');
    expect(poster, findsWidgets);
    Focus.of(r.tester.element(poster.first)).requestFocus();
    await r.settle(rounds: 2);
    for (var i = 0; i < 6 && !(chromeNavBarNode?.hasPrimaryFocus ?? false); i++) {
      await press(r, LogicalKeyboardKey.arrowLeft);
    }
    expect(chromeNavBarNode?.hasPrimaryFocus, isTrue, reason: 'Left lands on the lit entry');
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(
      focused?.findAncestorWidgetOfExactType<NavigationButton>()?.label,
      'Collections',
      reason: 'which is the library\'s',
    );
  });
}
