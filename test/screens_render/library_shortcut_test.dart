// A library in the side bar opens on the Library tab, whichever tab is on
// screen: the tab and the library light together, one library is shown at a
// time, and Back goes to the Library tab's own page. It used to open on the
// tab on screen - Collections stacked on the dashboard - and lit the library
// alone.
//
// The Library tab's page and a library shown from it are one place: the
// library opens in place over the tab's page (a fade, not the zoom or the
// slide every other page opens with).
//
// And a library can be taken off the bar from its entry's menu - a right
// click, a long press - and put back from its card on the Library tab.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/providers/library_screen_provider.dart' show libraryScreenProvider;
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/saved_library_filters_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/library_pages.dart';
import 'package:chudder/routes/zoom_opening.dart';
import 'package:chudder/screens/dashboard/dashboard_screen.dart';
import 'package:chudder/screens/details_screens/person_detail_screen.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/library_search/widgets/library_filter_chips.dart';
import 'package:chudder/screens/shared/media/people_row.dart' show openPerson;
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';

import 'harness/screen_app.dart';

TabsRouter _tabs(ScreenRender r) => r.router.innerRouterOf<TabsRouter>(HomeRoute.name)!;

List<String?> _stackOf(ScreenRender r, HomeTabs tab) =>
    _tabs(r).stackRouterOfIndex(tab.index)?.stack.map((page) => page.name).toList() ?? const [];

/// The library page on top of the Library tab: what it was opened on.
List<String>? _libraryShown(ScreenRender r) {
  final top = _tabs(r).stackRouterOfIndex(HomeTabs.library.index)?.stackData.last;
  final args = top?.args;
  return args is LibrarySearchRouteArgs ? args.parentId : null;
}

final _rail = find.byKey(const Key('navigation_rail'));

Finder _entry(String label) => find.descendant(
  of: _rail,
  matching: find.byWidgetPredicate((widget) => widget is NavigationButton && widget.label == label),
);

List<String> _lit() => [
  for (final element
      in find
          .descendant(of: _rail, matching: find.byWidgetPredicate((w) => w is NavigationButton && w.selected))
          .evaluate())
    (element.widget as NavigationButton).label ?? '',
];

Future<void> _tapEntry(ScreenRender r, String label) async {
  await r.tester.tap(_entry(label).first);
  await r.settle();
}

Future<void> _showTab(ScreenRender r, HomeTabs tab) async {
  showHomeTab(r.router, tab);
  r.tester.binding.scheduleFrame();
  await r.settle();
}

/// The library page on screen, the one not under another page.
Finder get _shownGrid =>
    find.byWidgetPredicate((widget) => widget is LibrarySearchScreen && widget.parentId != null, skipOffstage: true);

void main() {
  renderScreen('library shortcut lands on the library tab', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');

    // From the dashboard.
    await _tapEntry(r, 'Collections');
    expect(_tabs(r).activeIndex, HomeTabs.library.index, reason: 'the Library tab is on screen');
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);
    expect(_libraryShown(r), ['lib-collections']);
    expect(_stackOf(r, HomeTabs.dashboard), [DashboardRoute.name], reason: 'nothing stacked on the dashboard');
    expect(r.router.stack.map((page) => page.name), [HomeRoute.name], reason: 'nothing over Home itself');
    expect(_lit(), unorderedEquals(['Libraries', 'Collections']), reason: 'the tab and the library light');
    expect(
      r.container.read(libraryScreenProvider).selectedViewModel?.id,
      'lib-collections',
      reason: 'the Library tab is on that library',
    );

    // The dashboard is the dashboard again.
    await _showTab(r, HomeTabs.dashboard);
    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(_shownGrid, findsNothing, reason: 'no library over the dashboard');
    expect(_lit(), ['Home']);

    // From Search, the same library: the Library tab as it was, nothing on
    // top of it.
    await _showTab(r, HomeTabs.search);
    await _tapEntry(r, 'Collections');
    expect(_tabs(r).activeIndex, HomeTabs.library.index);
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);
    expect(_stackOf(r, HomeTabs.search), [LibrarySearchRoute.name], reason: 'Search keeps only its own page');
    await _showTab(r, HomeTabs.search);
    expect(_lit(), ['Search']);
    await _showTab(r, HomeTabs.library);

    // A film opened from it, then the same library again: back to it.
    await r.push(DetailsRoute(id: 'boxset-0'));
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name, DetailsRoute.name]);
    expect(_lit(), unorderedEquals(['Libraries', 'Collections']), reason: 'a page from the library keeps it lit');
    await _tapEntry(r, 'Collections');
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);

    // Another library takes its place rather than stacking on it.
    await _tapEntry(r, 'Movies');
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);
    expect(_libraryShown(r), ['lib-movies']);
    expect(_lit(), unorderedEquals(['Libraries', 'Movies']));

    // A person opened from it is on no stack; the library still comes back.
    openPerson(r.tester.element(_shownGrid.last), Person(id: 'person-0', name: 'Somebody')).ignore();
    await r.settle();
    expect(find.byType(PersonDetailScreen), findsOneWidget);
    await _tapEntry(r, 'Movies');
    expect(find.byType(PersonDetailScreen), findsNothing, reason: 'back to the library, past the person');

    // Back: the Library tab's own page, on the library that was shown.
    await r.tester.binding.handlePopRoute();
    await r.settle();
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name]);
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(_lit(), ['Libraries']);
    expect(r.container.read(libraryScreenProvider).selectedViewModel?.id, 'lib-movies');

    // One genre of it, from its row's name: the bar's entry is the whole
    // library, not the genre again.
    await r.push(
      LibrarySearchRoute(
        parentId: const ['lib-movies'],
      ).withFilter(const LibraryFilterModel(recursive: true, genres: {'Drama': true})),
    );
    await _tapEntry(r, 'Movies');
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);
    final args = _tabs(r).stackRouterOfIndex(HomeTabs.library.index)!.stackData.last.args as LibrarySearchRouteArgs;
    expect(args.genres?.containsValue(true) ?? false, isFalse, reason: 'every film');
  });

  renderScreen('library shortcut opens in place', sizes: [ScreenSize.desktop, ScreenSize.phone], (r) async {
    await r.open('/dashboard');
    await _showTab(r, HomeTabs.library);
    expect(find.byType(LibraryScreen), findsOneWidget);

    // Part way in: the library's page fades in over the tab's own, which is
    // still there under it, without the zoom other pages open with.
    showLibraryOn(r, 'lib-movies');
    for (var i = 0; i < 10 && _grid('lib-movies').evaluate().isEmpty; i++) {
      await r.tester.pump(const Duration(milliseconds: 16));
    }
    await r.tester.pump(const Duration(milliseconds: 120));
    final grid = _grid('lib-movies');
    expect(grid, findsOneWidget);
    final route = ModalRoute.of(r.tester.element(grid))!;
    final fade = find
        .ancestor(of: grid, matching: find.byType(FadeTransition))
        .evaluate()
        .where((element) => ModalRoute.of(element) == route);
    expect(fade, isNotEmpty, reason: 'the library fades in');
    final opacity = (fade.first.widget as FadeTransition).opacity.value;
    expect(opacity, inExclusiveRange(0.05, 0.99), reason: 'part way, not a cut');
    final zoom = find
        .ancestor(of: grid, matching: find.byType(ZoomOpening))
        .evaluate()
        .where((element) => ModalRoute.of(element) == route);
    expect(zoom, isEmpty, reason: 'not the zoom of a page of its own');
    await r.settle();
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);

    // Library to library: one page shown, the other gone.
    showLibraryOn(r, 'lib-shows');
    await r.settle();
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);
    expect(_libraryShown(r), ['lib-shows']);
    expect(
      find.byWidgetPredicate((w) => w is LibrarySearchScreen && (w.parentId?.contains('lib-movies') ?? false)),
      findsNothing,
      reason: 'no stray library page left behind',
    );
  });

  // Library to library from the bar: the grid, its filters and the Library
  // tab's own page all follow the library pressed. The navigator updated the
  // shown page in place with the new library's arguments, and the page kept
  // the first library's search and chips.
  renderScreen('library shortcut switches library', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');

    /// The libraries the grid on screen searches, as its own provider has them.
    List<String> gridLibraries() {
      final chips = find.byType(LibraryFilterChips, skipOffstage: true).evaluate().toList();
      expect(chips, hasLength(1), reason: 'one library grid on screen');
      final provider = r.container.read(librarySearchProvider(chips.single.widget.key!));
      return provider.views.included.map((view) => view.id).toList();
    }

    String? tabLibrary() => r.container.read(libraryScreenProvider).selectedViewModel?.id;

    Future<void> expectShows(String library, String label) async {
      expect(_libraryShown(r), [library]);
      expect(gridLibraries(), [library], reason: 'the grid searches $label, not the library before');
      expect(tabLibrary(), library, reason: "the Library tab's page is on $label");
      expect(_lit(), unorderedEquals(['Libraries', label]));
    }

    // A then B, from the dashboard.
    await _tapEntry(r, 'Movies');
    await expectShows('lib-movies', 'Movies');
    await _tapEntry(r, 'Shows');
    await expectShows('lib-shows', 'Shows');

    // B then A, from the dashboard again.
    await _showTab(r, HomeTabs.dashboard);
    await _tapEntry(r, 'Movies');
    await expectShows('lib-movies', 'Movies');
    await _tapEntry(r, 'Shows');
    await expectShows('lib-shows', 'Shows');
    await _tapEntry(r, 'Movies');
    await expectShows('lib-movies', 'Movies');

    // Back: the tab's page, with the last one picked.
    await r.tester.binding.handlePopRoute();
    await r.settle();
    expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name]);
    expect(tabLibrary(), 'lib-movies');
    final row = r.tester.widget<LibraryRow>(find.byType(LibraryRow));
    expect(row.selectedView?.id, 'lib-movies', reason: 'its card is the one marked');
  });

  // From another tab the library is on screen from the Library tab's first
  // frame: the tab's own page never shows on the way. It came up first, and
  // the library faded in over it.
  renderScreen('library shortcut from another tab skips the overview', sizes: [ScreenSize.desktop, ScreenSize.phone], (
    r,
  ) async {
    await r.open('/dashboard');
    // The tab has been seen once, so its stack is there with its own page.
    await _showTab(r, HomeTabs.library);
    expect(find.byType(LibraryScreen), findsOneWidget);
    await _showTab(r, HomeTabs.dashboard);

    for (final library in ['lib-movies', 'lib-shows']) {
      showLibraryOn(r, library);
      var gridSeen = false;
      for (var frame = 0; frame < 40; frame++) {
        await r.tester.pump(const Duration(milliseconds: 16));
        expect(
          find.byType(LibraryScreen, skipOffstage: true),
          findsNothing,
          reason: "the Library tab's own page is never drawn on the way ($library, frame $frame)",
        );
        if (_grid(library).evaluate().isNotEmpty && _tabs(r).activeIndex == HomeTabs.library.index) {
          gridSeen = true;
          final grid = _grid(library);
          final route = ModalRoute.of(r.tester.element(grid))!;
          for (final fade in find.ancestor(of: grid, matching: find.byType(FadeTransition)).evaluate()) {
            if (ModalRoute.of(fade) != route) continue;
            expect((fade.widget as FadeTransition).opacity.value, 1, reason: 'whole from its first frame');
          }
        }
      }
      expect(gridSeen, isTrue);
      await r.settle();
      expect(_stackOf(r, HomeTabs.library), [LibraryRoute.name, LibrarySearchRoute.name]);
      expect(_libraryShown(r), [library]);
      // Back: the tab's page, drawn again.
      await r.tester.binding.handlePopRoute();
      await r.settle();
      expect(find.byType(LibraryScreen, skipOffstage: true), findsOneWidget);
      await _showTab(r, HomeTabs.dashboard);
    }

    // On the tab's own page it still opens in place, with its fade: see
    // 'library shortcut opens in place'.
  });

  renderScreen('a saved filter opens whole', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    final saved = LibraryFiltersModel(
      id: 'dutch',
      name: 'Dutch',
      isFavourite: false,
      ids: const ['lib-movies'],
      filter: const LibraryFilterModel(
        recursive: true,
        audioLanguages: {'nl': true},
        groupBy: GroupBy.dateAdded,
        hideEmptyShows: false,
      ),
    );
    r.container.read(savedLibraryFiltersProvider.notifier).save(saved);
    await r.settle();
    saved.navigateTo(r.tester.element(_rail)).ignore();
    await r.settle();
    final chips = find.byType(LibraryFilterChips, skipOffstage: true).evaluate();
    final filters = r.container.read(librarySearchProvider(chips.single.widget.key!)).filters;
    expect(filters.audioLanguages.included, ['nl']);
    expect(filters.groupBy, GroupBy.dateAdded);
    expect(filters.hideEmptyShows, isFalse);
  });

  renderScreen('library shortcut comes off the bar', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    await _tapEntry(r, 'Shows');
    expect(_libraryShown(r), ['lib-shows']);

    // Right click on the entry: the menu, and its remove.
    await r.tester.tap(_entry('Shows').first, buttons: kSecondaryButton);
    await r.settle();
    expect(find.text('Remove from sidebar'), findsOneWidget);
    await r.tester.tap(find.text('Remove from sidebar'), warnIfMissed: false);
    await r.settle();
    expect(_entry('Shows'), findsNothing, reason: 'taken off the bar');
    expect(r.container.read(barArrangementProvider(BarKind.desktop)).shows('${BarKeys.library}lib-shows'), isFalse);
    expect(r.container.read(barArrangementProvider(BarKind.television)).shows('${BarKeys.library}lib-shows'), isTrue, reason: 'a television has a bar of its own');
    // The library stays open, on the Library tab, which stays lit.
    expect(_libraryShown(r), ['lib-shows']);
    expect(_lit(), ['Libraries']);

    // Back on the Library tab's page, its card offers to put it back.
    await r.tester.binding.handlePopRoute();
    await r.settle();
    final card = find.descendant(of: find.byType(LibraryRow), matching: find.byKey(const Key('lib-shows')));
    await r.tester.tap(card, buttons: kSecondaryButton);
    await r.settle();
    await r.tester.tap(find.text('Add to sidebar'), warnIfMissed: false);
    await r.settle();
    expect(_entry('Shows'), findsOneWidget, reason: 'back on the bar');
    expect(r.container.read(barArrangementProvider(BarKind.desktop)).shows('${BarKeys.library}lib-shows'), isTrue);

    // A long press opens the same menu.
    await r.tester.longPress(_entry('Movies').first);
    await r.settle();
    await r.tester.tap(find.text('Remove from sidebar').last, warnIfMissed: false);
    await r.settle();
    expect(_entry('Movies'), findsNothing);
  });
}

Finder _grid(String library) =>
    find.byWidgetPredicate((widget) => widget is LibrarySearchScreen && (widget.parentId?.contains(library) ?? false));

/// What a library's entry does - in the side bar or a phone's drawer - without
/// a tap: the tap itself is the first test's.
void showLibraryOn(ScreenRender r, String library) =>
    showLibraryPage(r.router, LibrarySearchRoute(parentId: [library]));
