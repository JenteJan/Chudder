import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/poster_defaults.dart';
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

  /// The kind most of them are, where that is known: finding out goes past
  /// every one of [posters].
  final FladderItemType? type;

  /// Those chosen, by id, while several are being chosen; null otherwise.
  final Set<String>? selected;

  /// In place of a poster's own menu.
  final VoidCallback? onOptions;
  const SliverPosterGrid({
    this.name,
    required this.posters,
    this.onPressed,
    this.type,
    this.selected,
    this.onOptions,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final type = this.type ?? posters.getMostCommonType;
    final grid = SliverGrid.builder(
      gridDelegate: PosterGridDelegate(
        cellWidth: gridPosterCardWidth(context, ref, shape: type.aspectRatio),
        artRatio: type.posterArtRatio,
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
          selected: selected?.contains(posters[index].id),
          onOptions: onOptions,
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

/// How wide a card in a grid of [shape] (width over height) stands: as wide
/// as the same card in a row, at the grid poster size - its own when one is
/// set in the settings, otherwise the poster size every row uses.
///
/// What every poster grid hands its delegate as the card width to aim for;
/// the delegate fits whole columns to it at layout.
double gridPosterCardWidth(BuildContext context, WidgetRef ref, {double? shape}) =>
    AdaptiveLayout.poster(context).cardWidth(
      ref.watch(clientSettingsProvider.select((value) => value.gridPosterMultiplier)),
      shape: shape,
    );

/// The columns of a poster grid: as many as bring each card closest to
/// [cellWidth] - the width the same card has in a row, see
/// [gridPosterCardWidth] - in the width the grid is given, at least two. Each
/// card is as tall as its picture whole at that width ([artRatio]) with its
/// text under it ([textBlockHeight]).
///
/// Worked out at layout from the sliver's own width, so a grid in a padded
/// page or beside the side bar does not crowd a whole window's worth of
/// columns into less room - and without a layout builder, which would build
/// the grid again on every scroll frame, or a read of the window's size,
/// which built it again on every step of a resize.
class PosterGridDelegate extends SliverGridDelegate {
  const PosterGridDelegate({
    required this.cellWidth,
    required this.artRatio,
    this.textBlockHeight = 0,
    this.spacing = 8,
  });

  final double cellWidth;
  final double artRatio;
  final double textBlockHeight;
  final double spacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    final count = posterGridColumns(width, cellWidth, spacing: spacing);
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

/// The columns of a masonry of covers, by the same rule as
/// [PosterGridDelegate]: as many as bring each column closest to [cellWidth].
class PosterMasonryDelegate extends SliverSimpleGridDelegate {
  const PosterMasonryDelegate({required this.cellWidth});

  final double cellWidth;

  @override
  int getCrossAxisCount(SliverConstraints constraints, double crossAxisSpacing) =>
      posterGridColumns(constraints.crossAxisExtent, cellWidth, spacing: crossAxisSpacing);

  @override
  bool shouldRelayout(PosterMasonryDelegate oldDelegate) => oldDelegate.cellWidth != cellWidth;
}
