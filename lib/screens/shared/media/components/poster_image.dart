import 'dart:async';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' as jelly;
import 'package:flutter/material.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/details_screens/components/detail_poster.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/media/components/card_hover_controls.dart';
import 'package:chudder/screens/shared/media/components/poster_overlays.dart';
import 'package:chudder/screens/shared/media/components/poster_placeholder.dart';
import 'package:chudder/screens/shared/media/components/wide_card_art.dart';
import 'package:chudder/screens/syncing/sync_button.dart';
import 'package:chudder/providers/items/item_prefetch_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/color_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/widgets/shared/card_preview.dart';
import 'package:chudder/widgets/shared/focus_hero.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/status_card.dart';

class PosterImage extends ConsumerStatefulWidget {
  final ItemBaseModel poster;
  final bool? selected;
  final ValueChanged<bool>? playVideo;
  final bool inlineTitle;
  final Set<ItemActions> excludeActions;
  final List<ItemAction> otherActions;
  final Function(UserData? newData)? onUserDataChanged;
  final Function(ItemBaseModel newItem)? onItemUpdated;
  final Function(ItemBaseModel oldItem)? onItemRemoved;
  final Function(Function() action, ItemBaseModel item)? onPressed;

  /// In place of the item's own menu.
  final VoidCallback? onOptions;
  final List<jelly.ImageType>? imagePriority;
  final Function(bool focus)? onFocusChanged;

  /// Whether the pointer is over the picture or it has the selection - the
  /// moment the card is being looked at, for the title under it.
  final ValueChanged<bool>? onHighlightChanged;
  final bool showSyncStatus;

  /// A wide picture of the thing instead of its poster - see [WideCardImage].
  final bool wideArt;

  const PosterImage({
    required this.poster,
    this.selected,
    this.playVideo,
    this.inlineTitle = false,
    this.onItemUpdated,
    this.onItemRemoved,
    this.excludeActions = const {},
    this.otherActions = const [],
    this.onPressed,
    this.onOptions,
    this.onUserDataChanged,
    this.imagePriority,
    this.onFocusChanged,
    this.onHighlightChanged,
    this.showSyncStatus = false,
    this.wideArt = false,
    super.key,
  });

  ImageData? _resolveImage() {
    final source = poster.getPosters;
    final fallback = poster.images;

    final effectivePriority =
        imagePriority ?? const [jelly.ImageType.primary, jelly.ImageType.thumb, jelly.ImageType.backdrop];

    for (final type in effectivePriority) {
      final image = switch (type) {
        jelly.ImageType.primary => source?.primary ?? fallback?.primary,
        jelly.ImageType.thumb => source?.thumb ?? fallback?.thumb ?? fallback?.primary,
        jelly.ImageType.backdrop => source?.backDrop?.lastOrNull ?? fallback?.backDrop?.lastOrNull,
        _ => null,
      };

      if (image != null) return image;
    }

    return null;
  }

  /// The poster the pointer or the selection is on, on the page in front, and
  /// where it stands.
  static (BuildContext, ItemBaseModel)? pointedAt() {
    for (final state in [_PosterImageState._underPointer, _PosterImageState._selected]) {
      if (state == null || !state.mounted || !(ModalRoute.of(state.context)?.isCurrent ?? true)) continue;
      return (state.context, state.poster);
    }
    return null;
  }

  @override
  ConsumerState<PosterImage> createState() => _PosterImageState();
}

class _PosterImageState extends ConsumerState<PosterImage> {
  /// This poster's end of the flight into a detail page.
  ///
  /// Made once and kept. It used to be made in build - a fresh [UniqueKey]
  /// every time - and a hero matches its two ends by tag: the route is handed
  /// the tag at the moment of the tap, and Flutter goes looking for the source
  /// in a post-frame callback afterwards. A poster that rebuilt in between had
  /// a different tag by then and was no longer found, so no flight began. On a
  /// screen that rebuilds while you are tapping - a search, as its results come
  /// in - that was most of the time.
  final Object _heroTag = UniqueKey();

  // The widget's own fields, so the body below reads as it always did.
  ItemBaseModel get poster => widget.poster;
  bool? get selected => widget.selected;
  ValueChanged<bool>? get playVideo => widget.playVideo;
  bool get inlineTitle => widget.inlineTitle;
  Set<ItemActions> get excludeActions => widget.excludeActions;
  List<ItemAction> get otherActions => widget.otherActions;
  Function(UserData? newData)? get onUserDataChanged => widget.onUserDataChanged;
  Function(ItemBaseModel newItem)? get onItemUpdated => widget.onItemUpdated;
  Function(ItemBaseModel oldItem)? get onItemRemoved => widget.onItemRemoved;
  Function(Function() action, ItemBaseModel item)? get onPressed => widget.onPressed;
  Function(bool focus)? get onFocusChanged => widget.onFocusChanged;
  bool get showSyncStatus => widget.showSyncStatus;

  bool _hovered = false;
  bool _focused = false;
  bool _highlighted = false;

  /// The poster under the pointer and the one with the selection, for the
  /// keys that go by that; see [PosterImage.pointedAt].
  static _PosterImageState? _underPointer, _selected;

  /// What a wide card plays its preview on; see [CardPreview].
  final PreviewSelection _selection = PreviewSelection();

  /// The card's tint and what it was worked out from. Harmonizing goes
  /// through the HCT colour space and back - not much once, but it was done
  /// on every build of every card, and a card is built far more often than
  /// its title or the theme change.
  (String, Color, Color)? _background;

  Color _harmonizedBackground(String title, Color surface) {
    final memo = _background;
    if (memo != null && memo.$1 == title && memo.$2 == surface) return memo.$3;
    final color = title.toColor.harmonizeWith(surface);
    _background = (title, surface, color);
    return color;
  }

  /// Whether this television decodes its posters small to save memory.
  bool get _smallPosters =>
      ref.read(argumentsStateProvider).leanBackMode && ref.read(lowMemoryProvider).uses(LowMemoryPart.smallPosters);

  /// Decodes, on a television, the detail page's copy of this poster once
  /// the selection has rested on it: while memory is short grids there decode
  /// their posters small ([kLeanBackPosterDecodeHeight]), and the page's poster - the one that
  /// flies in - would otherwise open as a blur. Not at every press: a remote
  /// held down passes a poster a few times a second.
  Timer? _warmDetail;

  void _warmDetailPoster(bool focused) {
    _warmDetail?.cancel();
    _warmDetail = null;
    if (!focused || !_smallPosters) return;
    final image = poster.getPosters?.primary;
    if (image == null) return;
    _warmDetail = Timer(const Duration(milliseconds: 300), () {
      if (mounted) precacheImage(leanBackDetailPoster(image), context);
    });
  }

  @override
  void dispose() {
    _warmDetail?.cancel();
    _selection.dispose();
    super.dispose();
  }

  void _updateHighlight() {
    _selection
      ..hovered = _hovered
      ..focused = _focused;
    if (_hovered) {
      _underPointer = this;
    } else if (identical(_underPointer, this)) {
      _underPointer = null;
    }
    if (_focused) {
      _selected = this;
    } else if (identical(_selected, this)) {
      _selected = null;
    }
    final highlighted = _hovered || _focused;
    if (highlighted == _highlighted) return;
    _highlighted = highlighted;
    widget.onHighlightChanged?.call(highlighted);
  }

  @override
  Widget build(BuildContext context) {
    // The look's card corner, for the art, its rim and the ring alike.
    final radius = lookCardRadius(context);
    final padding = const EdgeInsets.all(5);
    final myKey = _heroTag;

    final derivePosterColor = ref.watch(clientSettingsProvider.select((value) => value.dynamicPosterColors));
    final surface = Theme.of(context).colorScheme.surface;
    final backgroundColor = derivePosterColor ? _harmonizedBackground(poster.title, surface) : surface;

    // A phone has no poster on the detail page for this one to fly to (see
    // [DetailPoster.fitsBeside]), so nothing here is ever drawn mid-flight and
    // it can be decoded at the size of its cell.
    final flies = DetailPoster.fitsBeside(context);
    final smallPosters = ref.watch(argumentsStateProvider.select((value) => value.leanBackMode)) &&
        ref.watch(lowMemoryProvider.select((value) => value.uses(LowMemoryPart.smallPosters)));
    final decodeToLayout = !flies;

    final progress = poster.progress;
    final showProgress = poster.inProgress && poster.type != FladderItemType.book;
    final isFavourite = poster.userData.isFavourite;

    // What the page needs is fetched while the pointer or the remote is still
    // on the poster, so that pressing it opens a page that already knows which
    // episode it is about. A show carries no episode of its own; without this
    // the header waits for a request that cannot start until the page exists.
    final button = FocusButton(
      ringOnHover: true,
      borderRadius: radius,
      // Told on every move of the pointer over the poster: only its coming
      // starts the fetch, and only a change is passed on.
      onHover: (hovering) {
        if (hovering == _hovered) return;
        if (hovering) ref.read(itemPrefetchProvider).prefetch(poster);
        _hovered = hovering;
        _updateHighlight();
      },
      onTap: () async {
        if (onPressed != null) {
          onPressed?.call(() async {
            context.openingFromHere();
            await poster.navigateTo(context, ref: ref, tag: myKey);
          }, poster);
        } else {
          context.openingFromHere();
          await poster.navigateTo(context, ref: ref, tag: myKey);
        }
      },
      onFocusChanged: (focused) {
        if (focused) ref.read(itemPrefetchProvider).prefetchOnceResting(poster);
        _warmDetailPoster(focused);
        _focused = focused;
        _updateHighlight();
        onFocusChanged?.call(focused);
      },
      onLongPress: widget.onOptions ?? () => _showBottomSheet(context, ref),
      onSecondaryTapDown: (details) =>
          widget.onOptions != null ? widget.onOptions!() : _showContextMenu(context, ref),
      // Two decorated boxes rather than a container given both: it builds
      // these same two, around a padding of nothing.
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(width: 1, color: Colors.white.withAlpha(45)),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: backgroundColor,
          ),
          child: widget.wideArt
              ? CardPreview(
                  item: poster,
                  active: _selection.active,
                  child: WideCardImage.card(item: poster),
                )
              : FladderImage(
                  image: widget._resolveImage(),
                  placeHolder: PosterPlaceholder(item: poster),
                  decodeHeight: smallPosters ? kLeanBackPosterDecodeHeight : null,
                  decodeToLayout: decodeToLayout,
                ),
        ),
      ),
      overlays: [
        if (showSyncStatus)
          Align(
            alignment: Alignment.topRight,
            child: SyncButton(item: poster, frame: (badge) => StatusCard(child: badge)),
          ),
        if (selected == true)
          IgnorePointer(
            child: SelectedPosterOverlay(
              poster: poster,
              radius: radius,
            ),
          ),
        // Only the overlays this poster has. Each one decides for itself to
        // draw nothing, but that is still a widget built and laid out per
        // card, and a grid builds a row of cards every few frames of a fling.
        if (isFavourite || showProgress)
          BottomOverlaysContainer(
            showFavourite: isFavourite,
            showProgress: true,
            progress: progress,
            itemType: poster.type,
            progressPadding: padding,
          ),
        if (inlineTitle)
          InlineTitleOverlay(
            title: poster.title.maxLength(limitTo: 25),
          ),
        UnplayedWatchedOverlay(
          poster: poster,
        ),
        if (poster is PhotoModel)
          VideoDurationOverlay(
            poster: poster,
            padding: padding,
          ),
      ],
      focusedOverlays: [
        if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer && widget.onOptions == null) ...[
          //  Play Button
          if (poster.playAble)
            Align(
              alignment: Alignment.center,
              child: CardHoverPlay(onPressed: () => playVideo?.call(false)),
            ),
          Align(
            alignment: Alignment.bottomRight,
            child: CardHoverOptions(
              onPressed: () => showItemActionsSheet(
                context,
                ref,
                poster,
                actions: poster.generateActions(
                  context,
                  ref,
                  exclude: excludeActions,
                  otherActions: otherActions,
                  onUserDataChanged: onUserDataChanged,
                  onDeleteSuccesFully: onItemRemoved,
                  onItemUpdated: onItemUpdated,
                ),
                onUserDataChanged: onUserDataChanged,
              ),
            ),
          ),
        ],
      ],
    );
    // Not a hero where there is nowhere to fly to. A hero is a handful of
    // widgets and two global keys around every card in a grid, for a flight
    // that a phone never makes.
    if (!flies) return button;
    // The card that flies is the card that is selected: the button is this
    // hero's own child, and it has to keep its focus node for the length of
    // the flight - see [FocusHero] for what happens when it does not.
    return FocusHero(tag: myKey, child: button);
  }

  void _showBottomSheet(BuildContext context, WidgetRef ref) {
    showItemActionsSheet(
      context,
      ref,
      poster,
      actions: poster.generateActions(
        context,
        ref,
        exclude: excludeActions,
        otherActions: otherActions,
        onUserDataChanged: onUserDataChanged,
        onDeleteSuccesFully: onItemRemoved,
        onItemUpdated: onItemUpdated,
      ),
      onUserDataChanged: onUserDataChanged,
    );
  }

  Future<void> _showContextMenu(BuildContext context, WidgetRef ref) async {
    await showItemActionsSheet(
      context,
      ref,
      poster,
      actions: poster.generateActions(
        context,
        ref,
        exclude: excludeActions,
        otherActions: otherActions,
        onUserDataChanged: onUserDataChanged,
        onDeleteSuccesFully: onItemRemoved,
        onItemUpdated: onItemUpdated,
      ),
      onUserDataChanged: onUserDataChanged,
    );
  }
}
