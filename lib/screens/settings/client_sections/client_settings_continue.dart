import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

/// How Continue watching and Next up are shown, wherever they are: the home
/// page, its banner and every library - and whether wide cards play.
List<Widget> buildClientSettingsContinue(BuildContext context, WidgetRef ref) {
  final combined = ref.watch(homeSettingsProvider.select((value) => value.nextUp == HomeNextUp.combined));
  final wide = ref.watch(homeSettingsProvider.select((value) => value.continueArt == HomeContinueArt.screenshots));
  final previews = ref.watch(homeSettingsProvider.select((value) => value.cardPreviews));
  final episodes = ref.watch(homeSettingsProvider.select((value) => value.continueEpisodes));
  final notifier = ref.read(homeSettingsProvider.notifier);

  void setCombined(bool value) =>
      notifier.update((current) => current.copyWith(nextUp: value ? HomeNextUp.combined : HomeNextUp.separate));
  void setWide(bool value) => notifier.update(
      (current) => current.copyWith(continueArt: value ? HomeContinueArt.screenshots : HomeContinueArt.posters));

  return settingsListGroup(
    context,
    SettingsLabelDivider(label: context.localized.dashboardContinueWatching),
    [
      SettingsListTile(
        label: Text(context.localized.settingsCombineContinueTitle),
        subLabel: Text(context.localized.settingsCombineContinueDesc),
        onTap: () => setCombined(!combined),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: combined),
      ),
      if (combined)
        SettingsListTileEnum(
          label: Text(context.localized.settingsContinueEpisodesTitle),
          subLabel: Text(context.localized.settingsContinueEpisodesDesc),
          current: episodes.label(context),
          itemBuilder: (context) => ContinueEpisodes.values
              .map(
                (entry) => ItemActionButton(
                  label: Text(entry.label(context)),
                  selected: entry == episodes,
                  action: () => notifier.update((current) => current.copyWith(continueEpisodes: entry)),
                ),
              )
              .toList(),
        ),
      SettingsListTile(
        label: Text(context.localized.settingsWideContinueTitle),
        subLabel: Text(context.localized.settingsWideContinueDesc),
        onTap: () => setWide(!wide),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: wide),
      ),
      // A preview starts on a hover or a remote's focus: never by finger.
      if (SettingFields.cardPreviews.appliesHere)
        SettingsListTile(
          label: Text(context.localized.settingsCardPreviewsTitle),
          subLabel: Text(context.localized.settingsCardPreviewsDesc),
          onTap: () => notifier.update((current) => current.copyWith(cardPreviews: !previews)),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: previews),
        ),
    ],
  );
}
