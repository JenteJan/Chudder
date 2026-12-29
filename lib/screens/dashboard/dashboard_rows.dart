import 'package:flutter/material.dart';

import 'package:chudder/util/focus_provider.dart';

/// The dashboard's rows, built only as they come into view.
///
/// Each used to be its own [SliverToBoxAdapter], which is not lazy: every row
/// - a dozen and more, one per library - was built and laid out on the first
/// frame, and each of those set its own pictures loading. A row that is a
/// screen or two down is now built when it is nearly there, which is what a
/// list is for.
class DashboardRows extends StatelessWidget {
  const DashboardRows({
    required this.rows,
    required this.spacing,
    this.autoFocusFirst = true,
    this.onNearEnd,
    this.end,
    super.key,
  });

  final List<Widget> rows;
  final double spacing;

  /// Whether the first row takes focus; the dashboard hands that to its
  /// banner when it has one.
  final bool autoFocusFirst;

  /// One of the last few rows is being built: time to ask for more, where
  /// there are more. Called again for each, and each time they are built.
  final VoidCallback? onNearEnd;

  /// Where the rows there are more of end, when others stand under them:
  /// those that come go in over these. The end of all of them otherwise.
  final int? end;

  /// How many rows from the end is near it: more than the remote passes in
  /// the time a request takes.
  static const _nearEnd = 3;

  @override
  Widget build(BuildContext context) {
    return SliverList.separated(
      itemCount: rows.length,
      // Keyed by which row it is, not by where it sits. A list matches the
      // children it is given, so with no key a row appearing or going - the
      // genre rows arriving a moment after the page, a Continue row emptying -
      // shifted every row below it and had Flutter tear those down and build
      // them again. Every card in them went too, and with the cards went the
      // selection, which is what a pad felt as the selection jumping a row.
      // And found again by it: a list matches its children by place unless
      // it is told where a key went, so a row arriving above the others -
      // Live TV under Continue, a library's Latest row - still rebuilt every
      // row under it, the selected card with them.
      findItemIndexCallback: (key) {
        for (var index = 0; index < rows.length; index++) {
          if ((rows[index].key ?? ValueKey(index)) == key) return index;
        }
        return null;
      },
      itemBuilder: (context, index) {
        final end = this.end ?? rows.length;
        // Not from the rows under those: each lot that came in would have the
        // next one asked for, until all of them were there.
        if (onNearEnd case final onNearEnd? when index >= end - _nearEnd && index < end) Future.microtask(onNearEnd);
        return KeyedSubtree(
          key: rows[index].key ?? ValueKey(index),
          child: FocusProvider(
            autoFocus: autoFocusFirst && index == 0,
            child: rows[index],
          ),
        );
      },
      separatorBuilder: (context, index) => SizedBox(height: spacing),
    );
  }
}
