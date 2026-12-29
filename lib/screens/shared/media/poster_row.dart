import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/screens/arrange/home_row_menu.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' as jelly;
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/screens/shared/media/components/wide_card_art.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';

/// The shape of one card in a row, worked out once for every row on a page.
///
/// Every row of portraits - films, shows, seasons, the cast, the things Seerr
/// suggests - is measured the same way: a card as wide as the poster setting
/// makes a portrait, the picture whole above the text at [artRatio], and
/// [maxLines] of text under it. Rows used to each pick a ratio of their own and
/// squeeze the whole card, picture and text, into it; the text took a fixed
/// height out of that, and what was left for the picture was a box wider than
/// the picture, so cover-fit cut the top and bottom off every one.
class PosterCardMetrics {
  /// The width of every card in the row.
  final double width;

  /// The height of the row: the picture and the text under it.
  final double height;

  /// [width] over [height], what a card's own [AspectRatio] should be.
  final double ratio;

  const PosterCardMetrics({required this.width, required this.height, required this.ratio});
}

/// The card metrics for a row of pictures shaped [artRatio], with [maxLines]
/// lines of text under each. See [PosterCardMetrics].
///
/// [portraitRatio] is the cell shape that decides the width - the same 0.55
/// every row of portraits uses, so that a row of faces stands as wide as a row
/// of posters even though its pictures are round.
PosterCardMetrics posterCardMetrics(
  BuildContext context,
  WidgetRef ref, {
  required double artRatio,
  int maxLines = 2,
  double portraitRatio = 0.55,
}) {
  final width = AdaptiveLayout.poster(context).cardWidth(
    ref.watch(clientSettingsProvider.select((value) => value.posterSize)),
    shape: portraitRatio,
  );
  final ratio = posterCardRatioForWidth(context, artRatio: artRatio, width: width, maxLines: maxLines);
  return PosterCardMetrics(width: width, height: width / ratio, ratio: ratio);
}

class PosterRow extends ConsumerWidget {
  final List<ItemBaseModel> posters;
  final String label;
  final double? collectionAspectRatio;
  final Function()? onLabelClick;
  final EdgeInsets contentPadding;
  final Function(ItemBaseModel focused)? onFocused;
  final List<jelly.ImageType>? imagePriority;
  final bool showSyncStatus;

  /// Wide cards: a picture of each thing rather than its poster, see
  /// [WideCardImage].
  final bool wideArt;

  /// See [HorizontalList.seeAll].
  final bool seeAll;

  /// Which row on Home this is, for its menu to move it or take it off.
  final String? homeRow;

  const PosterRow({
    required this.posters,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 16),
    required this.label,
    this.collectionAspectRatio,
    this.onLabelClick,
    this.onFocused,
    this.imagePriority,
    this.showSyncStatus = false,
    this.wideArt = false,
    this.homeRow,
    this.seeAll = false,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mostCommon = posters.getMostCommonType;
    // A row asking for thumb/backdrop art first wants the wide ratio those
    // images actually have - the same case primaryPosters used to cover
    // before imagePriority replaced it.
    final preferredType = imagePriority?.firstOrNull;
    final isWideArt = preferredType == jelly.ImageType.thumb || preferredType == jelly.ImageType.backdrop;
    final dominantRatio = isWideArt ? 1.2 : collectionAspectRatio ?? mostCommon.aspectRatio;
    // Cards as wide as this row's type has always made them, and as tall as
    // the picture whole with the text under it.
    final artRatio = wideArt
        ? kWideCardArtRatio
        : isWideArt
            ? mostCommon.imageAspectRatio
            : mostCommon.posterArtRatio;
    final metrics = posterCardMetrics(
      context,
      ref,
      artRatio: artRatio,
      portraitRatio: wideArt ? kWideCardArtRatio : dominantRatio,
    );
    final row = HorizontalList(
      height: metrics.height,
      contentPadding: contentPadding,
      label: label,
      autoFocus: AdaptiveLayout.televisionOf(context) ? FocusProvider.autoFocusOf(context) : false,
      onLabelClick: onLabelClick,
      trailingTitleActions: [if (homeRow case final row?) HomeRowMenu(row)],
      seeAll: seeAll,
      dominantRatio: metrics.ratio,
      items: posters,
      // A card and its selection go with the thing it shows when a refresh
      // reorders the row.
      itemId: (index) => posters[index].id,
      cardWidth: metrics.width,
      onFocused: onFocused == null ? null : (index) => onFocused!(posters[index]),
      // A row told of its selection places the page itself.
      revealAlignment: onFocused == null ? 0.5 : null,
      itemBuilder: (context, index) {
        final poster = posters[index];
        return PosterWidget(
          key: Key(poster.id),
          poster: poster,
          aspectRatio: metrics.ratio,
          showSyncStatus: showSyncStatus,
          imagePriority: imagePriority,
          wideArt: wideArt,
        );
      },
    );
    return homeRow == null ? row : HomeRowScope(rowKey: homeRow!, child: row);
  }
}
