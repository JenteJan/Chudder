// A remote on a library's own page: the search row, the filter chips (each
// its own chip now, the toggles among them), the page's actions as named
// chips, the grid and the side bar - every one reachable from where the page
// starts, in every look.
//
// The whole app round the page, from the screen renders' harness: the chips
// and actions read the library's real state, which needs a server.

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/library_search/widgets/library_filter_chips.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_items.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

void main() {
  renderScreen('library page dpad', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/dashboard');
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
    // Onto the first chip, the way up from the grid lands there.
    await press(r, LogicalKeyboardKey.arrowUp, 3);
    final walk = await walkDpad(r.tester);
    walk.expectAllReachable(within: find.byType(LibraryFilterChips));
    walk.expectAllReachable(within: find.byType(LibraryAppBar), except: {'TextField', 'Search'});
    // The library's own entry is the one lit on the bar, and a remote gets to it.
    expect(find.byType(ViewNavigationItem), findsWidgets);
    walk.expectAllReachable(within: find.byType(ViewNavigationItem));
  });
}
