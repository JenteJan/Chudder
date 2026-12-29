import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/update_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/settings/client_settings_page.dart';
import 'package:chudder/screens/settings/quick_connect_window.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/settings_search.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/theme_extensions.dart';
import 'package:chudder/util/window_actions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/shared/back_clears_search.dart';

@RoutePage()
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final scrollController = ScrollController();
  final minVerticalPadding = 20.0;
  late LayoutMode lastAdaptiveLayout = AdaptiveLayout.layoutModeOf(context);

  final searchController = TextEditingController();
  String searchQuery = "";

  /// Whether the category open was opened from the search: back from it is to
  /// what was found, where that is not still beside it.
  bool _openedFromSearch = false;

  @override
  void dispose() {
    searchController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Round the page and not only the field: scrolled down the results, the
    // list has dropped the field, and back left with the search typed in.
    return BackClearsSearch(
      controller: searchController,
      onClear: () => setState(() => searchQuery = ""),
      child: _pages(),
    );
  }

  Widget _pages() {
    return AutoTabsRouter(
      builder: (context, content) {
        final dual = AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual;
        final tabs = context.tabsRouter;
        // From a category back to its page's list, from a page to the list
        // of pages, where that is not beside it.
        final page = tabs.activeIndex == 0 ? null : _pageOfOpenCategory(tabs);
        return PopScope(
          canPop: page == null && (tabs.activeIndex == 0 || dual),
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (page != null && (dual || !_openedFromSearch)) {
              tabs.navigate(page);
            } else {
              tabs.setActiveIndex(0);
            }
          },
          child: AdaptiveLayout.layoutModeOf(context) == LayoutMode.single
              ? Card(
                  elevation: 0,
                  child: Stack(
                    children: [
                      _leftPane(context),
                      // Clear of the bar like the list under it: a tablet
                      // can have one page at a time and the bar beside it.
                      Padding(
                        padding: EdgeInsetsDirectional.only(start: AdaptiveLayout.of(context).sideBarWidth),
                        child: content,
                      ),
                    ],
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Each a column of its own to a remote: up and down stay in it.
                    Expanded(flex: 2, child: DpadPane(child: _leftPane(context))),
                    Expanded(
                      flex: 3,
                      child: DpadPane(
                        child: SettingsContentPane(
                          // Nothing chosen yet: the first page sits beside the
                          // list rather than an empty pane.
                          child: context.tabsRouter.activeIndex == 0 ? const ClientSettingsPage() : content,
                        ),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  /// The page whose category is open, showing its list again.
  PageRouteInfo? _pageOfOpenCategory(TabsRouter tabs) {
    if (tabs.current.queryParams.optString('category') == null) return null;
    return switch (tabs.current.name) {
      ClientSettingsRoute.name => ClientSettingsRoute(),
      PlayerSettingsRoute.name => PlayerSettingsRoute(),
      _ => null,
    };
  }

  IconData get deviceIcon {
    if (AdaptiveLayout.of(context).isDesktop) {
      return IconsaxPlusLinear.monitor;
    }
    switch (AdaptiveLayout.viewSizeOf(context)) {
      case ViewSize.phone:
        return IconsaxPlusLinear.mobile;
      case ViewSize.tablet:
        return IconsaxPlusLinear.monitor;
      case ViewSize.desktop:
        return IconsaxPlusLinear.monitor;
      case ViewSize.television:
        return IconsaxPlusLinear.mirroring_screen;
    }
  }

  Widget _leftPane(BuildContext context) {
    void navigateTo(PageRouteInfo route, {bool fromSearch = false}) {
      _openedFromSearch = fromSearch;
      context.tabsRouter.navigate(route);
    }

    // In the wide layout the Chudder page is the one beside the list until
    // another is chosen (see build).
    bool containsRoute(PageRouteInfo route) =>
        AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual &&
        (context.tabsRouter.current.name == route.routeName ||
            (context.tabsRouter.activeIndex == 0 && route.routeName == ClientSettingsRoute.name));

    // The remote starts on the page open beside the list, so its mark and the
    // list's are on one entry. It always started on Chudder: with the Player
    // page open, two entries read as chosen.
    final pages = <PageRouteInfo>[
      ClientSettingsRoute(),
      const ControlPanelSelectionRoute(),
      const ProfileSettingsRoute(),
      PlayerSettingsRoute(),
      const AboutSettingsRoute(),
    ];
    final openPage = pages.where(containsRoute).firstOrNull?.routeName ?? ClientSettingsRoute.name;
    bool startsHere(PageRouteInfo route) => route.routeName == openPage;

    final quickConnectAvailable =
        ref.watch(userProvider.select((value) => value?.serverConfiguration?.quickConnectAvailable ?? false));

    final newRelease = ref.watch(updateProvider.select((value) => value.latestRelease));

    final hasNewUpdate = ref.watch(hasNewUpdateProvider);

    final isAdmin = ref.watch(userProvider.select((value) => value?.isAdmin ?? false));

    return Padding(
      padding: EdgeInsetsDirectional.only(start: AdaptiveLayout.of(context).sideBarWidth),
      child: _SettingsPane(
        child: SettingsScaffold(
          label: context.localized.settings,
          scrollController: scrollController,
          // A tab's own page, with nothing to go back to: the bar is how you
          // leave it, as from every other tab.
          showBackButton: false,
          showUserIcon: true,
          items: [
            SettingsSearchField(
              controller: searchController,
              onChanged: (value) => setState(() => searchQuery = value),
              suggestions: (query) => settingsSuggestions(searchSettings(
                context,
                ref,
                query,
                setState: setState,
              )),
            ),
            if (searchQuery.trim().isNotEmpty)
              ...buildSettingsSearchResults(
                context,
                ref,
                searchQuery,
                setState: setState,
                onNavigate: (route) => navigateTo(route, fromSearch: true),
              )
            else ...[
              if (hasNewUpdate && newRelease != null) ...[
                Card(
                  color: context.colors.secondaryContainer,
                  child: SettingsListTile(
                    label: Text(context.localized.newReleaseFoundTitle(newRelease.version)),
                    subLabel: Text(context.localized.newUpdateFoundOnGithub),
                    icon: IconsaxPlusLinear.information,
                    onTap: () => navigateTo(const AboutSettingsRoute()),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SettingsListTile(
                label: Text(context.localized.settingsClientTitle),
                subLabel: Text(context.localized.settingsClientDesc),
                autoFocus: startsHere(ClientSettingsRoute()),
                selected: containsRoute(ClientSettingsRoute()),
                icon: deviceIcon,
                onTap: () => navigateTo(ClientSettingsRoute()),
              ),
              if (isAdmin)
                SettingsListTile(
                  label: Text(context.localized.controlPanel),
                  subLabel: Text(context.localized.controlPanelDesc),
                  selected: containsRoute(const ControlPanelSelectionRoute()),
                  autoFocus: startsHere(const ControlPanelSelectionRoute()),
                  icon: IconsaxPlusLinear.chart_3,
                  // Onto the Settings tab, over the list, with the bar still
                  // beside it.
                  onTap: () => context.router.push(const ControlPanelRoute()),
                ),
              SettingsListTile(
                label: Text(context.localized.settingsProfileTitle),
                subLabel: Text(context.localized.settingsProfileDesc),
                selected: containsRoute(const ProfileSettingsRoute()),
                autoFocus: startsHere(const ProfileSettingsRoute()),
                icon: IconsaxPlusLinear.security_user,
                onTap: () => navigateTo(const ProfileSettingsRoute()),
              ),
              SettingsListTile(
                label: Text(context.localized.settingsPlayerTitle),
                subLabel: Text(context.localized.settingsPlayerDesc),
                selected: containsRoute(PlayerSettingsRoute()),
                autoFocus: startsHere(PlayerSettingsRoute()),
                icon: IconsaxPlusLinear.video_play,
                onTap: () => navigateTo(PlayerSettingsRoute()),
              ),
              SettingsListTile(
                label: Text(context.localized.about),
                subLabel: Text("Chudder, ${context.localized.latestReleases}"),
                selected: containsRoute(const AboutSettingsRoute()),
                autoFocus: startsHere(const AboutSettingsRoute()),
                leading: Opacity(
                  opacity: 1,
                  child: ChudderIconOutlined(
                    size: 24,
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
                onTap: () => navigateTo(const AboutSettingsRoute()),
              ),
              // The account's own actions apart from the pages: a full rule
              // in line with the rows' words, not a short stub in the middle.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Divider(height: 1, thickness: 1, color: context.colors.onSurface.withValues(alpha: 0.08)),
              ),
              if (quickConnectAvailable)
                SettingsListTile(
                  label: Text(context.localized.settingsQuickConnectTitle),
                  icon: IconsaxPlusLinear.password_check,
                  onTap: () => openQuickConnectDialog(context),
                ),
              if (ref.watch(argumentsStateProvider.select((value) => value.htpcMode)))
                SettingsListTile(
                  label: Text(context.localized.exitFladderTitle),
                  // Leaving the app, not closing a panel: not the app's cross.
                  icon: Icons.power_settings_new_rounded,
                  onTap: () async {
                    showDefaultAlertDialog(
                      context,
                      context.localized.exitFladderTitle,
                      context.localized.exitFladderDesc,
                      (context) async {
                        if (AdaptiveLayout.of(context).isDesktop) {
                          await quitApplication(context);
                        } else {
                          SystemNavigator.pop();
                        }
                      },
                      context.localized.close,
                      (context) => context.pop(),
                      context.localized.cancel,
                    );
                  },
                ),
              SettingsListTile(
                label: Text(context.localized.switchUser),
                // An ordinary row; only signing out is marked as one to mind.
                icon: IconsaxPlusLinear.arrow_swap_horizontal,
                onTap: () async {
                  final router = context.router;
                  await ref.read(userProvider.notifier).logoutUser();
                  router.replaceAll([LoginRoute()]);
                },
              ),
              SettingsListTile(
                label: Text(context.localized.logout),
                icon: IconsaxPlusLinear.logout,
                contentColor: Theme.of(context).colorScheme.error,
                onTap: () {
                  final user = ref.read(userProvider);
                  showLookConfirm(
                    context,
                    danger: true,
                    title: context.localized.logoutUserPopupTitle(user?.name ?? ""),
                    message: context.localized.logoutUserPopupContent(user?.name ?? "", user?.credentials.url ?? ""),
                    confirmLabel: context.localized.logout,
                    onConfirm: (context) async {
                      await ref.read(authProvider.notifier).logOutUser();
                      if (context.mounted) {
                        context.router.replaceAll([LoginRoute()]);
                      }
                    },
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The list of settings pages, on the page's own surface in every look: a
/// glass pane round the list alone (and not the page beside it) made the two
/// columns unequal, and glass the one look with a frame there.
class _SettingsPane extends StatelessWidget {
  const _SettingsPane({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(color: context.colors.surface, child: child);
}
