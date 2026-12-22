// The veil behind the chrome at the top of a page: a detail page at its top
// (artwork up to the window's edge) and scrolled under its corner buttons, a
// collection with its heading pinned, and a library scrolled under its bar,
// plain and grouped by genre - at phone, tablet, laptop, ultrawide and TV
// sizes. Only a light fade at the very top:
// the posters show between the controls, which stay readable on their own
// panes. A shade the header's height read as a solid bar on a phone.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';
import 'package:chudder/util/sticky_header_text.dart';
import 'package:chudder/widgets/shared/sticky_heading.dart';

import 'harness/screen_app.dart';

const _sizes = [ScreenSize.phone, ScreenSize.tablet, ScreenSize.desktop, ScreenSize.wide, ScreenSize.tv];

void main() {
  renderScreen('veil_details_scrolled', sizes: _sizes, (r) async {
    await r.open('/details?id=movie-0');
    await r.scroll(260);
    await r.capture('veil_details_scrolled');
  });

  renderScreen('veil_details_top', sizes: _sizes, (r) async {
    await r.open('/details?id=movie-0');
    await r.capture('veil_details_top');
    // The top row's inset takes no room: the artwork starts at the window's
    // top edge, under the buttons. Laid out, it pushed the page down under a
    // plain band the inset's height.
    final inset = r.tester.renderObject<RenderSliverChromeInset>(find.byType(SliverChromeInset, skipOffstage: false));
    expect(inset.geometry!.layoutExtent, 0);
    expect(inset.geometry!.paintExtent, greaterThan(0), reason: 'still covers the top for pinned headings');
  });

  renderScreen('veil_collection_pinned', sizes: _sizes, (r) async {
    r.cat.collectionMembers = [
      for (final item in r.cat.all)
        if (item.type == BaseItemKind.movie || item.type == BaseItemKind.series) item.id!,
    ];
    await r.open('/details?id=boxset-0');
    final heading = find.byWidgetPredicate((w) => w is StickyHeaderText && w.label == 'Movies', skipOffstage: false);
    final box = heading.evaluate().first.renderObject! as RenderBox;
    final top = box.localToGlobal(Offset.zero).dy;
    await r.scroll(top - ChromeInset.of(heading.evaluate().first) + 250);
    await r.capture('veil_collection_pinned');
    // Scrolled: the corner buttons stand on the page's veil.
    final veil = find.ancestor(of: find.byType(ChromeVeil), matching: find.byType(AnimatedOpacity));
    expect((veil.evaluate().first.widget as AnimatedOpacity).opacity, 1);
  });

  renderScreen('veil_library_grouped', sizes: _sizes, (r) async {
    await r.open('/dashboard', overrides: [libraryViewTypeProvider.overrideWith((ref) => LibraryViewTypes.grid)]);
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
    final views = find.byType(LibraryViews);
    final key = (views.evaluate().first.widget as LibraryViews).key!;
    r.container.read(librarySearchProvider(key).notifier).setGroupBy(GroupBy.genres);
    await r.settle();
    await r.scroll(500);
    await r.capture('veil_library_grouped');
  });

  renderScreen('veil_library_grid', sizes: _sizes, (r) async {
    await r.open('/dashboard', overrides: [libraryViewTypeProvider.overrideWith((ref) => LibraryViewTypes.grid)]);
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
    // Far enough that the first row of posters is under the bar.
    await r.scroll(r.size == ScreenSize.phone ? 180 : 420);
    await r.capture('veil_library_grid');
    // Nothing behind the bar but the fade at the top: no shade round the
    // search field.
    final bar = find.byType(LibraryAppBar);
    expect(find.descendant(of: bar, matching: find.byType(SoftScrim)), findsNothing);
    expect(find.byWidgetPredicate((w) => w is ChromeVeil), findsWidgets);
  });
}
