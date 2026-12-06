import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' as jelly;
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/screens/shared/media/components/poster_image.dart';
import 'package:chudder/screens/shared/media/components/wide_card_art.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/clickable_text.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

class PosterWidget extends ConsumerStatefulWidget {
  final ItemBaseModel poster;
  final Widget? subTitle;
  final bool? selected;
  final int maxLines;
  final double? aspectRatio;
  final bool inlineTitle;
  final bool underTitle;
  final Set<ItemActions> excludeActions;
  final List<ItemAction> otherActions;
  final Function(String id, UserData? newData)? onUserDataChanged;
  final Function(ItemBaseModel newItem)? onItemUpdated;
  final Function(ItemBaseModel oldItem)? onItemRemoved;
  final Function(VoidCallback action, ItemBaseModel item)? onPressed;
  final List<jelly.ImageType>? imagePriority;
  final Function(bool focus)? onFocusChanged;
  final bool showSyncStatus;

  /// A wide picture above the text instead of the poster; see [WideCardImage].
  final bool wideArt;

  /// The shape of the picture's slot when the grid it sits in was measured
  /// for another kind of item - an album's square cover among 2:3 films in a
  /// search. Such a picture sits in the middle of a plate of the slot's shape
  /// rather than at its top, which left a hole between it and its title and
  /// ragged rows of them.
  final double? slotArtRatio;

  const PosterWidget({
    required this.poster,
    this.subTitle,
    this.maxLines = 2,
    this.selected,
    this.aspectRatio,
    this.inlineTitle = false,
    this.underTitle = true,
    this.excludeActions = const {},
    this.otherActions = const [],
    this.onUserDataChanged,
    this.onItemUpdated,
    this.onItemRemoved,
    this.onPressed,
    this.imagePriority,
    this.onFocusChanged,
    this.showSyncStatus = false,
    this.wideArt = false,
    this.slotArtRatio,
    super.key,
  });

  @override
  ConsumerState<PosterWidget> createState() => _PosterWidgetState();
}

class _PosterWidgetState extends ConsumerState<PosterWidget> {
  /// Whether the card is hovered or selected, for the title to read along.
  final ValueNotifier<bool> _highlight = ValueNotifier(false);

  ItemBaseModel get poster => widget.poster;
  Widget? get subTitle => widget.subTitle;
  bool? get selected => widget.selected;
  int get maxLines => widget.maxLines;
  double? get aspectRatio => widget.aspectRatio;
  bool get inlineTitle => widget.inlineTitle;
  bool get underTitle => widget.underTitle;
  Set<ItemActions> get excludeActions => widget.excludeActions;
  List<ItemAction> get otherActions => widget.otherActions;
  Function(String id, UserData? newData)? get onUserDataChanged => widget.onUserDataChanged;
  Function(ItemBaseModel newItem)? get onItemUpdated => widget.onItemUpdated;
  Function(ItemBaseModel oldItem)? get onItemRemoved => widget.onItemRemoved;
  Function(VoidCallback action, ItemBaseModel item)? get onPressed => widget.onPressed;
  List<jelly.ImageType>? get imagePriority => widget.imagePriority;
  Function(bool focus)? get onFocusChanged => widget.onFocusChanged;
  bool get showSyncStatus => widget.showSyncStatus;

  @override
  void dispose() {
    _highlight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final opacity = 0.65;
    final subtitleClick = switch (poster) {
      AlbumModel album => () {
          album.parentBaseModel.navigateTo(context);
        },
      _ => null,
    };
    final showText = !inlineTitle && underTitle;
    Widget image = PosterImage(
      poster: poster,
      selected: selected,
      playVideo: (value) async => await poster.play(context, ref),
      inlineTitle: inlineTitle,
      excludeActions: excludeActions,
      otherActions: otherActions,
      onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
      onItemRemoved: onItemRemoved,
      onItemUpdated: onItemUpdated,
      onPressed: onPressed,
      imagePriority: imagePriority,
      onFocusChanged: onFocusChanged,
      onHighlightChanged: (value) => _highlight.value = value,
      showSyncStatus: showSyncStatus,
      wideArt: widget.wideArt,
    );
    // The picture keeps its own shape above the text. The card's shape is the
    // parent's to choose - a row's height, a grid's column - and the text is a
    // fixed height under a card that scales, so the picture's share was
    // whatever was left: at the default poster size that was a box wider than
    // a 2:3 poster, and cover-fit took a tenth off the top and bottom of every
    // one. Any slack the card has beyond the picture now sits beside or under
    // it instead of being cut out of it.
    if (showText) {
      // A card asking for thumb/backdrop art first wants the wide ratio those
      // images actually have - the same case primaryPosters used to cover
      // before imagePriority replaced it.
      final preferredType = imagePriority?.firstOrNull;
      final isWideArt = preferredType == jelly.ImageType.thumb || preferredType == jelly.ImageType.backdrop;
      final artRatio = widget.wideArt
          ? kWideCardArtRatio
          : isWideArt
              ? poster.type.imageAspectRatio
              : poster.type.posterArtRatio;
      final slotRatio = widget.slotArtRatio;
      // Only the picture lifts on a pad, from its foot: the caption under it
      // stays on the row's line, where scaling the whole card moved the
      // selected one's caption a few pixels off its neighbours', and the
      // picture never grows over its own title.
      final picture = AspectRatio(
        aspectRatio: artRatio,
        child: FocusScale(highlight: _highlight, alignment: Alignment.bottomCenter, child: image),
      );
      image = Align(
        alignment: Alignment.topCenter,
        child: slotRatio == null || (slotRatio - artRatio).abs() < 0.05
            ? picture
            : AspectRatio(
                aspectRatio: slotRatio,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHigh.withValues(alpha: 0.6),
                    borderRadius: lookCardRadius(context),
                  ),
                  child: Center(child: picture),
                ),
              ),
      );
    }
    final text = !showText
        ? null
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: ClickableText(
                  onTap: AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer
                      ? () => switch (poster) {
                            ArtistModel artist => artist.navigateTo(context),
                            AlbumModel album => album.navigateTo(context),
                            _ => poster.parentBaseModel.navigateTo(context),
                          }
                      : null,
                  text: poster.title,
                  maxLines: 1,
                  highlight: _highlight,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              // One line, not two. An episode says "S1 - E1: its name" here
              // rather than keeping a line for each half, and anything too
              // long for the card slides along while the card is hovered or
              // selected - see [MarqueeText], which [ClickableText] reaches
              // for on its own given a highlight and a single line.
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (subTitle != null) ...[
                    Flexible(
                      child: subTitle!,
                    ),
                  ],
                  Flexible(
                    child: ClickableText(
                      onTap: subtitleClick,
                      opacity: opacity,
                      text: poster.subTextCombined(context.localized) ?? "",
                      maxLines: 1,
                      highlight: _highlight,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ].take(maxLines).toList(),
          );
    final card = Column(
      mainAxisSize: MainAxisSize.max,
      children: [
        Expanded(child: image),
        // The text takes no selection of its own, and nothing in it could -
        // unless a caller's subtitle brings a control along, which is then
        // kept out of the pad's way.
        if (text != null) subTitle == null ? text : ExcludeFocus(child: text),
      ],
    );
    // Rows and grids shape the card to fit the picture whole, see
    // [posterCardRatioForHeight] and [posterCardRatioForWidth]. A caller that
    // gives no shape gets a card that fills whatever cell it is in.
    final shaped = aspectRatio == null ? card : AspectRatio(aspectRatio: aspectRatio!, child: card);
    // A card with its title on the picture lifts whole; one with a caption
    // under it has already lifted its picture, above.
    return showText ? shaped : FocusScale(highlight: _highlight, child: shaped);
  }
}

/// How tall the text [PosterWidget] draws under its picture is: the title in
/// titleMedium, the rest in titleSmall, [maxLines] in all. Measured from the
/// theme, so a card can be shaped around it before anything is laid out.
double posterTextBlockHeight(BuildContext context, {int maxLines = 2}) {
  final lines = maxLines.clamp(0, 3);
  if (lines == 0) return 0;
  final textTheme = Theme.of(context).textTheme;
  final baseStyle = DefaultTextStyle.of(context).style;
  final scaler = MediaQuery.textScalerOf(context);
  // Two text layouts per call, and it is called once per row every time the
  // dashboard rebuilds. The answer only changes with the theme or the text
  // scale, so it is kept for the next row that asks the same question.
  final memoKey = (textTheme.titleMedium, textTheme.titleSmall, baseStyle, scaler, lines);
  final memoized = _textBlockHeights[memoKey];
  if (memoized != null) return memoized;
  double lineHeight(TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: 'Ag', style: baseStyle.merge(style?.copyWith(fontWeight: FontWeight.bold))),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final height = painter.height;
    painter.dispose();
    return height;
  }

  final height = lineHeight(textTheme.titleMedium) + (lines - 1) * lineHeight(textTheme.titleSmall);
  if (_textBlockHeights.length > 32) _textBlockHeights.clear();
  return _textBlockHeights[memoKey] = height;
}

final Map<(TextStyle?, TextStyle?, TextStyle, TextScaler, int), double> _textBlockHeights = {};

/// The shape of a whole poster card [width] wide: a picture of [artRatio]
/// with [maxLines] of text under it. What a grid hands its delegate.
double posterCardRatioForWidth(
  BuildContext context, {
  required double artRatio,
  required double width,
  int maxLines = 2,
}) =>
    width / (width / artRatio + posterTextBlockHeight(context, maxLines: maxLines));

/// A grid of poster cards [crossAxisCount] across: each card the picture
/// whole at the column's width, with [textBlockHeight] of text under it.
///
/// The column's width is worked out when the grid is laid out, not when it
/// is built: built from it, as a ratio, the grid and every card's wrappers
/// were built again on every step of a window being resized, where now only
/// the layout changes until a column comes or goes.
class PosterGridDelegate extends SliverGridDelegate {
  const PosterGridDelegate({
    required this.crossAxisCount,
    required this.artRatio,
    required this.textBlockHeight,
    this.spacing = 8,
  });

  final int crossAxisCount;
  final double artRatio;
  final double textBlockHeight;
  final double spacing;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final usable = constraints.crossAxisExtent - spacing * (crossAxisCount - 1);
    final itemWidth = (usable / crossAxisCount).clamp(0.0, double.infinity);
    final itemHeight = itemWidth / artRatio + textBlockHeight;
    return SliverGridRegularTileLayout(
      crossAxisCount: crossAxisCount,
      mainAxisStride: itemHeight + spacing,
      crossAxisStride: itemWidth + spacing,
      childMainAxisExtent: itemHeight,
      childCrossAxisExtent: itemWidth,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(PosterGridDelegate oldDelegate) =>
      oldDelegate.crossAxisCount != crossAxisCount ||
      oldDelegate.artRatio != artRatio ||
      oldDelegate.textBlockHeight != textBlockHeight ||
      oldDelegate.spacing != spacing;
}

/// The same card, for a row [height] tall.
double posterCardRatioForHeight(
  BuildContext context, {
  required double artRatio,
  required double height,
  int maxLines = 2,
}) {
  final pictureHeight = (height - posterTextBlockHeight(context, maxLines: maxLines)).clamp(1.0, height);
  return pictureHeight * artRatio / height;
}

/// The tile at the end of a row on a remote that opens the whole list: a
/// card like the row's others - as wide, its top on theirs and as tall as
/// their artwork - drawn in the look's quiet pane, so it reads as the row's
/// last card rather than an icon floating in the gap after it. The look's
/// focus mark, like every card.
class PosterPlaceHolder extends StatelessWidget {
  final Function() onTap;
  final double aspectRatio;
  const PosterPlaceHolder({
    required this.onTap,
    required this.aspectRatio,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final radius = lookCardRadius(context);
    final content = look.look == ButtonLook.classic ? Theme.of(context).colorScheme.onSurface : look.secondaryContent;
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // The card's height less its caption: the artwork's.
          final art = (constraints.maxHeight - posterTextBlockHeight(context)).clamp(
            constraints.maxHeight * 0.5,
            constraints.maxHeight,
          );
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: art,
              child: FocusButton(
                ringOnHover: true,
                // One corner for the box and its ring, the look's card corner.
                borderRadius: radius,
                onTap: onTap,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    color: look.look == ButtonLook.classic
                        ? Theme.of(context).colorScheme.surfaceContainerHigh
                        : look.secondaryFill,
                    border: look.secondaryBorder != null ? Border.all(color: look.secondaryBorder!) : null,
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(8.0),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Icon(IconsaxPlusLinear.arrow_right_3, size: 32, color: content),
                          Text(
                            context.localized.showMore,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                  color: content,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
