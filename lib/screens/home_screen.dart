import 'dart:async';

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/dashboard_mode_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/unsent_progress_provider.dart';
import 'package:chudder/providers/window_title_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/labels_sync_host.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_sync.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/global_hotkeys.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/navigation_scaffold/components/destination_model.dart';
import 'package:chudder/widgets/navigation_scaffold/home_destinations.dart';
import 'package:chudder/widgets/navigation_scaffold/navigation_scaffold.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/syncplay/syncplay_session_offer.dart';
import 'package:chudder/widgets/external_open_host.dart';

enum HomeTabs {
  dashboard,
  library,
  favorites,
  seerr,
  sync,

  /// A tab like the others, but added after them - last, so the indices the
  /// others had stay what they were.
  search,

  /// Settings, and the control panel opened from it. Not an entry among the
  /// others in the bar: the profile picture at the bottom of it is this tab's
  /// button, and lights while the tab is showing.
  ///
  /// It used to be a page over Home, which took the bar away while it was
  /// open - and the pages under it, told the bar was gone, came back from it
  /// laid out as though it still was.
  settings;

  const HomeTabs();

  IconData get icon => switch (this) {
        HomeTabs.dashboard => IconsaxPlusLinear.home_1,
        HomeTabs.library => IconsaxPlusLinear.book,
        HomeTabs.favorites => IconsaxPlusLinear.heart,
        HomeTabs.seerr => IconsaxPlusLinear.discover_1,
        HomeTabs.sync => IconsaxPlusLinear.document_download,
        HomeTabs.search => IconsaxPlusLinear.search_normal_1,
        HomeTabs.settings => IconsaxPlusLinear.setting_3,
      };

  IconData get selectedIcon => switch (this) {
        HomeTabs.dashboard => IconsaxPlusBold.home_1,
        HomeTabs.library => IconsaxPlusBold.book,
        HomeTabs.favorites => IconsaxPlusBold.heart,
        HomeTabs.seerr => IconsaxPlusBold.discover,
        HomeTabs.sync => IconsaxPlusBold.document_download,
        HomeTabs.search => IconsaxPlusBold.search_normal_1,
        HomeTabs.settings => IconsaxPlusBold.setting_3,
      };

  /// The name of the stack this tab keeps its pages on (routes/tab_stack.dart).
  String get stackName => '${name[0].toUpperCase()}${name.substring(1)}Tab';

  /// This tab as the tabs router knows it: a stack with the tab's own page
  /// first, and whatever was opened from there above it.
  PageRouteInfo get route => PageRouteInfo(stackName);

  /// This enum's declaration order IS the tabs router's route order - the
  /// `routes:` list in [HomeScreen] is built from it. Every tab keeps its
  /// index whether or not its button is shown, so hiding Seerr or Downloads
  /// cannot shift what the others point at.

  /// Shows this tab. See [showHomeTab].
  void navigate(BuildContext context) => showHomeTab(context.router.root, this);

  String label(BuildContext context) => switch (this) {
        HomeTabs.dashboard => context.localized.dashboard,
        HomeTabs.library => context.localized.library(0),
        HomeTabs.favorites => context.localized.favorites,
        HomeTabs.seerr => 'Seerr',
        HomeTabs.sync => context.localized.navigationSync,
        HomeTabs.search => context.localized.search,
        HomeTabs.settings => context.localized.settings,
      };
}

/// Whether the Settings tab is what is on screen: Home on top, and Settings
/// its active tab. What lights the profile picture in every bar.
bool settingsTabShown(StackRouter root) =>
    root.current.name == HomeRoute.name &&
    root.innerRouterOf<TabsRouter>(HomeRoute.name)?.activeIndex == HomeTabs.settings.index;

/// Fires once the Search tab has been shown by [showHomeTab]: pressing the
/// tab is asking to type, so its search field takes the selection.
///
/// The tab keeps its page alive while the others are showing, so the field's
/// own one-off autofocus only ever fires the first time. The page listens for
/// this instead - see `LibrarySearchScreen`.
final SearchTabShownSignal searchTabShown = SearchTabShownSignal();

class SearchTabShownSignal extends ChangeNotifier {
  void fire() => notifyListeners();
}

/// Shows [tab], from wherever the app is.
///
/// Every tab keeps the pages opened on it, so another tab comes back exactly
/// as it was left. The tab already on screen goes back to its own page
/// instead: pressing it again is how its pages are cleared. Pages over Home -
/// a film opened straight from a link - are closed first.
void showHomeTab(StackRouter root, HomeTabs tab) {
  _switchHomeTab(root, tab);
  if (tab == HomeTabs.search) {
    // After the frame that builds or reveals the page, so it is there to hear.
    WidgetsBinding.instance.addPostFrameCallback((_) => searchTabShown.fire());
  }
}

void _switchHomeTab(StackRouter root, HomeTabs tab) {
  final tabsRouter = root.innerRouterOf<TabsRouter>(HomeRoute.name);
  if (tabsRouter == null) {
    root.navigate(HomeRoute(children: [tab.route]));
    return;
  }
  if (root.current.name != HomeRoute.name) {
    root.popUntilRouteWithName(HomeRoute.name);
    tabsRouter.setActiveIndex(tab.index);
    return;
  }
  if (tabsRouter.activeIndex == tab.index) {
    final stack = tabsRouter.stackRouterOfIndex(tab.index);
    stack?.popUntilRoot();
    // Settings' own page holds pages of its own - the one open beside the
    // list, or over it on a narrow screen. Back to the list; a wide screen
    // opens its first page beside it again (see `SettingsScreen`).
    if (tab == HomeTabs.settings) stack?.innerRouterOf<TabsRouter>(SettingsRoute.name)?.setActiveIndex(0);
  } else {
    tabsRouter.setActiveIndex(tab.index);
  }
}

/// Home's tabs, in the tabs router's order - which is the enum's.
final List<PageRouteInfo> _tabRoutes = [for (final tab in HomeTabs.values) tab.route];

@RoutePage()
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  Future<void> _showDashboardSwitcher(BuildContext context) async {
    // Back to the dashboard's own page, whichever of the two it now is.
    void showDashboard() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final tabsRouter = AutoTabsRouter.of(context);
        tabsRouter.setActiveIndex(HomeTabs.dashboard.index);
        tabsRouter.stackRouterOfIndex(HomeTabs.dashboard.index)?.popUntilRoot();
      });
    }

    await showBottomSheetPill(
      context: context,
      content: (sheetContext, _) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(IconsaxPlusLinear.home_1),
              title: Text(sheetContext.localized.dashboard),
              onTap: () {
                Navigator.of(sheetContext).pop();
                ref.read(musicDashboardModeProvider.notifier).state = false;
                ref.read(windowTitleProvider.notifier).refreshTitle();
                showDashboard();
              },
            ),
            ListTile(
              leading: const Icon(IconsaxPlusLinear.music),
              title: Text(context.localized.musicDashboard),
              onTap: () {
                Navigator.of(sheetContext).pop();
                ref.read(musicDashboardModeProvider.notifier).state = true;
                ref.read(windowTitleProvider.notifier).refreshTitle();
                showDashboard();
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    List<DestinationModel> buildDestinations(BuildContext context) => buildHomeDestinations(
          context,
          ref,
          navigateTab: (tab) => tab.navigate(context),
          // Onto the tab on screen, like everything else opened from it.
          navigateRoute: (route) => context.router.push(route),
          onDashboardLongPress: () => _showDashboardSwitcher(context),
        );

    return NotificationManagerInitializer(
      child: SettingsSyncHost(
        child: LabelsSyncHost(
          child: GlobalHotkeys(
            enabledHotkeys: GlobalHotKeys.values.toSet(),
            // No hero controller up here: every tab is a navigator of its own, and
            // each brings its own controller (routes/tab_stack.dart).
            child: AutoTabsRouter(
              // Fixed and complete: the tabs router indexes THIS list, so every
              // tab must be present even when its button is hidden.
              routes: _tabRoutes,
              builder: (context, child) {
                final tabsRouter = AutoTabsRouter.of(context);
                final destinations = buildDestinations(context);
                // A page opened on a tab is news to the root router, not to the
                // tabs router - so the root is what this listens to, to know
                // whether the tab is on its own page or on one opened from it.
                return ListenableBuilder(
                  listenable: tabsRouter.root,
                  builder: (context, _) {
                    final tabStack = tabsRouter.stackRouterOfIndex(tabsRouter.activeIndex);
                    return _OfflineTabRedirect(
                      child: _LaunchSessionRestore(
                        child: NavigationScaffold(
                            destinations: destinations,
                            // Asked, not inferred. The active tab is a fact the tabs
                            // router holds; it used to be guessed from the current
                            // route name, and anything that was not a tab read as no
                            // tab at all - which hid the bar and the drawer with it.
                            currentIndex: destinations.indexWhere(
                              (destination) => destination.tab.index == tabsRouter.activeIndex,
                            ),
                            activeTab: HomeTabs.values[tabsRouter.activeIndex],
                            atTabRoot: (tabStack?.stack.length ?? 1) <= 1,
                            // The page on top of the tab: another one brings the
                            // bottom bar back up.
                            pageKey: (tabStack?.stack.length, tabStack?.stack.lastOrNull?.key),
                            nestedChild: child,
                          ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Picks up what the last run of the app left going: a cast that is still
/// running - the TV kept playing after the app was closed, and its controls
/// belong on screen again - a SyncPlay group it was in (see
/// [SyncPlaySessionOfferHost]), and progress the server never got (see
/// [UnsentProgress]). Once per run of the app.
class _LaunchSessionRestore extends ConsumerStatefulWidget {
  const _LaunchSessionRestore({required this.child});

  final Widget child;

  @override
  ConsumerState<_LaunchSessionRestore> createState() => _LaunchSessionRestoreState();
}

class _LaunchSessionRestoreState extends ConsumerState<_LaunchSessionRestore> {
  static bool _launchHandled = false;

  @override
  void initState() {
    super.initState();
    if (_launchHandled) return;
    _launchHandled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(unsentProgressProvider).start();
      // The session this device left running, or else any cast of ours
      // playing in the house.
      unawaited(() async {
        final notifier = ref.read(castProvider.notifier);
        await notifier.restoreSession();
        await notifier.autoJoinRunningCast();
      }());
    });
  }

  @override
  // Files opened with Chudder from outside it play once the app is here.
  Widget build(BuildContext context) => SyncPlaySessionOfferHost(child: ExternalOpenHost(child: widget.child));
}

/// Opens the downloads when the app starts without a connection - and only
/// then.
///
/// This used to switch to Downloads on every move into offline, and a phone
/// has plenty of those that are nothing of the sort: back from the
/// background, off the home wifi, a stale connection after the network
/// changed. Each of them yanked the user off whatever they were looking at.
/// A tab changing under the user's finger is never right, so a move into
/// offline once the app is in use changes nothing: the offline chip says so,
/// and every page falls back to what is on disk by itself. Coming back
/// online refreshes the page on screen (see `PullToRefresh`) and leaves the
/// user where they are.
///
/// What is left is a launch that never reached the server, onto a home page
/// the user has not moved from yet, with something downloaded to watch -
/// there the downloads are the useful place to land.
class _OfflineTabRedirect extends ConsumerWidget {
  const _OfflineTabRedirect({required this.child});

  final Widget child;

  /// Once per run of the app: only the first verdict after launch counts.
  static bool _launchHandled = false;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<bool>(offlineStateProvider, (previous, next) {
      if (previous == true || !next) return;
      if (_launchHandled) return;
      _launchHandled = true;
      // A launch that reached the server first is not an offline launch, and
      // losing the connection later is one of the moves described above.
      if (!DeviceCan.download ||
          !shouldOpenDownloadsOnOfflineLaunch(
            serverEverAnswered: ref.read(connectivityStatusProvider.notifier).everConfirmed,
            hasSyncedItems: ref.read(syncProvider).items.isNotEmpty,
          )) {
        return;
      }
      // Not from inside the listener: it runs while this tree is building, and
      // switching tabs there modifies the router's providers mid-build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final tabsRouter = AutoTabsRouter.of(context);
        // Only from the untouched home page: a user who has already gone
        // somewhere chose where to be.
        if (tabsRouter.activeIndex != HomeTabs.dashboard.index) return;
        if ((tabsRouter.stackRouterOfIndex(HomeTabs.dashboard.index)?.stack.length ?? 1) > 1) return;
        tabsRouter.setActiveIndex(HomeTabs.sync.index);
      });
    });
    return child;
  }
}

/// Whether a move into offline should open the downloads: only on a launch
/// that never reached the server, and only with something downloaded there.
@visibleForTesting
bool shouldOpenDownloadsOnOfflineLaunch({required bool serverEverAnswered, required bool hasSyncedItems}) =>
    !serverEverAnswered && hasSyncedItems;
