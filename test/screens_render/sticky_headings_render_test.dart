// Pinned headings over scrolling posters: a collection's "Movies" over its
// grid, under the page's corner buttons, its words shaded over the posters;
// a remote walking the grid brings each row whole into view below that
// heading; and a library grouped by genre, scrolled under its bar.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';
import 'package:chudder/screens/shared/flat_button.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/sticky_header_text.dart';
import 'package:chudder/widgets/shared/sticky_heading.dart';

import 'harness/screen_app.dart';

Rect _rectOf(Finder finder) => finder.evaluate().first.renderObject!.paintBounds.shift(
  (finder.evaluate().first.renderObject! as RenderBox).localToGlobal(Offset.zero),
);

/// The collection's own heading over its films.
Finder _movies({bool skipOffstage = true}) =>
    find.byWidgetPredicate((w) => w is StickyHeaderText && w.label == 'Movies', skipOffstage: skipOffstage);

/// Whether a heading is pinned, its words shaded over the posters.
bool _bandShowing(Finder heading) => HeadingPinned.of(heading.evaluate().first) == 1;

/// The poster that has the remote's selection.
Rect? _focusedPoster() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  if (context.findAncestorWidgetOfExactType<PosterWidget>() == null) {
    return null;
  }
  final box = context.findRenderObject() as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// A collection of every film and every show: two grids, each a few rows.
void _bigCollection(ScreenRender r) => r.cat.collectionMembers = [
  for (final item in r.cat.all)
    if (item.type == BaseItemKind.movie || item.type == BaseItemKind.series) item.id!,
];

void main() {
  renderScreen('collection_heading_pinned', sizes: const [ScreenSize.desktop, ScreenSize.tv], (r) async {
    _bigCollection(r);
    await r.open('/details?id=boxset-0');
    final heading = _movies(skipOffstage: false);
    expect(heading, findsOneWidget);
    expect(_bandShowing(heading), isFalse, reason: 'in its place the heading has no shade');

    // Down until the films are well under the heading.
    final inset = ChromeInset.of(heading.evaluate().first);
    expect(inset, greaterThan(0));
    await r.scroll(_rectOf(heading).top - inset + 250);
    expect(_rectOf(heading).top, closeTo(inset, 1), reason: 'pinned under the corner buttons, not behind them');
    expect(_bandShowing(heading), isTrue, reason: 'pinned, its words shaded');
    await r.capture('collection_heading_pinned');
  });

  renderScreen('collection_dpad_rows', sizes: const [ScreenSize.tv], (r) async {
    _bigCollection(r);
    await r.open('/details?id=boxset-0');
    // The first film of the grid, top left.
    await r.scrollTo(_movies());
    final first = find
        .descendant(of: find.byType(SliverStickyHeading).first, matching: find.byType(PosterWidget))
        .first;
    await r.scrollTo(first);
    Focus.of(r.tester.element(find.descendant(of: first, matching: find.byType(FlatButton)).last)).requestFocus();
    await r.settle();
    expect(_focusedPoster(), isNotNull, reason: 'starts on the first film');

    final view = r.size.size.height;
    void expectClear(String what) {
      final rect = _focusedPoster()!;
      expect(rect.bottom, lessThanOrEqualTo(view + 1), reason: '$what: whole on screen');
      // No pinned heading over it. One in its place may touch the ring of
      // a poster grown by its focus, as any heading above a row does.
      for (final element in find.byType(StickyHeaderText).evaluate()) {
        final heading = find.byWidget(element.widget);
        if (!_bandShowing(heading)) continue;
        final box = element.renderObject! as RenderBox;
        final rect2 = box.localToGlobal(Offset.zero) & box.size;
        expect(rect.top, greaterThanOrEqualTo(rect2.bottom - 1), reason: '$what: under the heading at $rect2: $rect');
      }
    }

    var rows = 0;
    double? lastTop;
    for (var i = 0; i < 12; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
      final rect = _focusedPoster();
      if (rect == null) break;
      expectClear('down $i');
      if (lastTop == null || (rect.top - lastTop).abs() > 2) rows++;
      lastTop = rect.top;
    }
    expect(rows, greaterThanOrEqualTo(2), reason: 'walked down through the rows into the shows');
    await r.capture('collection_dpad_down');

    for (var i = 0; i < 12; i++) {
      await press(r, LogicalKeyboardKey.arrowUp);
      if (_focusedPoster() == null) break;
      expectClear('up $i');
    }
    await r.capture('collection_dpad_up');
  });

  for (final view in LibraryViewTypes.values) {
    renderScreen('library_grouped_${view.name}', sizes: const [ScreenSize.desktop, ScreenSize.tv], (r) async {
      await r.open('/dashboard', overrides: [libraryViewTypeProvider.overrideWith((ref) => view)]);
      await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
      final views = find.byType(LibraryViews);
      final key = (views.evaluate().first.widget as LibraryViews).key!;
      r.container.read(librarySearchProvider(key).notifier).setGroupBy(GroupBy.genres);
      await r.settle();
      await r.scroll(500);
      await r.capture('library_grouped_${view.name}');
    });
  }
}
