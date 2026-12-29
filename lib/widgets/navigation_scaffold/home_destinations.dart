import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_items.dart';
import 'package:chudder/screens/arrange/bar_editor.dart';
import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/providers/window_title_provider.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/dashboard_mode_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/adaptive_fab.dart';
import 'package:chudder/widgets/navigation_scaffold/components/destination_model.dart';

/// The entries in the navigation bar, wherever the bar is drawn.
///
/// Home builds these for its tabs, and the chrome that stays up over a details
/// page builds the same list - so a film's page and the dashboard show one
/// bar, not two that drifted apart. [navigateTab] is how a tab is reached from
/// wherever the bar is - see `showHomeTab`; [navigateRoute] opens a page on
/// the tab on screen. As the bar of [kind] is arranged, or without one every
/// tab there is, in the usual order.
List<DestinationModel> buildHomeDestinations(
  BuildContext context,
  WidgetRef ref, {
  required void Function(HomeTabs tab) navigateTab,
  required void Function(PageRouteInfo route) navigateRoute,
  BarKind? kind,
}) {
  final canDownload = ref.watch(showSyncButtonProviderProvider);
  final isMusicDashboardMode = ref.watch(musicDashboardModeProvider);
  final seerrAuthenticated = ref.watch(
    userProvider.select((user) => user?.seerrCredentials?.isConfigured ?? false),
  );

  final keys = kind == null
      ? [
          HomeTabs.dashboard,
          HomeTabs.search,
          HomeTabs.library,
          HomeTabs.favorites,
          HomeTabs.seerr,
          HomeTabs.sync,
        ].map((tab) => tab.name)
      // The libraries and labels are among a phone's entries; a side bar has
      // them under its tabs, see `SideNavigationButtons`.
      : ref
            .watch(barArrangementProvider(kind))
            .where((place) => place.shown && (kind == BarKind.phone || !BarKeys.underTabs(place.key)))
            .map((place) => place.key);
  // Held in a phone's bar an entry opens the bar itself, to arrange on the
  // spot, with what else there is to do with that entry.
  void Function(BuildContext)? held([List<ItemAction> more = const []]) =>
      kind == BarKind.phone ? (context) => showBarEditor(context, more: more) : null;
  DestinationModel? page(String key) {
    final look = placedLook(context, ref.watch, key, home: false);
    if (look == null || isMusicDashboardMode) return null;
    return DestinationModel(
      tab: HomeTabs.library,
      page: key,
      label: look.name,
      icon: Icon(look.icon),
      selectedIcon: Icon(look.boldIcon),
      action: () => openBarPage(context, ref, key),
      menu: (context) => barEntryActions(context, ref, key),
      hold: held([if (key.startsWith(BarKeys.label)) editLabelAction(context, ref.read, key)]),
    );
  }

  return keys
      .map((key) {
        if (BarKeys.underTabs(key)) return page(key);
        final e = HomeTabs.values.byName(key);
        List<ItemAction> menu(BuildContext context) => barEntryActions(context, ref, key);
        switch (e) {
          case HomeTabs.dashboard:
            return DestinationModel(
              tab: e,
              label: context.localized.navigationDashboard,
              icon: Icon(
                isMusicDashboardMode ? IconsaxPlusLinear.music_square : IconsaxPlusLinear.home_1,
              ),
              selectedIcon: Icon(
                isMusicDashboardMode ? IconsaxPlusBold.music_square : IconsaxPlusBold.home_1,
              ),
              route: const DashboardRoute(),
              action: () => navigateTab(e),
              menu: (context) => _homeActions(context, ref),
              hold: held(_homeActions(context, ref, bar: false)),
            );
          case HomeTabs.search:
            // A tab like the others, with a stack of its own: what you open
            // from the results is still there when you come back to them.
            return DestinationModel(
              tab: e,
              menu: menu,
              hold: held(),
              label: context.localized.navigationSearch,
              icon: Icon(e.icon),
              selectedIcon: Icon(e.selectedIcon),
              action: () => navigateTab(e),
            );
          case HomeTabs.favorites:
            return DestinationModel(
              tab: e,
              menu: menu,
              hold: held(),
              label: context.localized.navigationFavorites,
              icon: Icon(e.icon),
              selectedIcon: Icon(e.selectedIcon),
              route: const FavouritesRoute(),
              floatingActionButton: AdaptiveFab(
                context: context,
                title: context.localized.filter(0),
                key: Key(e.name.capitalize()),
                onPressed: () => navigateRoute(LibrarySearchRoute(favourites: true)),
                child: const Icon(IconsaxPlusLinear.filter),
              ),
              action: () => navigateTab(e),
            );
          case HomeTabs.seerr:
            if (seerrAuthenticated) {
              return DestinationModel(
                tab: e,
                menu: menu,
                hold: held(),
                label: context.localized.discover,
                icon: Icon(e.icon),
                selectedIcon: Icon(e.selectedIcon),
                route: const SeerrRoute(),
                activeRouteName: SeerrSearchRoute.name,
                floatingActionButton: AdaptiveFab(
                  context: context,
                  title: context.localized.search,
                  key: Key(e.name.capitalize()),
                  onPressed: () => navigateRoute(SeerrSearchRoute(
                    mode: SeerrSearchMode.search,
                  )),
                  child: const Icon(IconsaxPlusLinear.search_normal_1),
                ),
                action: () => navigateTab(e),
              );
            }
          case HomeTabs.sync:
            if (canDownload && !kIsWeb) {
              return DestinationModel(
                tab: e,
                menu: menu,
                hold: held(),
                label: context.localized.navigationSync,
                icon: Icon(e.icon),
                badge: Consumer(
                  builder: (context, ref, child) {
                    final length = ref.watch(activeDownloadTasksProvider.select((value) => value.length));
                    // A failure outranks a count: it is the thing that needs
                    // a hand, and it used to go unseen until the tab was
                    // opened - if it was noticed at all.
                    final failed = ref.watch(downloadQueueProvider.select((queue) => queue.values.any((e) => e.isFailed)));
                    if (failed) {
                      final colors = Theme.of(context).colorScheme;
                      return CircleAvatar(
                        radius: 10,
                        backgroundColor: colors.error,
                        foregroundColor: colors.onError,
                        child: const FittedBox(child: Text("!")),
                      );
                    }
                    return length != 0
                        ? CircleAvatar(
                            radius: 10,
                            child: FittedBox(
                              child: Text(length.toString()),
                            ),
                          )
                        : const SizedBox.shrink();
                  },
                ),
                selectedIcon: Icon(e.selectedIcon),
                route: const SyncedRoute(),
                action: () => navigateTab(e),
              );
            }
          case HomeTabs.library:
            if (!isMusicDashboardMode) {
              return DestinationModel(
                tab: e,
                menu: menu,
                hold: held(),
                label: context.localized.library(0),
                icon: Icon(e.icon),
                selectedIcon: Icon(e.selectedIcon),
                route: const LibraryRoute(),
                action: () => navigateTab(e),
              );
            }
          // Not in [order]: the profile picture at the foot of the bar is
          // this tab's button.
          case HomeTabs.settings:
            break;
        }
        return null;
      })
      .nonNulls
      .toList();
}

/// Home's own menu in the bar: which of the two it is, and where it and the
/// bar are arranged.
List<ItemAction> _homeActions(BuildContext context, WidgetRef ref, {bool bar = true}) {
  final root = context.router.root;
  final music = ref.read(musicDashboardModeProvider);
  final mode = ref.read(musicDashboardModeProvider.notifier);
  final title = ref.read(windowTitleProvider.notifier);
  void show({required bool music}) {
    mode.state = music;
    title.refreshTitle();
    // To the page itself, whichever of the two it now is.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      showHomeTab(root, HomeTabs.dashboard);
      root.innerRouterOf<TabsRouter>(HomeRoute.name)?.stackRouterOfIndex(HomeTabs.dashboard.index)?.popUntilRoot();
    });
  }

  return [
    ItemActionButton(
      selected: !music,
      icon: const Icon(IconsaxPlusLinear.home_1),
      label: Text(context.localized.navigationDashboard),
      action: () => show(music: false),
    ),
    ItemActionButton(
      selected: music,
      icon: const Icon(IconsaxPlusLinear.music),
      label: Text(context.localized.musicDashboard),
      action: () => show(music: true),
    ),
    ItemActionDivider(),
    arrangeAction(context),
    if (bar) arrangeAction(context, bar: true),
  ];
}
