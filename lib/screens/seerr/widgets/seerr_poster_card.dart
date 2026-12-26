import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/providers/items/item_prefetch_provider.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/seerr/widgets/seerr_request_popup.dart';
import 'package:chudder/screens/seerr/widgets/seerr_status_style.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/seerr/tmdb_images.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/clickable_text.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/picture_arrow_button.dart';
import 'package:chudder/widgets/shared/look_menu.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';

class SeerrPosterCard extends ConsumerStatefulWidget {
  final SeerrDashboardPosterModel poster;

  /// The shape of the whole card, picture and text together.
  final double? aspectRatio;

  /// The shape of the picture itself. Given, the picture keeps it whatever the
  /// card's shape is, with any slack under the text rather than cut out of
  /// the artwork.
  final double? artRatio;
  final Function(bool value)? onFocusChanged;

  /// Whether the poster says it is a film or a series: off in a row that
  /// holds only one of the two, whose title already says so.
  final bool showType;

  const SeerrPosterCard({
    required this.poster,
    this.aspectRatio,
    this.artRatio,
    this.onFocusChanged,
    this.showType = true,
    super.key,
  });

  @override
  ConsumerState<SeerrPosterCard> createState() => _SeerrPosterCardState();
}

class _SeerrPosterCardState extends ConsumerState<SeerrPosterCard> {
  final ValueNotifier<bool> _highlight = ValueNotifier(false);
  bool _hovered = false;
  bool _focused = false;

  SeerrDashboardPosterModel get poster => widget.poster;
  double? get aspectRatio => widget.aspectRatio;
  Function(bool value)? get onFocusChanged => widget.onFocusChanged;

  void _updateHighlight() => _highlight.value = _hovered || _focused;

  @override
  void dispose() {
    _highlight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = FladderTheme.smallShape.borderRadius;

    ImageData? image = poster.images.primary;
    image ??= poster.images.backDrop?.lastOrNull?.tmdbAt(TmdbSize.w500);

    final user = ref.watch(seerrUserProvider);
    final canRequest = user?.canRequestMedia(isTv: poster.type == SeerrMediaType.tvshow) ?? true;

    final baseItemModel = poster.itemBaseModel;


    void openRequestDetails() => openSeerrDetails(context, poster);

    void handleTapAction() => openSeerrPoster(context, poster);

    final List<ItemAction> itemActions = [
      if (poster.hasDisplayStatus || poster.id.isNotEmpty)
        ItemActionButton(
          icon: const Icon(IconsaxPlusBold.folder_open),
          label: Text(context.localized.manageRequest),
          action: openRequestDetails,
        ),
      if (!poster.hasDisplayStatus && canRequest)
        ItemActionButton(
          icon: const Icon(IconsaxPlusBold.add),
          label: Text(context.localized.request),
          action: () => openSeerrRequestPopup(context, poster),
        ),
      if (baseItemModel != null)
        ItemActionButton(
          icon: Icon(baseItemModel.type.icon),
          label: Text(context.localized.showDetails),
          action: () => baseItemModel.navigateTo(context),
        ),
    ];

    Widget picture = FocusButton(
      ringOnHover: true,
      onTap: handleTapAction,
      // Same as a library poster: ask for what the page will need while
      // the pointer is still here, so it opens complete.
      onHover: (hovering) {
        if (hovering) ref.read(itemPrefetchProvider).prefetch(baseItemModel);
        _hovered = hovering;
        _updateHighlight();
      },
      onFocusChanged: (focused) {
        if (focused) ref.read(itemPrefetchProvider).prefetchOnceResting(baseItemModel);
        _focused = focused;
        _updateHighlight();
        onFocusChanged?.call(focused);
      },
      child: Container(
        decoration: BoxDecoration(
          borderRadius: radius,
          color: Theme.of(context).colorScheme.surfaceContainer,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(width: 1, color: Colors.white.withAlpha(45)),
        ),
        clipBehavior: Clip.hardEdge,
        child: FladderImage(
          image: image,
          placeHolder: Center(
            child: Text(
              poster.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ),
      ),
      onSecondaryTapDown: (details) => _showContextMenu(context, itemActions, ref, details.globalPosition),
      onLongPress: () => _showBottomSheet(context, itemActions, ref),
      focusedOverlays: [
        if (!poster.hasDisplayStatus && canRequest && AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer)
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: Row(
                children: [
                  Expanded(
                    // The look's main button over the poster.
                    child: LookButton(
                      role: LookRole.primary,
                      fill: mainOnBarePicture(context).fill,
                      content: mainOnBarePicture(context).content,
                      border: mainOnBarePicture(context).border,
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      onTap: () => openSeerrRequestPopup(context, poster),
                      icon: const Icon(IconsaxPlusBold.add_square),
                      child: Text(context.localized.request, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
      overlays: [
        if (poster.hasDisplayStatus)
          Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.all(6.0),
              child: SeerrStatusBadge(
                color: poster.displayStatusColor,
                icon: seerrStatusIcon(poster),
                tooltip: poster.displayStatusLabel(context),
              ),
            ),
          ),
        // Film or series, only where the row mixes them: under "Popular
        // movies" it said the row's title again on every poster.
        if (widget.showType)
          Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.all(6.0),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  poster.type == SeerrMediaType.movie
                      ? context.localized.mediaTypeMovie(1)
                      : context.localized.mediaTypeSeries(1),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
            ),
          ),
      ],
    );

    if (widget.artRatio != null) {
      picture = Align(
        alignment: Alignment.topCenter,
        child: AspectRatio(aspectRatio: widget.artRatio!, child: picture),
      );
    }

    Widget content = Column(
      mainAxisSize: MainAxisSize.max,
      children: [
        Expanded(child: picture),
        ExcludeFocus(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClickableText(
                text: poster.title,
                maxLines: 1,
                highlight: _highlight,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              ClickableText(
                opacity: 0.65,
                text: poster.releaseYear?.toString() ?? "",
                maxLines: 1,
                highlight: _highlight,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      ],
    );

    if (aspectRatio != null) {
      content = AspectRatio(aspectRatio: aspectRatio!, child: content);
    }

    // Lifted when selected on a pad, like a library poster - see [FocusScale].
    return FocusScale(highlight: _highlight, child: content);
  }

  void _showBottomSheet(BuildContext context, List<ItemAction> itemActions, WidgetRef ref) {
    showBottomSheetPill(
      context: context,
      content: (scrollContext, scrollController) => ListView(
        shrinkWrap: true,
        controller: scrollController,
        children: itemActions.listTileItems(scrollContext, useIcons: true),
      ),
    );
  }

  Future<void> _showContextMenu(
      BuildContext context, List<ItemAction> itemActions, WidgetRef ref, Offset globalPos) async {
    await showLookMenu(
      context: context,
      anchor: SurfaceAnchor.point(globalPos),
      items: itemActions.popupMenuItems(
        useIcons: true,
      ),
    );
  }
}

/// [poster]'s Discover page, with its request.
Future<void> openSeerrDetails(BuildContext context, SeerrDashboardPosterModel poster) => context.router.push(
      SeerrDetailsRoute(
        mediaType: poster.type == SeerrMediaType.tvshow ? 'tvshow' : 'movie',
        tmdbId: poster.tmdbId,
        poster: poster,
      ),
    );

/// What pressing [poster] opens: the server's own page for something it has,
/// Discover's for anything else. A card's tap and a pick from the keyboard's
/// suggestions alike.
Future<void> openSeerrPoster(BuildContext context, SeerrDashboardPosterModel poster) async {
  final item = poster.itemBaseModel;
  if (item != null) return item.navigateTo(context);
  await openSeerrDetails(context, poster);
}
