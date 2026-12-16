import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/library_filters_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';
import 'package:chudder/screens/metadata/refresh_metadata.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_buttons.dart';
import 'package:chudder/widgets/shared/custom_tooltip.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

class MusicLibraryItem {
  final String label;
  final String pathKey;
  final Icon selectedIcon;
  final Icon icon;
  final VoidCallback onTap;
  MusicLibraryItem({
    required this.label,
    required this.pathKey,
    required this.selectedIcon,
    required this.icon,
    required this.onTap,
  });

  static List<MusicLibraryItem> fromViews(
    BuildContext context,
    List<ViewModel> views,
    bool expanded,
    WidgetRef ref,
  ) {
    final musicViews = views.where((view) => view.collectionType == CollectionType.music).map((e) => e.id).toList();

    final collectionView =
        views.where((view) => view.collectionType == CollectionType.boxsets).map((e) => e.id).toList();

    if (musicViews.isEmpty && collectionView.isEmpty) {
      return [];
    }

    return [
      MusicLibraryItem(
        label: context.localized.musicAlbum(2),
        pathKey: "albums",
        selectedIcon: Icon(FladderItemType.musicAlbum.selectedicon),
        icon: Icon(FladderItemType.musicAlbum.icon),
        onTap: () {
          ref.read(libraryViewTypeProvider.notifier).state = LibraryViewTypes.grid;
          context.pushRoute(
            LibrarySearchRoute(
              parentId: [...musicViews, "albums"],
              key: const Key("albums-nav-item"),
            ).withFilter(
              const LibraryFilterModel(
                types: {
                  FladderItemType.musicAlbum: true,
                },
                recursive: true,
              ),
            ),
          );
        },
      ),
      MusicLibraryItem(
        label: context.localized.track(2),
        pathKey: "tracks",
        selectedIcon: Icon(FladderItemType.audio.selectedicon),
        icon: Icon(FladderItemType.audio.icon),
        onTap: () {
          ref.read(libraryViewTypeProvider.notifier).state = LibraryViewTypes.list;
          context.pushRoute(
            LibrarySearchRoute(
              parentId: [...musicViews, "tracks"],
              key: const Key("tracks-nav-item"),
            ).withFilter(
              const LibraryFilterModel(
                types: {
                  FladderItemType.audio: true,
                },
                recursive: true,
              ),
            ),
          );
        },
      ),
      MusicLibraryItem(
        label: context.localized.mediaTypeArtists(2),
        pathKey: "artists",
        selectedIcon: Icon(FladderItemType.person.selectedicon),
        icon: Icon(FladderItemType.person.icon),
        onTap: () {
          ref.read(libraryViewTypeProvider.notifier).state = LibraryViewTypes.grid;
          context.pushRoute(
            LibrarySearchRoute(
              parentId: [...musicViews, "artists"],
              key: const Key("artists-nav-item"),
            ).withFilter(
              const LibraryFilterModel(
                types: {
                  FladderItemType.person: true,
                },
              ),
            ),
          );
        },
      ),
      if (collectionView.isNotEmpty)
        MusicLibraryItem(
          label: context.localized.mediaTypeCollection(2),
          pathKey: "collections",
          selectedIcon: Icon(FladderItemType.boxset.selectedicon),
          icon: Icon(FladderItemType.boxset.icon),
          onTap: () {
            ref.read(libraryViewTypeProvider.notifier).state = LibraryViewTypes.grid;
            context.pushRoute(
              LibrarySearchRoute(
                parentId: [...collectionView, "collections"],
                key: const Key("collections-nav-item"),
              ),
            );
          },
        ),
    ];
  }
}

List<Widget> buildMusicDashboardNavItems(
  BuildContext context,
  List<ViewModel> views,
  Map<PlaylistModel, bool?> playLists,
  bool expanded,
  WidgetRef ref, {
  FocusNode? litFocusNode,
}) {
  final musicItems = MusicLibraryItem.fromViews(context, views, expanded, ref);
  return [
    ...musicItems.map(
      (item) => CombinedViewNavigationItem(
        label: item.label,
        expandedSideBar: expanded,
        shouldExpand: expanded,
        pathKey: item.pathKey,
        selectedIcon: item.selectedIcon,
        icon: item.icon,
        onTap: item.onTap,
        litFocusNode: litFocusNode,
      ),
    ),
    if (playLists.isNotEmpty)
      LabelDivider(
        label: context.localized.mediaTypePlaylist(2),
        shouldExpand: expanded,
      ),
    ...playLists.entries.map(
      (entry) {
        return CombinedViewNavigationItem(
          label: entry.key.name,
          expandedSideBar: expanded,
          shouldExpand: expanded,
          pathKey: entry.key.id,
          selectedIcon: Icon(FladderItemType.playlist.selectedicon),
          icon: Icon(FladderItemType.playlist.icon),
          litFocusNode: litFocusNode,
          onTap: () {
            ref.read(libraryViewTypeProvider.notifier).state = LibraryViewTypes.list;
            entry.key.navigateTo(context);
          },
        );
      },
    )
  ];
}

/// What the library page the app is on was opened on - its libraries, a saved
/// filter's key, "albums" and the like - or null when it is on no library page.
///
/// The page on top, or the nearest page under it in the same stack: a film
/// opened from Movies is still Movies', and its entry stays lit rather than
/// the tab the library was opened on (which lit Dashboard for a film from
/// Movies, and a show from Shows).
///
/// Read from the page's own arguments, not from the address. auto_route takes
/// the query off every page of a stack whenever one is popped from it, so
/// after Back from a collection the library's address had no parentId left:
/// its entry went dark, Home lit up, and Left off the grid went to Home.
List<String>? libraryPageParents(StackRouter router) {
  final top = router.root.topMostRouter();
  final pages = top is StackRouter ? top.stackData : [top.current];
  for (final page in pages.reversed) {
    if (page.name != LibrarySearchRoute.name) continue;
    final args = page.args;
    if (args is LibrarySearchRouteArgs) return args.parentId ?? const [];
    // Opened from an address (the web), with no arguments made in the app.
    return page.queryParams.optList('parentId') ?? const [];
  }
  return null;
}

/// Whether a library page opened on [parents] (see [libraryPageParents]) is
/// the library [viewId] on its own: that one library and no saved filter.
bool isLibraryPageOf(List<String>? parents, String viewId) =>
    parents != null && parents.length == 1 && parents.first == viewId;

/// Whether one of the bar's own library or filter entries lights up for a
/// library page opened on [parents]. Then that entry is the one lit, and the
/// tab the page was opened on is not: two lit entries at once said nothing
/// about where you are.
bool sideBarEntryClaims(List<String>? parents, Iterable<ViewModel> views, Iterable<LibraryFiltersModel> filters) =>
    views.any((view) => isLibraryPageOf(parents, view.id)) ||
    filters.any((filter) => parents?.contains(filter.navKey.toString()) ?? false);

/// Whether one of the bar's library or filter entries is lit for the page the
/// app is on ([sideBarEntryClaims] on [libraryPageParents]): then no tab is.
/// The one rule for every bar that lists them - the side bar over the pages
/// and the drawer.
bool sideBarLibraryLit(WidgetRef ref, StackRouter router) => sideBarEntryClaims(
      libraryPageParents(router),
      ref.watch(viewsProvider.select((value) => value.views)),
      ref.watch(userLibraryFilters).where((filter) => filter.showInSideBar),
    );

class CombinedViewNavigationItem extends ConsumerWidget {
  final String label;
  final String pathKey;
  final bool expandedSideBar;
  final bool shouldExpand;
  final Icon selectedIcon;
  final Icon icon;
  final Widget? customIcon;
  final VoidCallback? onTap;

  /// The node this entry takes while it is the lit one, so a press off a
  /// page's left edge lands on it (see [focusNavBar]); none otherwise.
  final FocusNode? litFocusNode;
  const CombinedViewNavigationItem({
    super.key,
    required this.label,
    required this.pathKey,
    required this.expandedSideBar,
    required this.shouldExpand,
    required this.selectedIcon,
    required this.icon,
    this.customIcon,
    this.onTap,
    this.litFocusNode,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = libraryPageParents(context.router)?.contains(pathKey) ?? false;
    return CustomTooltip(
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
                  label,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ),
      position: TooltipPosition.right,
      child: NavigationButton(
        label: label,
        selected: selected,
        focusNode: selected ? litFocusNode : null,
        onPressed: onTap,
        horizontal: true,
        expanded: shouldExpand,
        selectedIcon: selectedIcon,
        icon: icon,
        customIcon: customIcon,
      ),
    );
  }
}

class FilterNavigationItem extends ConsumerWidget {
  final List<ViewModel> views;
  final LibraryFiltersModel filter;
  final bool expandedSideBar;
  final bool shouldExpand;
  final TooltipPosition toolTipPosition;

  /// The node this entry takes while it is the lit one, so a press off a
  /// page's left edge lands on it (see [focusNavBar]); none otherwise.
  final FocusNode? litFocusNode;
  const FilterNavigationItem({
    required this.views,
    required this.filter,
    required this.expandedSideBar,
    required this.shouldExpand,
    this.toolTipPosition = TooltipPosition.right,
    this.litFocusNode,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final createdViews =
        views.isNotEmpty ? views : filter.ids.map((e) => ViewModel.createEmpty(e, CollectionType.folders));

    final selected = libraryPageParents(context.router)?.contains(filter.navKey.toString()) ?? false;

    final viewNames = filter.viewNames.isEmpty ? views.map((e) => e.name).join(", ") : filter.viewNames.join(", ");

    final actions = [
      ItemActionButton(
        label: Text(context.localized.hideInSideBar),
        icon: const Icon(IconsaxPlusLinear.eye_slash),
        action: () => ref.read(userProvider.notifier).hideFilterFromSideBar(filter),
      )
    ];

    return CustomTooltip(
      tooltipContent: Container(
        decoration: BoxDecoration(
          borderRadius: FladderTheme.smallShape.borderRadius,
          color: Theme.of(context).colorScheme.surface,
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Text(
                filter.name,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (viewNames.isNotEmpty)
                Text(
                  viewNames,
                  style: Theme.of(context).textTheme.bodySmall,
                )
            ],
          ),
        ),
      ),
      position: toolTipPosition,
      child: createdViews.last.toNavigationButton(
        selected,
        true,
        shouldExpand,
        label: filter.name,
        focusNode: selected ? litFocusNode : null,
        () => filter.navigateTo(context),
        onSecondaryTapDown: (details) => showItemContextMenu(
          context,
          ref,
          details.globalPosition,
          actions,
        ),
        onLongPress: () => showBottomSheetPill(
          context: context,
          content: (context, scrollController) => ListView(
            shrinkWrap: true,
            controller: scrollController,
            children: actions.listTileItems(context, useIcons: true),
          ),
        ),
        selectedIcon: filter.selectedIcon,
        icon: filter.icon,
        trailing: actions,
      ),
    );
  }
}

class ViewNavigationItem extends ConsumerWidget {
  final ViewModel view;
  final bool expandedSideBar;
  final bool shouldExpand;
  final TooltipPosition toolTipPosition;

  /// The node this entry takes while it is the lit one, so a press off a
  /// page's left edge lands on it (see [focusNavBar]); none otherwise.
  final FocusNode? litFocusNode;
  const ViewNavigationItem({
    required this.view,
    required this.expandedSideBar,
    required this.shouldExpand,
    this.toolTipPosition = TooltipPosition.right,
    this.litFocusNode,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = isLibraryPageOf(libraryPageParents(context.router), view.id);

    // Scanning is the server's to allow, and it is the only thing here.
    final actions = [
      if (ref.watch(userProvider.select((user) => user?.isAdmin ?? false)))
        ItemActionButton(
          label: Text(context.localized.scanLibrary),
          icon: const Icon(IconsaxPlusLinear.refresh),
          action: () => showRefreshPopup(context, view.id, view.name),
        )
    ];
    return CustomTooltip(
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
                  view.name,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ),
      position: toolTipPosition,
      child: view.toNavigationButton(
        selected,
        true,
        shouldExpand,
        () => view.navigateToView(context),
        focusNode: selected ? litFocusNode : null,
        onSecondaryTapDown: actions.isEmpty
            ? null
            : (details) => showItemContextMenu(
                  context,
                  ref,
                  details.globalPosition,
                  actions,
                ),
        onLongPress: actions.isEmpty
            ? null
            : () => showBottomSheetPill(
                  context: context,
                  content: (context, scrollController) => ListView(
                    shrinkWrap: true,
                    controller: scrollController,
                    children: actions.listTileItems(context, useIcons: true),
                  ),
                ),
        trailing: actions,
      ),
    );
  }
}
