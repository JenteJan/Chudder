import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/sticky_header_text.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/sticky_heading.dart';

/// A page's posters as a sliver grid, under a heading that stays at the top
/// while its posters scroll past.
///
/// Only the rows near the screen are built. The grid used to be a shrink-wrapped
/// [GridView] inside the page's scroll view, which built, laid out and decoded
/// every poster a collection or a studio has the moment the page opened. Goes
/// in a [CustomScrollView] (or any other sliver list).
class SliverPosterGrid extends ConsumerWidget {
  final String? name;
  final List<ItemBaseModel> posters;
  final Function(VoidCallback action, ItemBaseModel item)? onPressed;
  const SliverPosterGrid({
    this.name,
    required this.posters,
    this.onPressed,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final multiplier = ref.watch(
      clientSettingsProvider.select((value) => value.posterSize),
    );
    final grid = SliverGrid.builder(
      gridDelegate: PosterGridDelegate(
        cellWidth: AdaptiveLayout.poster(context).gridRatio * multiplier,
        artRatio: posters.getMostCommonType.posterArtRatio,
        textBlockHeight: posterTextBlockHeight(context),
      ),
      itemCount: posters.length,
      // The cell's own context, to bring that cell into view: nothing else
      // brings a poster a remote lands on into view. The page's traversal only
      // moves the selection, and a row below the edge was selected unseen.
      itemBuilder: (context, index) => Builder(
        builder: (cell) => PosterWidget(
          poster: posters[index],
          onPressed: onPressed,
          onFocusChanged: (focused) {
            if (focused) cell.ensureVisible();
          },
        ),
      ),
    );
    final heading = name;
    if (heading == null) {
      return SliverPadding(
        padding: const EdgeInsets.only(top: 16),
        sliver: grid,
      );
    }
    return SliverStickyHeading(
      heading: StickyHeaderText(label: heading),
      sliver: grid,
    );
  }
}

/// The columns of a poster grid, the same cells as the library search grid's:
/// as many of [cellWidth] as fit in the width the grid is given, between two
/// and ten, each as tall as its picture whole at that width ([artRatio]) and
/// its text under it ([textBlockHeight]).
///
/// Worked out at layout from the sliver's own width, so a grid in a padded
/// page or beside the side bar does not crowd a whole window's worth of
/// columns into less room - and without a layout builder, which would build
/// the grid again on every scroll frame.
class PosterGridDelegate extends SliverGridDelegate {
  const PosterGridDelegate({
    required this.cellWidth,
    required this.artRatio,
    required this.textBlockHeight,
    this.spacing = 8,
  });

  final double cellWidth;
  final double artRatio;
  final double textBlockHeight;
  final double spacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    // The 10-column ceiling is what makes posters grow on a wide window.
    final count = (width / math.max(1.0, cellWidth.floorToDouble()))
        .floor()
        .clamp(2, 10);
    final itemWidth = math.max(0.0, (width - spacing * (count - 1)) / count);
    final itemHeight = itemWidth / artRatio + textBlockHeight;
    return SliverGridRegularTileLayout(
      crossAxisCount: count,
      mainAxisStride: itemHeight + spacing,
      crossAxisStride: itemWidth + spacing,
      childMainAxisExtent: itemHeight,
      childCrossAxisExtent: itemWidth,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(PosterGridDelegate oldDelegate) =>
      oldDelegate.cellWidth != cellWidth ||
      oldDelegate.artRatio != artRatio ||
      oldDelegate.textBlockHeight != textBlockHeight ||
      oldDelegate.spacing != spacing;
}
