import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/util/localization_helper.dart';

/// The way to where Home and the bar are arranged, and to the labels: here
/// for whoever looks for them in the settings, or searches those.
List<Widget> buildClientSettingsArrange(BuildContext context) {
  final l10n = context.localized;
  return settingsListGroup(context, SettingsLabelDivider(label: l10n.arrangeSettingsTitle), [
    SettingsListTile(
      label: Text(l10n.arrangeHome),
      icon: IconsaxPlusLinear.row_vertical,
      onTap: () => context.router.push(ArrangeRoute()),
    ),
    SettingsListTile(
      label: Text(barKindOf(context) == BarKind.phone ? l10n.arrangeBar : l10n.arrangeSideBar),
      icon: IconsaxPlusLinear.menu_1,
      onTap: () => context.router.push(ArrangeRoute(bar: true)),
    ),
    SettingsListTile(
      label: Text(l10n.labelsMine),
      icon: IconsaxPlusLinear.tag,
      onTap: () => context.router.push(const LabelsRoute()),
    ),
  ]);
}
