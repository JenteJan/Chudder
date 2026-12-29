// A library grouped by genre, its headings pinned over the grid: in its place
// a heading stands above its group's first row, never on a card; pinned, its
// pill is solid over the whole strip it takes, so no title shows cut under it;
// and a remote walking down the grid keeps the selected card - its title
// with it - clear below whichever heading is pinned.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/flat_button.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/widgets/shared/sticky_heading.dart';

import '../screens_render/harness/screen_app.dart';

Rect _rect(Element element) {
  final box = element.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Each group's heading pill and the cards of its group, as laid out now.
List<({Element pill, List<Element> cards})> _groups() => [
  for (final group in find.byType(SliverStickyHeading).evaluate())
    (
      pill: find.descendant(of: find.byWidget(group.widget), matching: find.byType(HeadingLegibility)).evaluate().first,
      cards: find.descendant(of: find.byWidget(group.widget), matching: find.byType(PosterWidget)).evaluate().toList(),
    ),
];

/// The library page grouped by genre, in the grid.
Future<void> _openGrouped(ScreenRender r) async {
  await r.open('/dashboard', overrides: [libraryViewTypeProvider.overrideWith((ref) => LibraryViewTypes.grid)]);
  await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
  final key = (find.byType(LibraryViews).evaluate().first.widget as LibraryViews).key!;
  r.container.read(librarySearchProvider(key).notifier).setGroupBy(GroupBy.genres);
  await r.settle();
  expect(find.byType(SliverStickyHeading), findsWidgets, reason: 'grouped');
}

void main() {
  renderScreen('library_group_headings_in_place', sizes: const [ScreenSize.desktop, ScreenSize.tv], (r) async {
    await _openGrouped(r);
    var checked = 0;
    for (final group in _groups()) {
      if (HeadingPinned.of(group.pill) != 0 || group.cards.isEmpty) continue;
      final pill = _rect(group.pill);
      final top = group.cards.map((card) => _rect(card).top).reduce((a, b) => a < b ? a : b);
      expect(top, greaterThanOrEqualTo(pill.bottom - 1), reason: 'the heading stands above its first row');
      checked++;
    }
    expect(checked, greaterThan(0));
  });

  renderScreen('library_group_headings_pinned', sizes: const [ScreenSize.desktop], (r) async {
    await _openGrouped(r);
    await r.scroll(400);
    final pinned = [
      for (final group in _groups())
        if (HeadingPinned.of(group.pill) == 1) group,
    ];
    // The one under the chrome; one before it may still be on its way out
    // above, pushed up by the end of its group.
    expect(pinned, isNotEmpty);
    final pill = pinned.map((group) => group.pill).reduce((a, b) => _rect(a).top > _rect(b).top ? a : b);
    // The pill fills the heading's whole strip: no gap under it where a
    // title passing beneath shows cut by its edge.
    final strip = find.ancestor(of: find.byWidget(pill.widget), matching: find.byType(HeadingPinned)).evaluate().first;
    expect(_rect(pill).bottom, greaterThanOrEqualTo(_rect(strip).bottom - 1));
    // And solid there.
    final box = find
        .descendant(of: find.byWidget(pill.widget), matching: find.byType(Container))
        .evaluate()
        .map((element) => element.widget as Container)
        .firstWhere((container) => container.decoration is BoxDecoration);
    expect((box.decoration! as BoxDecoration).color!.a, 1.0);
  });

  renderScreen('library_group_headings_dpad', sizes: const [ScreenSize.tv], (r) async {
    await _openGrouped(r);
    final first = find.byType(PosterWidget).first;
    Focus.of(r.tester.element(find.descendant(of: first, matching: find.byType(FlatButton)).last)).requestFocus();
    await r.settle();

    Rect? selected() {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null) return null;
      final poster = context.findAncestorWidgetOfExactType<PosterWidget>();
      if (poster == null) return null;
      return _rect(find.byWidget(poster).evaluate().first);
    }

    expect(selected(), isNotNull, reason: 'starts on the first card');
    var moves = 0;
    for (var i = 0; i < 10; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
      final card = selected();
      if (card == null) break;
      moves++;
      for (final group in _groups()) {
        if (HeadingPinned.of(group.pill) != 1) continue;
        final pill = _rect(group.pill);
        expect(card.top, greaterThanOrEqualTo(pill.bottom - 1), reason: 'down $i: the card under $pill: $card');
      }
      expect(card.bottom, lessThanOrEqualTo(r.size.size.height + 1), reason: 'down $i: whole on screen');
    }
    expect(moves, greaterThanOrEqualTo(3), reason: 'walked down through the groups');
  });
}
