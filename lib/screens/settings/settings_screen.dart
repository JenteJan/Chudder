import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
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
import 'package:chudder/widgets/keyboard/slide_in_keyboard.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';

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

  // The client settings rows need these; the search builds those rows too, so
  // they live here rather than only on the page itself.
  //
  // Made in initState, not lazily: a lazy initialiser that reads `ref` resolves
  // on first use, and when nothing had built the rows that first use was
  // dispose - where `ref` is already gone and throws mid-unmount, leaving a
  // tree that cannot build another frame.
  late final TextEditingController nextUpDaysEditor;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(clientSettingsProvider);
    nextUpDaysEditor = TextEditingController(text: (settings.nextUpDateCutoff?.inDays ?? 14).toString());
  }

  @override
  void dispose() {
    searchController.dispose();
    nextUpDaysEditor.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AutoTabsRouter(
      builder: (context, content) {
        return PopScope(
          canPop: context.tabsRouter.activeIndex == 0 || AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) {
              context.tabsRouter.setActiveIndex(0);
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
              : ValueListenableBuilder(
                  valueListenable: isKeyboardOpen,
                  // The app's keyboard takes the left of a narrow screen (a
                  // television) and the list's search results show beside
                  // it; the page squeezed in next to them was a strip with a
                  // word to a line, so it steps aside until the keys go.
                  builder: (context, keyboardOpen, _) {
                    final pageAside = keyboardOpen && MediaQuery.sizeOf(context).width < 900;
                    return Row(
                      mainAxisSize: MainAxisSize.max,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Each a column of its own to a remote: up and down stay in it.
                        Expanded(flex: 2, child: DpadPane(child: _leftPane(context))),
                        if (!pageAside)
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
                    );
                  },
                ),
        );
      },
    );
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
    void navigateTo(PageRouteInfo route) => context.tabsRouter.navigate(route);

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
      const ClientSettingsRoute(),
      const ControlPanelSelectionRoute(),
      const ProfileSettingsRoute(),
      const PlayerSettingsRoute(),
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
                nextUpDaysEditor: nextUpDaysEditor,
              )),
            ),
            if (searchQuery.trim().isNotEmpty)
              ...buildSettingsSearchResults(
                context,
                ref,
                searchQuery,
                setState: setState,
                nextUpDaysEditor: nextUpDaysEditor,
                onNavigate: navigateTo,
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
                autoFocus: startsHere(const ClientSettingsRoute()),
                selected: containsRoute(const ClientSettingsRoute()),
                icon: deviceIcon,
                onTap: () => navigateTo(const ClientSettingsRoute()),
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
                selected: containsRoute(const PlayerSettingsRoute()),
                autoFocus: startsHere(const PlayerSettingsRoute()),
                icon: IconsaxPlusLinear.video_play,
                onTap: () => navigateTo(const PlayerSettingsRoute()),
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
