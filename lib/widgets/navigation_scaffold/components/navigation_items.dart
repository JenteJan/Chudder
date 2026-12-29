import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/saved_library_filters_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/library_pages.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';
import 'package:chudder/screens/metadata/refresh_metadata.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_buttons.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/custom_tooltip.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_menu.dart';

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
          showLibraryPage(
            context.router.root,
            LibrarySearchRoute(
              parentId: [...musicViews, "albums"],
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
          showLibraryPage(
            context.router.root,
            LibrarySearchRoute(
              parentId: [...musicViews, "tracks"],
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
          showLibraryPage(
            context.router.root,
            LibrarySearchRoute(
              parentId: [...musicViews, "artists"],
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
            showLibraryPage(
              context.router.root,
              LibrarySearchRoute(parentId: [...collectionView, "collections"]),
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

/// What the library shown on the Library tab was opened on - its libraries, a
/// saved filter's key, "albums" and the like - or null while the Library tab
/// is not on screen or shows no library.
///
/// The bar's library entries open on the Library tab (see [showLibraryPage]),
/// so that is the only place one of them can be the page you are on: a
/// library page opened on another tab - a genre from a film's page on the
/// dashboard - is that tab's page, and lights that tab alone.
///
/// The page on top, or the nearest page under it in the same stack: a film
/// opened from Movies is still Movies', and its entry stays lit.
///
/// Read from the page's own arguments, not from the address. auto_route takes
/// the query off every page of a stack whenever one is popped from it, so
/// after Back from a collection the library's address had no parentId left:
/// its entry went dark, Home lit up, and Left off the grid went to Home.
List<String>? libraryPageParents(StackRouter router) {
  final pages = shownLibraryTabStack(router)?.stackData ?? const <RouteData>[];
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
/// library page opened on [parents].
bool sideBarEntryClaims(List<String>? parents, Iterable<ViewModel> views, Iterable<LibraryFiltersModel> filters) =>
    views.any((view) => isLibraryPageOf(parents, view.id)) ||
    filters.any((filter) => parents?.contains(filter.navKey.toString()) ?? false);

/// Whether one of the bar's library or filter entries is lit for the page the
/// app is on ([sideBarEntryClaims] on [libraryPageParents]). It is lit beside
/// the Library tab's own entry - the tab, and the library on it - and a press
/// off a page's left edge lands on it, the nearer of the two.
/// The one rule for every bar that lists them - the side bar over the pages
/// and the drawer.
bool sideBarLibraryLit(BuildContext context, WidgetRef ref, StackRouter router) =>
    (shownBarPage(router)?.startsWith(BarKeys.label) ?? false) &&
        sideBarKeys(context, ref).contains(shownBarPage(router)) ||
    sideBarEntryClaims(
      libraryPageParents(router),
      sideBarViews(context, ref),
      ref.watch(userLibraryFilters).where((filter) => filter.showInSideBar),
    );

/// The libraries and labels under the tabs of this device's side bar, in
/// order. A phone's drawer has the libraries not taken off it, and every
/// label: it is where what is not in the bottom bar is found.
List<String> sideBarKeys(BuildContext context, WidgetRef ref) {
  final kind = barKindOf(context);
  if (kind != BarKind.phone) {
    return [
      for (final place in ref.watch(barArrangementProvider(kind)))
        if (place.shown && BarKeys.underTabs(place.key)) place.key,
    ];
  }
  final hidden = ref.watch(clientSettingsProvider.select((value) => value.sideBarHiddenLibraries));
  ref.watch(labelsProvider.select((book) => book.records));
  return [
    for (final view in ref.watch(viewsProvider.select((value) => value.views)))
      if (!hidden.contains(view.id)) '${BarKeys.library}${view.id}',
    for (final label in ref.read(labelsProvider).labels) '${BarKeys.label}${label.id}',
  ];
}

/// The libraries among [sideBarKeys].
List<ViewModel> sideBarViews(BuildContext context, WidgetRef ref) {
  final byId = {for (final view in ref.watch(viewsProvider.select((value) => value.views))) view.id: view};
  return [
    for (final key in sideBarKeys(context, ref))
      if (key.startsWith(BarKeys.library)) ?byId[key.substring(2)],
  ];
}

/// Lists [view] in the side bar again, or takes it off. A library that was
/// open stays open, on the Library tab.
void setLibraryInSideBar(BuildContext context, WidgetRef ref, ViewModel view, bool shown) {
  final kind = barKindOf(context);
  if (kind == BarKind.phone) {
    ref.read(clientSettingsProvider.notifier).setLibraryInSideBar(view.id, shown);
  } else {
    ref.read(arrangementProvider).showInBar(kind, '${BarKeys.library}${view.id}', shown);
  }
}

/// Opens the library or label [key] of the bar.
void openBarPage(BuildContext context, WidgetRef ref, String key) {
  final id = key.substring(2);
  if (key.startsWith(BarKeys.label)) {
    showLibraryPage(context.router.root, LabelRoute(labelId: id));
    return;
  }
  final view = ref.read(viewsProvider).views.where((view) => view.id == id).firstOrNull;
  view?.navigateToView(context, ref);
}

/// What a library's entry in the bar offers, wherever the bar is drawn - the
/// side bar, the television's, the phone's drawer: the one menu of a library
/// shortcut.
List<ItemAction> libraryShortcutActions(BuildContext context, WidgetRef ref, ViewModel view) => [
      // Scanning is the server's to allow.
      if (ref.read(userProvider)?.isAdmin ?? false)
        ItemActionButton(
          label: Text(context.localized.scanLibrary),
          icon: const Icon(IconsaxPlusLinear.refresh),
          action: () => showRefreshPopup(context, view.id, view.name),
        ),
      if (barKindOf(context) == BarKind.phone) barPlaceAction(context, ref, '${BarKeys.library}${view.id}'),
      ItemActionButton(
        label: Text(context.localized.removeFromSideBar),
        icon: const Icon(IconsaxPlusLinear.minus_cirlce),
        action: () => setLibraryInSideBar(context, ref, view, false),
      ),
      arrangeAction(context, bar: true),
    ];

/// A label's entry in a side bar.
class LabelNavigationItem extends ConsumerWidget {
  const LabelNavigationItem({
    required this.barKey,
    required this.expandedSideBar,
    required this.shouldExpand,
    this.toolTipPosition = TooltipPosition.right,
    this.litFocusNode,
    super.key,
  });

  final String barKey;
  final bool expandedSideBar;
  final bool shouldExpand;
  final TooltipPosition toolTipPosition;

  /// See [ViewNavigationItem.litFocusNode].
  final FocusNode? litFocusNode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = placedLook(context, ref.watch, barKey, home: false);
    if (look == null) return const SizedBox.shrink();
    final selected = shownBarPage(context.router) == barKey;
    final id = barKey.substring(2);
    final phone = barKindOf(context) == BarKind.phone;
    // In a phone's drawer every label is there: nothing to take out of it.
    final actions = phone
        ? [
            ...labelPlaceActions(context, ref, id),
            editLabelAction(context, ref.read, barKey),
            arrangeAction(context, bar: true),
          ]
        : barEntryActions(context, ref, barKey);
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
                child: Text(look.name, style: Theme.of(context).textTheme.titleSmall),
              ),
            ),
      position: toolTipPosition,
      child: NavigationButton(
        label: look.name,
        selected: selected,
        focusNode: selected ? litFocusNode : null,
        onPressed: () => openBarPage(context, ref, barKey),
        onLongPress: () => showSideBarEntryMenu(context, actions, title: look.name),
        onSecondaryTapDown: (details) => showSideBarEntryMenu(context, actions, at: details.globalPosition),
        trailing: actions,
        horizontal: true,
        expanded: shouldExpand,
        selectedIcon: Icon(look.boldIcon),
        icon: Icon(look.icon),
      ),
    );
  }
}

/// Opens an entry's menu: at the pointer for a right click ([at]); under the
/// entry with a mouse otherwise, and as the app's sheet for a finger or a
/// remote (see [showItemActions]) - a long press, a long OK, the menu key.
///
/// An entry its menu took off the bar cannot have the selection back when the
/// menu closes, and it fell to the page: it goes to the bar's lit entry
/// instead - the Library tab's, when the library was the one open.
Future<void> showSideBarEntryMenu(BuildContext context, List<ItemAction> actions, {Offset? at, String? title}) async {
  if (at != null) {
    await showLookMenu(
      context: context,
      anchor: SurfaceAnchor.point(at),
      items: actions.popupMenuItems(useIcons: true),
    );
    return;
  }
  await showItemActions(context, actions, useIcons: true, title: title);
  // After the frame that takes the entry away, if one does, and once the
  // sheet has gone: the bar takes no selection while one is over it.
  void refocus(int frames) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted || focusNavBar() || frames == 0) return;
      refocus(frames - 1);
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  refocus(60);
}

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
        action: () =>
            ref.read(savedLibraryFiltersProvider.notifier).save(filter.copyWith(showInSideBar: false)),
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
        onSecondaryTapDown: (details) => showSideBarEntryMenu(context, actions, at: details.globalPosition),
        onLongPress: () => showSideBarEntryMenu(context, actions, title: filter.name),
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
    // Rebuilt for whether scanning is offered.
    ref.watch(userProvider.select((user) => user?.isAdmin ?? false));
    final actions = libraryShortcutActions(context, ref, view);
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
        () => view.navigateToView(context, ref),
        focusNode: selected ? litFocusNode : null,
        onSecondaryTapDown: (details) => showSideBarEntryMenu(context, actions, at: details.globalPosition),
        onLongPress: () => showSideBarEntryMenu(context, actions, title: view.name),
        trailing: actions,
      ),
    );
  }
}
