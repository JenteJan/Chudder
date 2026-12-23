import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// How Continue watching and Next up are shown, wherever they are: the home
/// page, its banner and every library - and whether wide cards play.
List<Widget> buildClientSettingsContinue(BuildContext context, WidgetRef ref) {
  final combined = ref.watch(homeSettingsProvider.select((value) => value.nextUp == HomeNextUp.combined));
  final wide = ref.watch(homeSettingsProvider.select((value) => value.continueArt == HomeContinueArt.screenshots));
  final previews = ref.watch(homeSettingsProvider.select((value) => value.cardPreviews));
  final episodes = ref.watch(homeSettingsProvider.select((value) => value.continueEpisodes));
  final nextUpWindow = ref.watch(clientSettingsProvider.select((value) => value.nextUpWindow));
  final hiddenCount = ref.watch(hiddenSeriesListProvider.select((list) => list.length));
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
      SettingsListTileEnum.choice(
        context,
        label: Text(context.localized.settingsContinueEpisodesTitle),
        subLabel: Text(switch (episodes) {
          ContinueEpisodes.last => context.localized.settingsContinueEpisodesLastDesc,
          ContinueEpisodes.first => context.localized.settingsContinueEpisodesFirstDesc,
          ContinueEpisodes.all => context.localized.settingsContinueEpisodesAllDesc,
        }),
        value: episodes,
        choices: ContinueEpisodes.offered,
        labelOf: (context, entry) => entry.label(context),
        onChanged: (entry) => notifier.update((current) => current.copyWith(continueEpisodes: entry)),
      ),
      SettingsListTileEnum.choice(
        context,
        label: Text(context.localized.settingsNextUpWindowTitle),
        subLabel: Text(context.localized.settingsNextUpWindowDesc),
        value: nextUpWindow,
        choices: ClientSettingsModel.nextUpWindows,
        labelOf: _windowLabel,
        onChanged: (window) =>
            ref.read(clientSettingsProvider.notifier).update((current) => current.copyWith(nextUpDateCutoff: window)),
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
      // The shows taken out of Next up from an item's menu, to put back.
      SettingsListTile(
        label: Text(context.localized.hiddenFromNextUpTitle),
        subLabel: Text(hiddenCount == 0
            ? context.localized.hiddenFromNextUpNone
            : context.localized.hiddenFromNextUpCount(hiddenCount)),
        onTap: hiddenCount == 0 ? null : () => showHiddenSeriesDialog(context),
      ),
    ],
  );
}

/// A length of time from [ClientSettingsModel.nextUpWindows], or the number of
/// days someone typed when this was still a field.
String _windowLabel(BuildContext context, Duration window) => switch (window.inDays) {
      30 => context.localized.imageKeepTimeMonth,
      90 => context.localized.imageKeepTimeThreeMonths,
      365 => context.localized.imageKeepTimeYear,
      >= 36500 => context.localized.settingsNextUpWindowAlways,
      final days => '$days ${context.localized.days(days).toLowerCase()}',
    };

/// The shows hidden from Next up and Continue watching, each put back with a
/// press. They come back by themselves with a new episode too.
Future<void> showHiddenSeriesDialog(BuildContext context) => showTvDialog<void>(
      context: context,
      builder: (context) => const HiddenSeriesDialog(),
    );

class HiddenSeriesDialog extends ConsumerWidget {
  const HiddenSeriesDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hiddenSeriesListProvider);
    final theme = Theme.of(context);
    return LookAlertDialog(
      icon: const Icon(IconsaxPlusLinear.eye_slash),
      title: Text(context.localized.hiddenFromNextUpTitle),
      content: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 440, maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.localized.hiddenFromNextUpDesc,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              if (hidden.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(context.localized.hiddenFromNextUpNone),
                ),
              for (final (index, series) in hidden.indexed)
                LookActionRow(
                  key: ValueKey(series.id),
                  autofocus: index == 0,
                  leading: const Icon(IconsaxPlusLinear.eye_slash, size: 20),
                  title: series.name.isEmpty ? series.id : series.name,
                  value: context.localized.showAgain,
                  onTap: () => ref.read(hiddenSeriesProvider.notifier).unhide(series.id),
                ),
            ],
          ),
        ),
      ),
      actions: [
        LookDialogAction.cancel(
          label: context.localized.close,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
