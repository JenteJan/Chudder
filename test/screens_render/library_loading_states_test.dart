// A library page while it loads: no "nothing here" before the first page has
// been asked for, and the filter chips that wait on lists from the server keep
// their place in the row instead of pushing the rest along when they land.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/library_filter_chips.dart';
import 'package:chudder/screens/shared/media/components/poster_image.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('library loading states', sizes: const [ScreenSize.desktop], (r) async {
    const filterLists = {'genresGet', 'studiosGet', 'yearsGet', 'itemsFilters2Get'};
    r.cat.responseDelay = (endpoint, _) => switch (endpoint) {
          'itemsGet' => const Duration(milliseconds: 600),
          _ when filterLists.contains(endpoint) => const Duration(seconds: 3),
          _ => null,
        };
    await r.open('/dashboard');
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));

    // The first page is still out: loading, not empty.
    expect(find.text('No items to show'), findsNothing);

    Rect chip(String label) =>
        r.tester.getRect(find.descendant(of: find.byType(LibraryFilterChips), matching: find.text(label)).first);

    // The genre chip's place is held, and the chips after it already stand
    // where they will stay.
    expect(find.descendant(of: find.byType(LibraryFilterChips), matching: find.text('Genres')), findsOneWidget);
    final watched = chip('Watched');

    // The answers are timers on the test's clock: four seconds of it.
    await r.settle(rounds: 40);
    expect(find.descendant(of: find.byType(LibraryFilterChips), matching: find.text('Genres')), findsOneWidget);
    expect(find.text('No items to show'), findsNothing, reason: 'the library has films');
    expect(find.byType(PosterImage), findsWidgets, reason: 'the films are in');
    expect(find.byTooltip('Play items'), findsOneWidget, reason: 'with films, there is something to play');
    expect(chip('Watched').left, closeTo(watched.left, 1), reason: 'the lists arriving moved the row');
  });
}
