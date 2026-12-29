import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_items.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/util/localization_helper.dart';

import 'package:chudder/widgets/navigation_scaffold/components/adaptive_fab.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';

class DestinationModel {
  /// Which tab this button selects. The bar shows a subset of the tabs
  /// router's fixed route list, so a button's position is not its index.
  final HomeTabs tab;

  /// The library or label this entry shows on [tab], by its place in the bar
  /// (see `BarKeys`); null for the tab itself.
  final String? page;
  final String label;
  final Widget? icon;
  final Widget? selectedIcon;
  final PageRouteInfo? route;

  /// A root route that counts as being "on" this destination even though it
  /// is not one of Home's tabs - the search page, for the Search entry.
  final String? activeRouteName;
  final Function()? action;
  final String? tooltip;
  final Widget? badge;
  final AdaptiveFab? floatingActionButton;

  /// Custom FAB widget - takes precedence over floatingActionButton if provided
  final Widget? customFab;

  /// What the entry offers when it is held or clicked with the other button.
  final List<ItemAction> Function(BuildContext context)? menu;

  /// What holding it does instead of opening [menu].
  final void Function(BuildContext context)? hold;

  DestinationModel({
    required this.tab,
    this.page,
    this.menu,
    this.hold,
    required this.label,
    this.icon,
    this.selectedIcon,
    this.route,
    this.activeRouteName,
    this.action,
    this.tooltip,
    this.badge,
    this.floatingActionButton,
    this.customFab,
  });

  /// Returns the FAB widget to use - prefers customFab over floatingActionButton.normal
  Widget? get fabWidget => customFab ?? floatingActionButton?.normal;

  /// The corner action for a screen that doesn't define one of its own. Every
  /// overview screen has a button in the same corner doing the same thing.
  static AdaptiveFab searchFab(BuildContext context) => AdaptiveFab(
        context: context,
        title: context.localized.search,
        key: const Key('search_action'),
        onPressed: () => showHomeTab(context.router.root, HomeTabs.search),
        child: const Icon(IconsaxPlusLinear.search_normal_1),
      );

  /// Converts this [DestinationModel] to a [NavigationRailDestination] used in a [NavigationRail].
  NavigationRailDestination toNavigationRailDestination({EdgeInsets? padding}) {
    return NavigationRailDestination(
      icon: icon!,
      label: Text(label),
      selectedIcon: selectedIcon,
      padding: padding,
    );
  }

  /// Converts this [DestinationModel] to a [NavigationDrawerDestination] used in a [NavigationDrawer].
  NavigationDrawerDestination toNavigationDrawerDestination() {
    return NavigationDrawerDestination(
      icon: icon!,
      label: Text(label),
      selectedIcon: selectedIcon,
    );
  }

  /// Converts this [DestinationModel] to a [NavigationDestination] used in a [BottomNavigationBar].
  NavigationDestination toNavigationDestination() {
    return NavigationDestination(
      icon: icon!,
      label: label,
      selectedIcon: selectedIcon,
      tooltip: tooltip,
    );
  }

  Widget toNavigationButton(bool selected, bool horizontal, bool expanded,
      {bool navFocusNode = false, FocusNode? focusNode, Widget? customIcon}) {
    // A context of the entry's own, for its menu to hang off.
    return Builder(
      builder: (context) => NavigationButton(
        label: label,
        selected: selected,
        navFocusNode: navFocusNode,
        focusNode: focusNode,
        badge: badge,
        onPressed: action,
        onLongPress: hold != null
            ? () => hold!(context)
            : menu == null
            ? null
            : () => showSideBarEntryMenu(context, menu!(context), title: label),
        onSecondaryTapDown: hold != null
            ? (_) => hold!(context)
            : menu == null
            ? null
            : (details) => showSideBarEntryMenu(context, menu!(context), at: details.globalPosition),
        trailing: horizontal ? menu?.call(context) ?? const [] : const [],
        horizontal: horizontal,
        expanded: expanded,
        customIcon: customIcon,
        selectedIcon: selectedIcon!,
        icon: icon!,
      ),
    );
  }
}
