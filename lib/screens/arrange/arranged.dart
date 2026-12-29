import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/arrange/bar_editor.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

/// What a row on Home or an entry of the bar is called, and its icon.
typedef PlacedLook = ({String name, IconData icon, IconData boldIcon});

/// The bar this device has.
BarKind barKindOf(BuildContext context) => AdaptiveLayout.televisionOf(context)
    ? BarKind.television
    : AdaptiveLayout.viewSizeOf(context) == ViewSize.phone
    ? BarKind.phone
    : BarKind.desktop;

/// How [key] looks, on Home ([home]) or in the bar. Null once it is gone.
PlacedLook? placedLook(
  BuildContext context,
  T Function<T>(ProviderListenable<T>) read,
  String key, {
  bool home = true,
}) {
  final l10n = context.localized;
  PlacedLook look(String name, IconData icon, [IconData? bold]) => (name: name, icon: icon, boldIcon: bold ?? icon);
  if (key.startsWith(HomeRowKeys.label)) {
    final label = read(labelsProvider).label(key.substring(2));
    return label == null ? null : look(label.title(context), label.lineIcon, label.boldIcon);
  }
  if (key.startsWith(HomeRowKeys.library)) {
    final id = key.substring(2);
    final view = read(viewsProvider).views.where((view) => view.id == id).firstOrNull;
    if (view == null) return null;
    final type = view.collectionType;
    return look(home ? l10n.dashboardRecentlyAdded(view.name) : view.name, type.iconOutlined, type.icon);
  }
  if (!home) {
    final tab = HomeTabs.values.asNameMap()[key];
    if (tab == null) return null;
    final name = switch (tab) {
      HomeTabs.dashboard => l10n.navigationDashboard,
      HomeTabs.seerr => l10n.discover,
      _ => tab.label(context),
    };
    return look(name, tab.icon, tab.selectedIcon);
  }
  return switch (key) {
    HomeRowKeys.carryOn => look(l10n.dashboardContinueWatching, IconsaxPlusLinear.play_circle),
    HomeRowKeys.liveTv => look(l10n.activeTvChannels, IconsaxPlusLinear.radar_1),
    HomeRowKeys.suggestions => look(l10n.arrangeSuggestions, IconsaxPlusLinear.magic_star),
    HomeRowKeys.genres => look(l10n.arrangeGenres, IconsaxPlusLinear.category),
    LibraryRowKeys.latest => look(l10n.latest, IconsaxPlusLinear.calendar_add),
    LibraryRowKeys.played => look(l10n.recentlyPlayed, IconsaxPlusLinear.clock_1),
    LibraryRowKeys.favourites => look(l10n.favorites, IconsaxPlusLinear.heart),
    LibraryRowKeys.similar => look(l10n.similarToRecentlyPlayed, IconsaxPlusLinear.magic_star),
    LibraryRowKeys.rated => look(l10n.highlyRatedUnwatched, IconsaxPlusLinear.star_1),
    _ => null,
  };
}

/// Says what was changed, with the way back - but not on a remote, which
/// cannot reach a button on a message.
void sayArranged(ActionSite site, String message, VoidCallback undo) {
  final remote = AdaptiveLayout.inputDeviceOf(site.context) == InputDevice.dPad;
  FladderSnack.show(
    message,
    context: site.context,
    actionLabel: remote ? null : site.l10n.labelUndo,
    onActionPressed: remote ? null : undo,
  );
}

/// Puts the row [key] on this device's Home, or takes it off, and says so.
Future<void> putOnHome(BuildContext context, String key, bool shown, {bool say = true}) async {
  final site = ActionSite.of(context);
  final name = placedLook(context, site.read, key)?.name ?? '';
  final television = site.read(televisionProvider);
  final arrangement = site.read(arrangementProvider);
  final undo = arrangement.keepHome(television: television);
  if (!await arrangement.showOnHome(key, shown, television: television)) {
    site.snack(site.l10n.arrangeFailed);
    return;
  }
  if (say) sayArranged(site, shown ? site.l10n.arrangeNowOnHome(name) : site.l10n.arrangeGoneFromHome(name), undo);
}

/// Puts the row [key] on [library]'s page, or takes it off, and says so.
void putOnLibrary(BuildContext context, LibraryKey library, String key, bool shown, {bool say = true}) {
  final site = ActionSite.of(context);
  final name = placedLook(context, site.read, key)?.name ?? '';
  final arrangement = site.read(arrangementProvider);
  final undo = arrangement.keepLibrary(library);
  arrangement.setLibrary(library, site.read(libraryRowsProvider(library)).withShown(key, shown));
  if (say) sayArranged(site, shown ? site.l10n.arrangeNowOnPage(name) : site.l10n.arrangeGoneFromPage(name), undo);
}

/// Puts [key] in this device's bar, or takes it out, and says so. A phone's
/// bar that is full opens to choose which one makes room.
Future<void> putInBar(BuildContext context, String key, bool shown, {bool say = true}) async {
  final site = ActionSite.of(context);
  final kind = barKindOf(context);
  final l10n = site.l10n;
  final name = placedLook(context, site.read, key, home: false)?.name ?? '';
  final arrangement = site.read(arrangementProvider);
  final undo = arrangement.keepBar(kind);
  final phone = kind == BarKind.phone;
  void done() {
    if (!say) return;
    sayArranged(site, switch ((shown, phone)) {
      (true, true) => l10n.arrangeNowInBar(name),
      (true, false) => l10n.arrangeNowInSideBar(name),
      (false, true) => l10n.arrangeGoneFromBar(name),
      (false, false) => l10n.arrangeGoneFromSideBar(name),
    }, undo);
  }

  if (arrangement.showInBar(kind, key, shown)) return done();
  await showBarEditor(site.context, put: key);
}

/// Home stays where Back ends up, and Search the way to everything not in
/// the bar.
bool canLeaveBar(String key) => key != HomeTabs.dashboard.name && key != HomeTabs.search.name;

ItemAction editLabelAction(BuildContext context, T Function<T>(ProviderListenable<T>) read, String key) =>
    ItemActionButton(
      icon: const Icon(IconsaxPlusLinear.edit_2),
      label: Text(context.localized.labelEdit),
      action: () {
        final label = read(labelsProvider).label(key.substring(2));
        if (label != null && context.mounted) showLabelEditor(context, label);
      },
    );

/// To where Home is arranged, or [bar] the bar.
ItemAction arrangeAction(BuildContext context, {bool bar = false}) {
  final l10n = context.localized;
  final phone = barKindOf(context) == BarKind.phone;
  final router = context.router;
  return ItemActionButton(
    icon: Icon(bar ? IconsaxPlusLinear.menu_1 : IconsaxPlusLinear.row_vertical),
    label: Text(
      !bar
          ? l10n.arrangeHome
          : phone
          ? l10n.arrangeBar
          : l10n.arrangeSideBar,
    ),
    action: () => bar && phone && context.mounted ? showBarEditor(context) : router.push(ArrangeRoute(bar: bar)),
  );
}

/// To where [library]'s page is arranged.
ItemAction arrangeLibraryAction(BuildContext context, String library) {
  final router = context.router;
  return ItemActionButton(
    icon: const Icon(IconsaxPlusLinear.row_vertical),
    label: Text(context.localized.arrangeLibrary),
    action: () => router.push(ArrangeRoute(library: library)),
  );
}

/// What an entry of the bar offers wherever that bar is drawn.
List<ItemAction> barEntryActions(BuildContext context, WidgetRef ref, String key) {
  return [
    if (canLeaveBar(key)) barPlaceAction(context, ref, key),
    if (key.startsWith(BarKeys.label)) editLabelAction(context, ref.read, key),
    arrangeAction(context, bar: true),
  ];
}

/// Puts [key] in this device's bar, or takes it out: a phone's drawer has
/// entries that are not in the bar.
ItemAction barPlaceAction(BuildContext context, WidgetRef ref, String key) {
  final l10n = context.localized;
  final kind = barKindOf(context);
  final inBar = ref.read(barArrangementProvider(kind)).shows(key);
  return ItemActionButton(
    icon: Icon(inBar ? IconsaxPlusLinear.minus_cirlce : IconsaxPlusLinear.menu_1),
    label: Text(switch ((kind == BarKind.phone, inBar)) {
      (true, true) => l10n.arrangeOutOfBar,
      (true, false) => l10n.arrangePutInBar,
      (false, true) => l10n.removeFromSideBar,
      (false, false) => l10n.addToSideBar,
    }),
    action: () => putInBar(context, key, !inBar),
  );
}

/// Where a label shows, to change from its own menu: a row on Home, a place
/// in the bar.
List<ItemAction> labelPlaceActions(BuildContext context, WidgetRef ref, String id) {
  final l10n = context.localized;
  final key = '${HomeRowKeys.label}$id';
  final onHome = ref.read(homeRowsProvider).shows(key);
  return [
    ItemActionButton(
      icon: Icon(onHome ? IconsaxPlusBold.home_1 : IconsaxPlusLinear.home_1),
      label: Text(onHome ? l10n.arrangeOffHome : l10n.arrangePutOnHome),
      action: () => putOnHome(context, key, !onHome),
    ),
    barPlaceAction(context, ref, key),
  ];
}

/// Which devices a row on Home counts for.
String homeRowReach(BuildContext context, WidgetRef ref) {
  final l10n = context.localized;
  if (!ref.watch(homeSettingsProvider.select((settings) => settings.televisionApart))) return l10n.arrangeOnAll;
  return ref.watch(televisionProvider) ? l10n.arrangeOnYourTelevision : l10n.arrangeOnYourOthers;
}

String barReach(BuildContext context) => switch (barKindOf(context)) {
  BarKind.phone => context.localized.arrangeOnlyPhones,
  BarKind.desktop => context.localized.arrangeOnlyDesktops,
  BarKind.television => context.localized.arrangeOnlyTelevisions,
};
