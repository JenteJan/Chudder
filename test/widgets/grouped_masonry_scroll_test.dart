// The library's masonry view grouped (by genre, say): one masonry grid per
// group, under its own sticky heading. A group shorter than a row, and any
// group once it had scrolled out of the cache, answered with a correction back
// to its own start, so the page stopped at the first such group and the wheel
// did nothing more.

import 'package:flutter/material.dart';

import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_sticky_header/flutter_sticky_header.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/sliver_masonry_guard.dart';

Widget _group(int g, int count) => SliverStickyHeader(
  header: SizedBox(height: 50, child: Text('group $g')),
  sliver: SliverMasonryGuard(
    sliver: SliverMasonryGrid.extent(
      maxCrossAxisExtent: 192,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childCount: count,
      itemBuilder: (context, i) => SizedBox(height: 150.0 + (i * 37 % 60), child: Text('item $g-$i')),
    ),
  ),
);

Future<ScrollController> _pump(WidgetTester tester, List<int> sizes) async {
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: CustomScrollView(
        controller: controller,
        slivers: [
          const PinnedHeaderSliver(child: SizedBox(height: 120)),
          SliverMainAxisGroup(slivers: [for (final (g, count) in sizes.indexed) _group(g, count)]),
          const SliverToBoxAdapter(child: SizedBox(height: 200)),
        ],
      ),
    ),
  );
  return controller;
}

void main() {
  testWidgets('a long grouped masonry page scrolls to its end with the wheel and back', (tester) async {
    tester.view.physicalSize = const Size(1200, 675);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Mostly groups shorter than a row of six, a few longer than one.
    final sizes = [for (var g = 0; g < 40; g++) g % 7 == 3 ? 14 : 1 + g % 3];
    final controller = await _pump(tester, sizes);

    for (var i = 0; i < 200 && controller.position.pixels < controller.position.maxScrollExtent; i++) {
      final before = controller.position.pixels;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pump();
      expect(controller.position.pixels, greaterThan(before), reason: 'stalled at $before');
    }
    await tester.pumpAndSettle();
    expect(controller.position.pixels, controller.position.maxScrollExtent);
    expect(find.text('item 39-0'), findsOneWidget);

    for (var i = 0; i < 200 && controller.position.pixels > 0; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('item 0-0'), findsOneWidget);
  });

  testWidgets('a jump far down lands where it was sent', (tester) async {
    tester.view.physicalSize = const Size(1200, 675);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = await _pump(tester, [for (var g = 0; g < 40; g++) 1 + g % 3]);
    controller.jumpTo(3000);
    await tester.pumpAndSettle();
    expect(controller.position.pixels, closeTo(3000, 1));
  });
}
