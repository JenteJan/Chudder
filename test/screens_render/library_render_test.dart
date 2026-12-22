// The Library tab, and a library's own page: the search and filter bar with
// its chips, sort and letter strip over the grid, and the same page as a list.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';

import 'harness/screen_app.dart';

void main() {
  renderScreen('library_tab', (r) async {
    await r.open('/libraries');
    await r.capture('library_tab');
  });

  renderScreen('library_grid', (r) async {
    await r.open('/dashboard');
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
    expect(find.text('Deep Field'), findsWidgets);
    await r.capture('library_grid');
  });

  renderScreen('library_list', (r) async {
    await r.open('/dashboard', overrides: [libraryViewTypeProvider.overrideWith((ref) => LibraryViewTypes.list)]);
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
    await r.capture('library_list');
  });

  renderScreen('library_shows', (r) async {
    await r.open('/dashboard');
    await r.push(LibrarySearchRoute(parentId: const ['lib-shows']));
    await r.capture('library_shows');
  });
}
