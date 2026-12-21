// A film's poster in a library's grid is as wide as the same poster in a row
// on Home - within what fitting whole columns to the window allows - and the
// grid poster size, when it is set apart, changes the grid and not the rows.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/widgets/shared/grid_focus_traveler.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';

import 'harness/screen_app.dart';

/// The portrait film cards in rows ([inRow]) or in a grid: their rects.
List<Rect> _films({required bool inRow}) => [
  for (final element in find.byType(PosterWidget, skipOffstage: false).evaluate())
    if ((element.widget as PosterWidget).poster.type == FladderItemType.movie &&
        find
            .ancestor(
              of: find.byWidget(element.widget, skipOffstage: false),
              matching: find.byWidgetPredicate(
                (w) => inRow ? w is HorizontalList : w is GridFocusTraveler,
                skipOffstage: false,
              ),
            )
            .evaluate()
            .isNotEmpty)
      if (element.renderObject case final RenderBox box when box.hasSize && box.size.height > box.size.width)
        box.localToGlobal(Offset.zero) & box.size,
];

/// The row's film poster width on Home, then the grid's, and the grid's
/// columns.
Future<(double row, double grid, int columns)> _measure(ScreenRender r, {double? gridPosterSize}) async {
  await r.open('/dashboard', settings: (s) => s.copyWith(posterSize: 0.7, gridPosterSize: gridPosterSize));
  await r.scroll(r.size == ScreenSize.phone ? 420 : 330);
  final row = _films(inRow: true).map((rect) => rect.width).reduce((a, b) => a < b ? a : b);
  await r.push(LibrarySearchRoute(parentId: const ['lib-movies'], sortingOptions: SortingOptions.sortName));
  final cells = _films(inRow: false);
  final top = cells.map((rect) => rect.top).reduce((a, b) => a < b ? a : b);
  final columns = cells.where((rect) => (rect.top - top).abs() < 1).length;
  return (row, cells.first.width, columns);
}

void main() {
  renderScreen('grid_poster_width_matches_rows', sizes: const [
    ScreenSize.phone,
    ScreenSize.desktop,
    ScreenSize.tv,
    ScreenSize.wide,
  ], (r) async {
    final (row, grid, columns) = await _measure(r);
    // Whole columns fill the width: the nearest count misses the row's width
    // by at most half a column's share.
    expect((grid - row).abs(), lessThanOrEqualTo((row + 8) / (2 * columns) + 1), reason: 'row $row, grid $grid');
  });

  renderScreen('grid_poster_size_set_apart', sizes: const [ScreenSize.desktop], (r) async {
    final (row, grid, columns) = await _measure(r, gridPosterSize: 1.2);
    expect(row, closeTo(134.8, 0.5), reason: 'rows keep the poster size');
    const target = 231.1; // A portrait card at 1.2.
    expect((grid - target).abs(), lessThanOrEqualTo((target + 8) / (2 * columns) + 1), reason: 'grid $grid');
  });
}
