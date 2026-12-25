import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/items/item_prefetch_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/clickable_text.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/screens/shared/look_style.dart';

class PosterListItem extends ConsumerWidget {
  final ItemBaseModel poster;
  final bool? selected;
  final Widget? subTitle;
  final Set<ItemActions> excludeActions;
  final List<ItemAction> otherActions;

  // Useful for intercepting button press
  final Function(VoidCallback action, ItemBaseModel item)? onPressed;
  final Function(String id, UserData? newData)? onUserDataChanged;
  final Function(ItemBaseModel newItem)? onItemUpdated;
  final Function(ItemBaseModel oldItem)? onItemRemoved;

  const PosterListItem({
    super.key,
    this.selected,
    this.subTitle,
    this.excludeActions = const {},
    this.otherActions = const [],
    required this.poster,
    this.onPressed,
    this.onItemUpdated,
    this.onItemRemoved,
    this.onUserDataChanged,
  });

  void pressedWidget(BuildContext context) {
    if (onPressed != null) {
      onPressed?.call(() {
        poster.navigateTo(context);
      }, poster);
    } else {
      poster.navigateTo(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // At least 64 tall, with the picture 52 of it: at the poster-size
    // setting's smaller steps the row shrank to 56 and the art inside it to a
    // 24 px sliver, which the card's own round corners made a coloured pill.
    final rowHeight = math.max(64.0, 75 * ref.read(clientSettingsProvider.select((value) => value.posterSize))).toDouble();
    final artHeight = rowHeight - 12;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      // One corner for the card, its selected tint and its ring: the look's
      // row corner. The tint used to sit at 6 inside a card and ring at 12.
      child: Card(
        color: Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: ButtonLookData.of(context).radiusFor(LookRole.row)),
        child: SizedBox(
          height: rowHeight,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary.withValues(alpha: selected == true ? 0.25 : 0),
              borderRadius: ButtonLookData.of(context).radiusFor(LookRole.row),
            ),
            child: FocusButton(
              ringOnHover: true,
              borderRadius: ButtonLookData.of(context).radiusFor(LookRole.row),
              onTap: () => pressedWidget(context),
              autoFocus:
                  FocusProvider.autoFocusOf(context) && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
              onHover: (hovering) {
                if (hovering) ref.read(itemPrefetchProvider).prefetch(poster);
              },
              onFocusChanged: (focus) {
                if (focus) {
                  context.ensureVisible();
                  ref.read(itemPrefetchProvider).prefetchOnceResting(poster);
                }
              },
              onSecondaryTapDown: (details) async {
                await showItemActionsSheet(
                  context,
                  ref,
                  poster,
                  actions: poster.generateActions(
                    context,
                    ref,
                    exclude: excludeActions,
                    otherActions: otherActions,
                    onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                    onDeleteSuccesFully: onItemRemoved,
                    onItemUpdated: onItemUpdated,
                  ),
                  onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                );
              },
              onLongPress: () {
                showItemActionsSheet(
                  context,
                  ref,
                  poster,
                  actions: poster.generateActions(
                    context,
                    ref,
                    exclude: excludeActions,
                    otherActions: otherActions,
                    onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                    onDeleteSuccesFully: onItemRemoved,
                    onItemUpdated: onItemUpdated,
                  ),
                  onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                );
              },
              overlays: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    spacing: 12,
                    mainAxisSize: MainAxisSize.max,
                    children: [
                      IgnorePointer(
                        // The item's own shape - a film's 2:3, an album's
                        // square - not a square that cropped every poster;
                        // a small corner, not the card's large one.
                        child: SizedBox(
                          height: artHeight,
                          width: artHeight * poster.type.posterArtRatio,
                          child: Hero(
                            tag: poster.id,
                            child: Card(
                              margin: EdgeInsets.zero,
                              clipBehavior: Clip.antiAlias,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                              child: FladderImage(
                                image: poster.getPosters?.primary ?? poster.getPosters?.backDrop?.lastOrNull,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              poster.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Row(
                              children: [
                                if (subTitle != null) ...[
                                  subTitle!,
                                  const Spacer(),
                                ],
                                if (poster.subText != null && poster.subText != poster.name)
                                  ClickableText(
                                    opacity: 0.45,
                                    text: poster.subText!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (poster.type == FladderItemType.book)
                        if (poster.userData.progress > 0)
                          Card(
                            color: Theme.of(context).colorScheme.primary,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              child: Text(
                                context.localized.page((poster as BookModel).currentPage),
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.onPrimary),
                              ),
                            ),
                          ),
                      if (poster.userData.isFavourite)
                        const Icon(
                          IconsaxPlusBold.heart,
                          color: kFavouriteRed,
                        ),
                      if (AdaptiveLayout.of(context).isDesktop)
                        // The theme's icon colour rather than white, which
                        // vanished on a light card; one tooltip, not two.
                        Builder(
                          builder: (context) => LookIconButton(
                            tooltip: context.localized.options,
                            onTap: () => showItemActionsSheet(
                              context,
                              ref,
                              poster,
                              actions: poster.generateActions(
                                context,
                                ref,
                                exclude: excludeActions,
                                otherActions: otherActions,
                                onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                                onDeleteSuccesFully: onItemRemoved,
                                onItemUpdated: onItemUpdated,
                              ),
                              onUserDataChanged: (newData) => onUserDataChanged?.call(poster.id, newData),
                            ),
                            icon: const Icon(Icons.more_vert),
                          ),
                        )
                    ],
                  ),
                )
              ],
            ),
          ),
        ),
      ),
    );
  }
}
