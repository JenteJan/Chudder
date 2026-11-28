import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/dashboard_mode_provider.dart';
import 'package:chudder/providers/library_filters_provider.dart';
import 'package:chudder/providers/playlist_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/color_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/destination_model.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_items.dart';
import 'package:chudder/widgets/shared/custom_tooltip.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu.dart';
import 'package:chudder/widgets/shared/simple_overflow_widget.dart';

class SideNavigationButtons extends ConsumerWidget {
  const SideNavigationButtons({
    super.key,
    required this.largeBar,
    required this.destinations,
    required this.tooltipPosition,
    required this.currentIndex,
    required this.shouldExpand,
    this.useOverflow = true,
    this.useNavFocusNode = true,
    this.focusNodeFor,
  });

  final bool largeBar;
  final List<DestinationModel> destinations;
  final TooltipPosition tooltipPosition;
  final int currentIndex;
  final bool shouldExpand;
  final bool useOverflow;

  /// Whether the first entry holds [homeNavBarNode], the node a page hands
  /// the selection to while the bar over the pages is not up. The drawer's
  /// does; that bar keeps nodes of its own, see [focusNodeFor].
  final bool useNavFocusNode;

  /// The caller's own node for an entry, instead of the shared one: the bar
  /// over the pages keeps one per entry, so a page can hand the selection to
  /// whichever is lit.
  final FocusNode? Function(DestinationModel destination)? focusNodeFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expandedSideBar = ref.watch(clientSettingsProvider.select((value) => value.expandSideBar));
    final views = ref.watch(viewsProvider.select((value) => value.views));
    final usePostersForLibrary = ref.watch(clientSettingsProvider.select((value) => value.usePosterForLibrary));
    final musicDashboard = ref.watch(musicDashboardModeProvider);

    // Only where they are actually listed, which is the music dashboard alone.
    //
    // Watched from every bar, this was the single most expensive thing the
    // navigation did. The provider is autoDispose and the bar is taken down
    // whenever the video player opens, so entering playback disposed it and
    // leaving playback built it again - and building it fetches every playlist
    // and then the items of each, writing its state once per answer. Every one
    // of those writes rebuilt the whole bar, which is the stall around going
    // into and out of a video.
    final Map<PlaylistModel, bool?> playLists =
        musicDashboard ? ref.watch(playlistProvider.select((value) => value.collections)) : const {};

    // Filtered here rather than in a select. A select compares what it returns
    // with what it returned last time, and a fresh list is never equal to the
    // one before it - so that select could only ever say "changed", and the
    // whole bar was rebuilt every time anything in the user's settings moved.
    final filters = ref.watch(userLibraryFilters).where((element) => element.showInSideBar).toList();

    final List<Widget> navItems = [
      if (filters.isNotEmpty) LabelDivider(label: context.localized.filter(2), shouldExpand: shouldExpand),
      ...filters.map(
        (filter) {
          final viewsInFilter = views.where((view) => filter.ids.contains(view.id)).toList();
          return FilterNavigationItem(
            views: viewsInFilter,
            filter: filter,
            expandedSideBar: expandedSideBar,
            usePostersForLibrary: usePostersForLibrary,
            shouldExpand: shouldExpand,
            toolTipPosition: tooltipPosition,
          );
        },
      ),
      if (views.isNotEmpty) LabelDivider(label: context.localized.library(2), shouldExpand: shouldExpand),
      if (musicDashboard) ...[
        ...buildMusicDashboardNavItems(
          context,
          views,
          playLists,
          shouldExpand,
          ref,
        )
      ] else ...[
        ...views.map(
          (view) => ViewNavigationItem(
            view: view,
            expandedSideBar: expandedSideBar,
            usePostersForLibrary: usePostersForLibrary,
            shouldExpand: shouldExpand,
            toolTipPosition: tooltipPosition,
          ),
        )
      ]
    ];

    final overFlowItems = [
      ...filters,
      ...(musicDashboard
          ? [...MusicLibraryItem.fromViews(context, views, expandedSideBar, ref), ...playLists.keys]
          : views),
    ];

    return Column(
      mainAxisAlignment: !largeBar ? MainAxisAlignment.center : MainAxisAlignment.start,
      children: [
        ...destinations.mapIndexed(
          (index, destination) => CustomTooltip(
            tooltipContent: expandedSideBar
                ? null
                : Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        destination.label,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                  ),
            position: tooltipPosition,
            child: destination.toNavigationButton(
              currentIndex == index,
              true,
              navFocusNode: useNavFocusNode && index == 0,
              focusNode: focusNodeFor?.call(destination),
              shouldExpand,
            ),
          ),
        ),
        if (largeBar) ...[
          if (useOverflow)
            Flexible(
              child: SimpleOverflowWidget(
                axis: Axis.vertical,
                isCountable: (child) {
                  return child is FilterNavigationItem ||
                      child is ViewNavigationItem ||
                      child is CombinedViewNavigationItem;
                },
                children: navItems,
                overflowBuilder: (remainingCount) => CustomTooltip(
                  tooltipContent: expandedSideBar
                      ? null
                      : Container(
                          decoration: BoxDecoration(
                            borderRadius: FladderTheme.smallShape.borderRadius,
                            color: Theme.of(context).colorScheme.surface,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              context.localized.moreOptions,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ),
                  position: tooltipPosition,
                  // The look's button round the entry, its menu the look's menu: the
                  // popup button wore no focus mark and opened Material's slab.
                  child: Builder(
                    builder: (buttonContext) => LookButton(
                      role: LookRole.plain,
                      height: null,
                      padding: EdgeInsets.zero,
                      onTap: () => showLookMenu(
                        context: buttonContext,
                        position: lookMenuPositionOver(buttonContext),
                        items: overFlowItems.sublist(overFlowItems.length - remainingCount).map(
                          (e) {
                            if (e is ViewModel) {
                              return LookPopupMenuItem(
                                onTap: () => e.navigateToView(context),
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    usePostersForLibrary
                                        ? e.createIcon(context, selected: false)
                                        : Icon(e.collectionType.iconOutlined),
                                    Text(e.name),
                                  ],
                                ),
                              );
                            } else if (e is LibraryFiltersModel) {
                              return LookPopupMenuItem(
                                onTap: () => e.navigateTo(context),
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    e.createIcon(
                                          context,
                                          usePostersForLibrary: usePostersForLibrary,
                                          expandedSideBar: false,
                                          selected: false,
                                          views: views,
                                        ) ??
                                        const Icon(IconsaxPlusLinear.document_filter),
                                    Text(e.name),
                                  ],
                                ),
                              );
                            } else if (e is PlaylistModel) {
                              final derivePosterColor =
                                  ref.read(clientSettingsProvider.select((value) => value.dynamicPosterColors));
                              final backgroundColor = derivePosterColor
                                  ? e.name.toColor.harmonizeWith(Theme.of(context).colorScheme.surface)
                                  : Theme.of(context).colorScheme.surface;
                              return LookPopupMenuItem(
                                onTap: () => e.navigateTo(context),
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    e.iconWidget(
                                      context,
                                      usePoster: usePostersForLibrary,
                                      backgroundColor: backgroundColor,
                                    ),
                                    Text(e.name),
                                  ],
                                ),
                              );
                            } else if (e is MusicLibraryItem) {
                              return LookPopupMenuItem(
                                onTap: () => e.onTap(),
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    e.icon,
                                    Text(e.label),
                                  ],
                                ),
                              );
                            }
                            return const PopupMenuItem(
                              enabled: false,
                              height: 0,
                              child: SizedBox.shrink(),
                            );
                          },
                        ).toList(),
                      ),
                      child: ExcludeFocus(
                        child: NavigationButton(
                          label: context.localized.other,
                          selectedIcon: const Icon(IconsaxPlusLinear.arrow_square_down),
                          icon: const Icon(IconsaxPlusLinear.arrow_square_down),
                          expanded: shouldExpand,
                          customIcon: usePostersForLibrary
                              ? ClipRRect(
                                  borderRadius: FladderTheme.smallShape.borderRadius,
                                  child: const SizedBox.square(
                                    dimension: 50,
                                    child: Card(
                                      child: Icon(IconsaxPlusLinear.arrow_square_down),
                                    ),
                                  ),
                                )
                              : null,
                          horizontal: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            ...navItems,
        ] else
          // Medium windows used to drop the filter/library entries entirely,
          // leaving collections/movies/shows unreachable from the rail. The
          // rail's middle scrolls (side_navigation_bar wraps this in a
          // SingleChildScrollView), so render them always — collapsed to
          // icons like everything else at this width.
          ...navItems,
      ],
    );
  }
}

class LabelDivider extends StatelessWidget {
  final String label;
  final bool shouldExpand;

  const LabelDivider({
    required this.label,
    required this.shouldExpand,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 16,
      children: [
        if (shouldExpand)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.75),
                    ),
              ),
            ),
          ),
        Expanded(
          child: Divider(
            indent: shouldExpand ? 0 : 16,
            endIndent: 16,
          ),
        ),
      ],
    );
  }
}
