import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/syncplay/syncplay_group_sheet.dart';

/// Opens the SyncPlay group sheet: the player's side panel from the player,
/// the app's bottom sheet anywhere else (see [showChromeSheet]).
void showSyncPlaySheet(BuildContext context) {
  showChromeSheet(
    context,
    name: syncPlaySheetName,
    header: (showClose) => SyncPlaySheetHeader(showClose: showClose),
    child: const SyncPlayGroupSheet(),
  );
}

/// The SyncPlay sheet's route name, so a second press does not open a copy.
const syncPlaySheetName = 'syncplay-sheet';

/// SyncPlay as an entry in an overflow menu: the player bars' ⋯ once the
/// button itself has folded away, the library's menu on a phone.
ItemActionButton syncPlayMenuAction(BuildContext context) => ItemActionButton(
  label: Text(context.localized.syncPlay),
  icon: const Icon(IconsaxPlusLinear.people),
  action: () => showSyncPlaySheet(context),
);
