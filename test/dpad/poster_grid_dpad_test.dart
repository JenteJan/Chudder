// The poster grids of a collection, a studio or a folder: built as they
// scroll in, not all at once, and still walked by a remote from one group
// into the next - down from the last row of the films into the shows.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/flat_button.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/screens/shared/media/poster_grid.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';

import 'dpad_walk.dart';

ItemBaseModel _item(String id, BaseItemKind kind) => ItemBaseModel(
  name: id,
  id: id,
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  canDownload: null,
  canDelete: null,
  jellyType: kind,
);

List<ItemBaseModel> _many(String prefix, int count, BaseItemKind kind) => [
  for (var i = 0; i < count; i++) _item('$prefix-$i', kind),
];

/// The groups as a detail page lays them out: a heading each, one scroll view,
/// the detail page's traversal.
Widget _page(List<List<ItemBaseModel>> groups) => FocusTraversalGroup(
  policy: GlobalFallbackTraversalPolicy(),
  child: CustomScrollView(
    scrollCacheExtent: kPosterCacheExtent,
    slivers: [
      for (final (index, group) in groups.indexed)
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverPosterGrid(name: 'Group $index', posters: group),
        ),
    ],
  ),
);

bool _focusIn(String prefix) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final poster = context.findAncestorWidgetOfExactType<PosterWidget>();
  return poster?.poster.id.startsWith('$prefix-') ?? false;
}

void main() {
  testWidgets(
    'a big collection builds the posters near the screen, not all of them',
    (tester) async {
      await pumpDpad(
        tester,
        child: _page([
          _many('film', 400, BaseItemKind.movie),
          _many('show', 400, BaseItemKind.series),
        ]),
      );
      final built = find
          .byType(PosterWidget, skipOffstage: false)
          .evaluate()
          .length;
      expect(built, greaterThan(0));
      expect(
        built,
        lessThan(120),
        reason: 'only the rows on screen and the cache extent past it, of 800',
      );
      expect(find.text('Group 0'), findsOneWidget);

      // The last of the shows, once scrolled to, and the first films gone.
      await tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -200000),
      );
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (w) => w is PosterWidget && w.poster.id == 'show-399',
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is PosterWidget && w.poster.id == 'film-0',
          skipOffstage: false,
        ),
        findsNothing,
      );
    },
  );

  testWidgets('down from the films reaches the shows', (tester) async {
    await pumpDpad(
      tester,
      child: _page([
        _many('film', 30, BaseItemKind.movie),
        _many('show', 30, BaseItemKind.series),
      ]),
    );
    final first = find.byWidgetPredicate(
      (w) => w is PosterWidget && w.poster.id == 'film-0',
    );
    Focus.of(
      tester.element(
        find.descendant(of: first, matching: find.byType(FlatButton)).last,
      ),
    ).requestFocus();
    await tester.pump();
    expect(_focusIn('film'), isTrue);

    for (var press = 0; press < 20 && !_focusIn('show'); press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(
      _focusIn('show'),
      isTrue,
      reason: 'down walked out of the films into the next group',
    );

    for (var press = 0; press < 20 && !_focusIn('film'); press++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(_focusIn('film'), isTrue, reason: 'and up walks back');
  });

  testWidgets('holding down scrolls along with the selection, not after it', (tester) async {
    await pumpDpad(
      tester,
      child: _page([_many('film', 400, BaseItemKind.movie)]),
    );
    final view = tester.getRect(find.byType(CustomScrollView));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 400));
    final offsets = <double>[];
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      // A television's keys repeat every 50 ms.
      for (var frame = 0; frame < 3; frame++) {
        await tester.pump(const Duration(milliseconds: 17));
      }
      final card = FocusManager.instance.primaryFocus!;
      expect(card.rect.overlaps(view), isTrue, reason: 'repeat $i: selected at ${card.rect}, page is $view');
      offsets.add(tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 4; i < offsets.length; i++) {
      expect(offsets[i], greaterThan(offsets[i - 1]), reason: 'the page stood still at repeat $i: $offsets');
    }
    expect(_focusIn('film'), isTrue);
  });

  // A television's frames can take longer than its keys take to repeat.
  for (final (name, repeats, frame) in [('one', 1, 60), ('four', 4, 200)]) {
    testWidgets('holding down scrolls along when a slow frame holds $name of the repeats', (tester) async {
      await pumpDpad(tester, child: _page([_many('film', 900, BaseItemKind.movie)]));
      final view = tester.getRect(find.byType(CustomScrollView));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 400));
      final offsets = <double>[];
      for (var i = 0; i < 12; i++) {
        for (var repeat = 0; repeat < repeats; repeat++) {
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        }
        await tester.pump(Duration(milliseconds: frame));
        final card = FocusManager.instance.primaryFocus!;
        expect(card.rect.overlaps(view), isTrue, reason: 'frame $i: selected at ${card.rect}, page is $view');
        offsets.add(tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 2; i < offsets.length; i++) {
        expect(offsets[i], greaterThan(offsets[i - 1]), reason: 'the page stood still at frame $i: $offsets, end ${tester.state<ScrollableState>(find.byType(Scrollable).first).position.maxScrollExtent}');
      }
      await tester.pumpAndSettle();
      expect(_focusIn('film'), isTrue);
    });
  }
}
