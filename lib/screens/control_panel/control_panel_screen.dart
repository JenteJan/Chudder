import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/theme_extensions.dart';

@RoutePage()
class ControlPanelScreen extends ConsumerStatefulWidget {
  const ControlPanelScreen({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ControlPanelScreenState();
}

class _ControlPanelScreenState extends ConsumerState<ControlPanelScreen> {
  final scrollController = ScrollController();
  final minVerticalPadding = 20.0;
  late LayoutMode lastAdaptiveLayout = AdaptiveLayout.layoutModeOf(context);

  @override
  Widget build(BuildContext context) {
    return AutoTabsRouter(
      builder: (context, content) {
        checkForNullIndex(context);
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
              : Row(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 2, child: _leftPane(context)),
                    Expanded(
                      flex: 3,
                      child: SettingsContentPane(child: content),
                    ),
                  ],
                ),
        );
      },
    );
  }

  //We have to navigate to the first screen after switching layouts && index == 0 otherwise the dual-layout is empty
  void checkForNullIndex(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.delayed(const Duration(milliseconds: 125));
      if (!context.mounted) return;
      if (AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual && context.tabsRouter.activeIndex == 0) {
        const ControlDashboardRoute().navigate(context);
      }
    });
  }

  Widget _leftPane(BuildContext context) {
    void navigateTo(PageRouteInfo route) => context.tabsRouter.navigate(route);

    bool containsRoute(PageRouteInfo route) =>
        AdaptiveLayout.layoutModeOf(context) == LayoutMode.dual && context.tabsRouter.current.name == route.routeName;

    // The remote starts on the page open beside the list (see the settings
    // list), the dashboard when none is.
    final pages = <PageRouteInfo>[
      const ControlDashboardRoute(),
      const ControlServerRoute(),
      const ControlUsersRoute(),
      const ControlLibrariesRoute(),
      const ControlLiveTvRoute(),
      const ControlActiveTasksRoute(),
    ];
    final openPage = pages.where(containsRoute).firstOrNull?.routeName ?? ControlDashboardRoute.name;
    bool startsHere(PageRouteInfo route) => route.routeName == openPage;

    return Padding(
      padding: EdgeInsetsDirectional.only(start: AdaptiveLayout.of(context).sideBarWidth),
      child: Container(
        color: context.colors.surface,
        child: SettingsScaffold(
          label: context.localized.controlPanel,
          scrollController: scrollController,
          showBackButtonNested: true,
          showUserIcon: true,
          items: [
            SettingsLabelDivider(label: context.localized.server),
            SettingsListTile(
              label: Text(context.localized.dashboard),
              subLabel: Text(context.localized.dashboardDesc),
              selected: containsRoute(const ControlDashboardRoute()),
              autoFocus: startsHere(const ControlDashboardRoute()),
              icon: IconsaxPlusLinear.data_2,
              onTap: () => navigateTo(const ControlDashboardRoute()),
            ),
            SettingsListTile(
              label: Text(context.localized.server),
              subLabel: Text(context.localized.controlPanelServerDesc),
              selected: containsRoute(const ControlServerRoute()),
              autoFocus: startsHere(const ControlServerRoute()),
              icon: IconsaxPlusLinear.barcode,
              onTap: () => navigateTo(const ControlServerRoute()),
            ),
            SettingsListTile(
              label: Text(context.localized.users),
              selected: containsRoute(const ControlUsersRoute()),
              autoFocus: startsHere(const ControlUsersRoute()),
              icon: IconsaxPlusLinear.user,
              onTap: () => navigateTo(const ControlUsersRoute()),
            ),
            SettingsLabelDivider(label: context.localized.library(2)),
            SettingsListTile(
              label: Text(context.localized.library(2)),
              selected: containsRoute(const ControlLibrariesRoute()),
              autoFocus: startsHere(const ControlLibrariesRoute()),
              icon: IconsaxPlusLinear.book,
              onTap: () => navigateTo(const ControlLibrariesRoute()),
            ),
            SettingsListTile(
              label: Text(context.localized.liveTV),
              subLabel: Text(context.localized.liveTvManageTunersEpg),
              selected: containsRoute(const ControlLiveTvRoute()),
              autoFocus: startsHere(const ControlLiveTvRoute()),
              icon: IconsaxPlusLinear.video_circle,
              onTap: () => navigateTo(const ControlLiveTvRoute()),
            ),
            SettingsLabelDivider(label: context.localized.advanced),
            SettingsListTile(
              label: Text(context.localized.plannedTasks),
              selected: containsRoute(const ControlActiveTasksRoute()),
              autoFocus: startsHere(const ControlActiveTasksRoute()),
              icon: IconsaxPlusLinear.timer_1,
              onTap: () => navigateTo(const ControlActiveTasksRoute()),
            ),
          ],
        ),
      ),
    );
  }
}
