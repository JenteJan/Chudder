// A collection is a page like a film's: opened on the tab it was opened
// from, kept on that tab's stack, and opened with the same transition. The
// Collections library in the side bar is the Library tab's.
//
// Reported as collections "stacking on top of the dashboard" and opening
// with a different transition on a Mac than on Windows.

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/nested_details_screen.dart';
import 'package:chudder/routes/zoom_opening.dart';
import 'package:chudder/screens/collections/open_containing_collection.dart';
import 'package:chudder/screens/dashboard/dashboard_screen.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';

import 'harness/screen_app.dart';

List<String?> _stackOf(ScreenRender r, HomeTabs tab) => r.router
    .innerRouterOf<TabsRouter>(HomeRoute.name)!
    .stackRouterOfIndex(tab.index)!
    .stack
    .map((page) => page.name)
    .toList();

/// The page with [id] that is on screen: not a tab out of sight.
Finder _shownDetails(String id) => find.byWidgetPredicate((widget) => widget is DetailsScreen && widget.id == id);

Future<void> _showTab(ScreenRender r, HomeTabs tab) async {
  showHomeTab(r.router, tab);
  r.tester.binding.scheduleFrame();
  await r.settle();
}

/// The page [id] part way into its opening, pushed by [push].
Future<Route<dynamic>> _midOpening(ScreenRender r, String id, VoidCallback push) async {
  push();
  for (var i = 0; i < 10 && _shownDetails(id).evaluate().isEmpty; i++) {
    await r.tester.pump(const Duration(milliseconds: 16));
  }
  await r.tester.pump(const Duration(milliseconds: 100));
  expect(_shownDetails(id), findsOneWidget, reason: '$id is opening');
  return ModalRoute.of(r.tester.element(_shownDetails(id)))!;
}

/// Whether [route] - the page [id]'s - opens with the app's zoom: Home has one
/// of its own further up, so it is the page's route that must hold one.
bool _zoomsOpen(ScreenRender r, String id, Route<dynamic> route) => find
    .ancestor(of: _shownDetails(id), matching: find.byType(ZoomOpening))
    .evaluate()
    .any((zoom) => ModalRoute.of(zoom) == route);

void main() {
  renderScreen('collection stays on its tab', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    // "Go to collection", from a page on the dashboard.
    openCollection(r.tester.element(find.byType(DashboardScreen)), 'boxset-0');
    await r.settle();
    expect(_stackOf(r, HomeTabs.dashboard), [DashboardRoute.name, DetailsRoute.name]);
    expect(r.router.stack.map((page) => page.name), [HomeRoute.name], reason: 'nothing over Home itself');
    expect(_shownDetails('boxset-0'), findsOneWidget);

    // Search shows its own stack, and nothing of the dashboard's.
    await _showTab(r, HomeTabs.search);
    expect(_shownDetails('boxset-0'), findsNothing, reason: 'the collection does not show on Search');
    expect(find.byType(LibrarySearchScreen), findsOneWidget);
    expect(_stackOf(r, HomeTabs.search), [LibrarySearchRoute.name]);

    // Opened from the bar - the root router - while on Search, it is
    // Search's: the bar opens pages on the tab on screen.
    r.router.push(DetailsRoute(id: 'boxset-0'));
    await r.settle();
    expect(_stackOf(r, HomeTabs.search), [LibrarySearchRoute.name, DetailsRoute.name]);
    expect(r.router.stack.map((page) => page.name), [HomeRoute.name]);

    // Back on Home: Home's own history, as it was left.
    await _showTab(r, HomeTabs.dashboard);
    expect(_shownDetails('boxset-0'), findsOneWidget);
    expect(_stackOf(r, HomeTabs.dashboard), [DashboardRoute.name, DetailsRoute.name]);

    // Pressing the tab on screen again takes it back to its own page, and
    // leaves Search's pages alone.
    await _showTab(r, HomeTabs.dashboard);
    expect(_stackOf(r, HomeTabs.dashboard), [DashboardRoute.name]);
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(_stackOf(r, HomeTabs.search), [LibrarySearchRoute.name, DetailsRoute.name]);
  });

  renderScreen('library from the bar opens on the Library tab', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    final entry = find.byWidgetPredicate((widget) => widget is NavigationButton && widget.label == 'Collections');
    await r.tester.tap(entry.first);
    await r.settle();
    // The Library tab's, not the dashboard's: the libraries live there.
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);
    expect(_stackOf(r, HomeTabs.dashboard), [DashboardRoute.name]);
    expect(r.router.stack.map((page) => page.name), [HomeRoute.name]);

    await _showTab(r, HomeTabs.search);
    // Only Search's own page is on screen.
    expect(find.byType(LibrarySearchScreen), findsOneWidget);
    expect(_stackOf(r, HomeTabs.search), [LibrarySearchRoute.name]);

    // The dashboard, once, is the dashboard: no collection over it.
    await _showTab(r, HomeTabs.dashboard);
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(_stackOf(r, HomeTabs.dashboard), [DashboardRoute.name]);
  });

  renderScreen('collection opens like a film', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    final dashboard = r.tester.element(find.byType(DashboardScreen));

    final collection = await _midOpening(r, 'boxset-0', () => openCollection(dashboard, 'boxset-0'));
    expect(_zoomsOpen(r, 'boxset-0', collection), isTrue, reason: 'the collection zooms open');
    final collectionNavigator = collection.navigator;
    await r.settle();
    await _showTab(r, HomeTabs.dashboard);

    final film = await _midOpening(r, 'movie-1', () => dashboard.router.push(DetailsRoute(id: 'movie-1')));
    expect(_zoomsOpen(r, 'movie-1', film), isTrue, reason: 'the film zooms open');
    expect(collection.runtimeType, film.runtimeType, reason: 'the same kind of route');
    expect(collectionNavigator, same(film.navigator), reason: 'on the same navigator: the tab\'s');
    await r.settle();
  });
}
