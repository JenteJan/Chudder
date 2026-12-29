// The page of a library on the Library tab arranged by whoever uses it: its
// rows moved and taken off, each library on its own, from the page for it and
// from the rows themselves; a label as a row, with only what is in that
// library; and nothing asked of the server for rows that are off the page.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/library_screen_provider.dart' show libraryScreenProvider;
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/arrange/arrange_screen.dart';
import 'package:chudder/screens/arrange/home_row_menu.dart';
import 'package:chudder/screens/dashboard/dashboard_rows.dart';
import 'package:chudder/screens/labels/label_row.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';

import 'harness/screen_app.dart';

const _films = (id: 'lib-movies', type: CollectionType.movies);

Arrangement _arrangement(ScreenRender r) => r.container.read(arrangementProvider);

List<String> _shown(ScreenRender r, LibraryKey library) => [
  for (final place in r.container.read(libraryRowsProvider(library)))
    if (place.shown) place.key,
];

List<String> _drawn(ScreenRender r) => r.tester.widget<HomeRowsDrawn>(find.byType(HomeRowsDrawn).last).keys;

int _asked(ScreenRender r, String name) => r.cat.requests.where((request) => '$request'.contains(name)).length;

LibraryKey _other(ScreenRender r) =>
    r.container.read(arrangedLibrariesProvider).firstWhere((view) => view.id != _films.id).libraryKey;

void main() {
  renderScreen('library page: its rows follow, and no other library with them', (r) async {
    await r.open('/libraries');
    await r.settle();
    final usual = _drawn(r);
    expect(usual, containsAllInOrder([LibraryRowKeys.latest, LibraryRowKeys.genres]));
    expect(usual.last, LibraryRowKeys.genres, reason: 'as it always was');
    await r.capture('library_page_usual');

    final places = r.container.read(libraryRowsProvider(_films));
    _arrangement(r).setLibrary(
      _films,
      places.beside(LibraryRowKeys.genres, LibraryRowKeys.carryOn, after: false).withShown(LibraryRowKeys.latest, false),
    );
    await r.settle();
    expect(_drawn(r).first, LibraryRowKeys.genres);
    expect(_drawn(r), isNot(contains(LibraryRowKeys.latest)));
    expect(_shown(r, _other(r)), contains(LibraryRowKeys.latest));
    await r.capture('library_page_arranged');

    _arrangement(r).resetLibrary(_films);
    await r.settle();
    expect(_drawn(r), usual);
  });

  renderScreen('library page: arranged from its own button', (r) async {
    await r.open('/libraries');
    await r.settle();
    final button = find.text('Arrange this page');
    // Along the row of buttons, as a finger would, until it is whole in view.
    final width = r.tester.view.physicalSize.width / r.tester.view.devicePixelRatio;
    final along = find.ancestor(of: find.text('Show full library'), matching: find.byType(Scrollable)).first;
    final row = r.tester.getCenter(along);
    for (var i = 0; i < 10 && (button.evaluate().isEmpty || r.tester.getRect(button).right > width - 24); i++) {
      await r.tester.dragFrom(row, const Offset(-120, 0));
      await r.settle(rounds: 3);
    }
    await r.tester.tap(button);
    await r.settle();
    expect(find.byType(ArrangeScreen), findsOneWidget);
    expect(find.textContaining('What Movies shows'), findsOneWidget);
    expect(find.text('Highly rated, not watched yet'), findsWidgets);
    await r.capture('library_arrange');

    // Another library, with an arrangement of its own.
    final other = _other(r);
    final name = r.container.read(arrangedLibrariesProvider).firstWhere((view) => view.id == other.id).name;
    await r.tester.tap(find.widgetWithText(LookChip, name));
    await r.settle();
    expect(find.textContaining('What $name shows'), findsOneWidget);

    // And as one for all of them.
    _arrangement(r).setLibrary(
      other,
      r.container.read(libraryRowsProvider(other)).withShown(LibraryRowKeys.favourites, false),
    );
    await r.settle();
    final all = find.text('Use for all libraries');
    expect(await r.scrollTo(all), isTrue);
    await r.scroll(120);
    await r.tester.tap(all.last, warnIfMissed: false);
    await r.settle();
    expect(_shown(r, _films), isNot(contains(LibraryRowKeys.favourites)));
    expect(_shown(r, _films), contains(LibraryRowKeys.suggestions), reason: 'what the other has none of stays');
  });

  renderScreen('library page: a label shows only what is in the library', (r) async {
    await r.open('/libraries');
    final labels = r.container.read(labelsProvider.notifier);
    final id = labels.create('Halloween', icon: 'ghost');
    final show = r.cat.all.firstWhere((item) => item.type == BaseItemKind.series).id!;
    labels.setItems(id, ['movie-0', show, 'movie-1'], inside: true);
    await r.settle();
    expect(find.byType(LabelRow, skipOffstage: false), findsNothing, reason: 'only once it is put there');

    _arrangement(r).setLibrary(
      _films,
      r.container
          .read(libraryRowsProvider(_films))
          .withShown('l:$id', true)
          .beside('l:$id', LibraryRowKeys.carryOn, after: false),
    );
    await r.settle(rounds: 12);
    final row = find.descendant(
      of: find.byType(LabelRow, skipOffstage: false),
      matching: find.byType(PosterRow, skipOffstage: false),
      skipOffstage: false,
    );
    expect(row, findsOneWidget);
    expect({for (final item in r.tester.widget<PosterRow>(row).posters) item.id}, {'movie-0', 'movie-1'});
    await r.capture('library_page_label');
  });

  renderScreen('library page: a row by its own menu', sizes: [ScreenSize.phone, ScreenSize.desktop], (r) async {
    await r.open('/libraries');
    await r.settle();
    final second = _drawn(r)[1];
    final menu = find.byWidgetPredicate((widget) => widget is HomeRowMenu && widget.rowKey == second);
    expect(await r.scrollTo(menu), isTrue);
    await r.tester.tap(menu.first, warnIfMissed: false);
    await r.settle();
    expect(find.text('Arrange this page'), findsWidgets);
    await r.tester.tap(find.text('Move up').last);
    await r.settle();
    expect(_drawn(r).first, second);
    await r.tester.tap(menu.first, warnIfMissed: false);
    await r.settle();
    await r.tester.tap(find.text('Remove from this page').last);
    await r.settle();
    expect(_drawn(r), isNot(contains(second)));
    expect(find.textContaining('no longer on this page'), findsOneWidget);
    expect(r.container.read(homeSettingsProvider).homeRows, isEmpty, reason: 'Home is as it was');
  });

  renderScreen('library page: what is off it is not asked for, until it is back', sizes: [ScreenSize.desktop], (
    r,
  ) async {
    await r.open('/dashboard');
    await r.settle();
    _arrangement(r).setLibrary(
      _films,
      r.container.read(libraryRowsProvider(_films)).withShown(LibraryRowKeys.suggestions, false),
    );
    r.cat.requests.clear();
    r.router.navigatePath('/libraries').ignore();
    await r.settle(rounds: 12);
    expect(r.container.read(libraryScreenProvider).selectedViewModel?.id, _films.id);
    expect(_asked(r, 'moviesRecommendationsGet'), 0);
    _arrangement(r).setLibrary(
      _films,
      r.container.read(libraryRowsProvider(_films)).withShown(LibraryRowKeys.suggestions, true),
    );
    await r.settle(rounds: 12);
    expect(_asked(r, 'moviesRecommendationsGet'), 1);
    expect(_drawn(r), contains(LibraryRowKeys.suggestions));
  });

  renderScreen('library page: arranged by remote', sizes: [ScreenSize.tv], (r) async {
    await r.open('/libraries');
    await r.settle();
    await r.push(ArrangeRoute(library: _films.id));
    await r.settle();
    await r.capture('library_arrange_tv');
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
  });

  renderScreen('library page: going back undoes one library only', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/libraries');
    await r.settle();
    final other = _other(r);
    final arrangement = _arrangement(r);
    void hide(LibraryKey library, String key) =>
        arrangement.setLibrary(library, r.container.read(libraryRowsProvider(library)).withShown(key, false));
    hide(_films, LibraryRowKeys.latest);
    final undo = arrangement.keepLibrary(_films);
    arrangement.resetLibrary(_films);
    hide(other, LibraryRowKeys.genres);
    undo();
    expect(_shown(r, _films), isNot(contains(LibraryRowKeys.latest)));
    expect(_shown(r, other), isNot(contains(LibraryRowKeys.genres)));
  });

  renderScreen('library page: from the settings it is the one the tab is on', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/libraries');
    await r.settle();
    final other = r.container.read(arrangedLibrariesProvider).firstWhere((view) => view.id == _other(r).id);
    r.container.read(libraryScreenProvider.notifier).selectLibrary(other).ignore();
    await r.push(ArrangeRoute(library: ''));
    await r.settle();
    expect(find.textContaining('What ${other.name} shows'), findsOneWidget);
  });

  renderScreen('library page: a label that failed is asked for again with the page', sizes: [ScreenSize.desktop], (
    r,
  ) async {
    await r.open('/libraries');
    final labels = r.container.read(labelsProvider.notifier);
    final id = labels.create('Halloween', icon: 'ghost');
    labels.setItems(id, ['movie-3'], inside: true);
    _arrangement(r).setLibrary(_films, r.container.read(libraryRowsProvider(_films)).withShown('l:$id', true));
    await r.settle(rounds: 12);
    r.cat.requests.clear();
    await refreshLibraryLabels(r.container, _films);
    await r.settle();
    expect(r.cat.requests.where((request) => '${request.$2[#ids]}'.contains('movie-3')), isNotEmpty);
  });

  testWidgets('rows under those there are more of ask for no more', (tester) async {
    var asked = 0;
    Widget page(int end) => MaterialApp(
      home: CustomScrollView(
        slivers: [
          DashboardRows(
            spacing: 0,
            end: end,
            onNearEnd: () => asked++,
            rows: [for (var i = 0; i < 12; i++) SizedBox(key: ValueKey(i), height: 100, child: Text('$i'))],
          ),
        ],
      ),
    );
    await tester.pumpWidget(page(12));
    await tester.pump();
    expect(asked, 0, reason: 'the end is far off');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pump();
    expect(asked, greaterThan(0));
    // Now more of them stand at the top, and the rows in view under those.
    await tester.pumpWidget(const SizedBox());
    asked = 0;
    await tester.pumpWidget(page(0));
    await tester.pump();
    expect(asked, 0);
  });
}
