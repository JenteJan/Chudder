import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

List<Widget> buildClientSettingsDashboard(BuildContext context, WidgetRef ref) {
  final clientSettings = ref.watch(clientSettingsProvider);
  return settingsListGroup(
    context,
    SettingsLabelDivider(label: context.localized.navigationDashboard),
    [
      // What the banner shows only matters while there is one.
      SettingsWithDependents(
        show: ref.watch(homeSettingsProvider.select((value) => value.homeBanner)) != HomeBanner.hide,
        parent: SettingsListTileEnum.choice(
          context,
          label: Text(context.localized.settingsHomeBannerTitle),
          subLabel: Text(context.localized.settingsHomeBannerDescription),
          value: ref.watch(homeSettingsProvider.select((value) => value.homeBanner)),
          choices: HomeBanner.values,
          labelOf: (context, banner) => banner.label(context),
          onChanged: (banner) =>
              ref.read(homeSettingsProvider.notifier).update((current) => current.copyWith(homeBanner: banner)),
        ),
        dependents: [
          SettingsListTileEnum.choice(
            context,
            label: Text(context.localized.settingsHomeBannerInformationTitle),
            subLabel: Text(context.localized.settingsHomeBannerInformationDesc),
            value: ref.watch(homeSettingsProvider.select((value) => value.carouselSettings)),
            choices: HomeCarouselSettings.offered,
            labelOf: (context, shown) => shown.label(context),
            onChanged: (shown) =>
                ref.read(homeSettingsProvider.notifier).update((current) => current.copyWith(carouselSettings: shown)),
          ),
        ],
      ),
      SettingsListTile(
        label: Text(context.localized.clientSettingsShowAllCollectionsTitle),
        subLabel: Text(context.localized.clientSettingsShowAllCollectionsDesc),
        onTap: () => ref
            .read(clientSettingsProvider.notifier)
            .update((current) => current.copyWith(showAllCollectionTypes: !current.showAllCollectionTypes)),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.showAllCollectionTypes),
      ),
    ],
  );
}
