import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/input_fields.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

List<Widget> buildClientSettingsVisual(
  BuildContext context,
  WidgetRef ref,
  TextEditingController nextUpDaysEditor,
) {
  final clientSettings = ref.watch(clientSettingsProvider);
  Locale currentLocale = WidgetsBinding.instance.platformDispatcher.locale;
  final shownLocale = clientSettings.selectedLocale ?? currentLocale;
  // The supported language the app is shown in: the exact one, else the
  // first of its language (the system's "nl_BE" is shown as "nl").
  final shownSupported = AppLocalizations.supportedLocales.contains(shownLocale)
      ? shownLocale
      : AppLocalizations.supportedLocales
          .where((locale) => locale.languageCode == shownLocale.languageCode)
          .firstOrNull;
  return settingsListGroup(
    context,
    SettingsLabelDivider(label: context.localized.settingsVisual),
    [
      SettingsListTileEnum(
        label: Text(context.localized.displayLanguage),
        currentWidget: Localizations.override(
          context: context,
          locale: ref.watch(clientSettingsProvider.select((value) => (value.selectedLocale ?? currentLocale))),
          child: Builder(builder: (context) {
            String language = "English";
            try {
              language = context.localized.nativeName;
            } catch (_) {}
            return Text(language);
          }),
        ),
        itemBuilder: (context) {
          return [
            ...AppLocalizations.supportedLocales.map(
              (entry) => ItemActionButton(
                // The language shown now is marked, as every picker's choice is.
                selected: entry == shownSupported,
                label: Localizations.override(
                  context: context,
                  locale: entry,
                  child: Builder(builder: (context) {
                    return Text("${context.localized.nativeName} (${entry.toDisplayCode()})");
                  }),
                ),
                action: () =>
                    ref.read(clientSettingsProvider.notifier).update((state) => state.copyWith(selectedLocale: entry)),
              ),
            )
          ];
        },
      ),
      SettingsListTile(
        label: Text(context.localized.settingsBlurredPlaceholderTitle),
        subLabel: Text(context.localized.settingsBlurredPlaceholderDesc),
        onTap: () => ref.read(clientSettingsProvider.notifier).setBlurPlaceholders(!clientSettings.blurPlaceHolders),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.blurPlaceHolders),
      ),
      SettingsListTile(
        label: Text(context.localized.settingsBlurEffectsTitle),
        subLabel: Text(context.localized.settingsBlurEffectsDesc),
        onTap: () => ref.read(clientSettingsProvider.notifier).setBlurEffects(!clientSettings.enableBlurEffects),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.enableBlurEffects),
      ),
      SettingsListTile(
        label: Text(context.localized.settingsBlurEpisodesTitle),
        subLabel: Text(context.localized.settingsBlurEpisodesDesc),
        onTap: () => ref.read(clientSettingsProvider.notifier).setBlurEpisodes(!clientSettings.blurUpcomingEpisodes),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.blurUpcomingEpisodes),
      ),
      SettingsListTile(
        label: Text(context.localized.settingsShowMissingSpecialsTitle),
        subLabel: Text(context.localized.settingsShowMissingSpecialsDesc),
        onTap: () =>
            ref.read(clientSettingsProvider.notifier).setShowMissingSpecials(!clientSettings.showMissingSpecials),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.showMissingSpecials),
      ),
      SettingsListTile(
        label: Text(context.localized.settingsEnableOsMediaControls),
        subLabel: Text(context.localized.settingsEnableOsMediaControlsDesc),
        onTap: () => ref.read(clientSettingsProvider.notifier).setMediaKeys(!clientSettings.enableMediaKeys),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.enableMediaKeys),
      ),
      SettingsListTileEnum.choice(
        context,
        label: Text(context.localized.screensaver),
        subLabel: Text(context.localized.screensaverDesc),
        value: clientSettings.screensaver,
        choices: ScreensaverDelay.values,
        labelOf: (context, delay) => delay.label(context),
        onChanged: (delay) => ref.read(clientSettingsProvider.notifier).update((cb) => cb.copyWith(screensaver: delay)),
      ),
      SettingsListTileEnum.choice(
        context,
        label: Text(context.localized.screensaverStyle),
        subLabel: Text(context.localized.screensaverStyleDesc),
        value: clientSettings.screensaverStyle,
        choices: ScreensaverStyle.values,
        labelOf: (context, style) => style.label(context),
        onChanged: (style) =>
            ref.read(clientSettingsProvider.notifier).update((cb) => cb.copyWith(screensaverStyle: style)),
      ),
      SettingsListTileEnum.choice(
        context,
        label: Text(context.localized.enableBackgroundPostersTitle),
        subLabel: Text(context.localized.enableBackgroundPostersDesc),
        value: clientSettings.backgroundImage,
        choices: BackgroundType.values,
        labelOf: (context, type) => type.label(context),
        onChanged: (type) => ref.read(clientSettingsProvider.notifier).update((cb) => cb.copyWith(backgroundImage: type)),
      ),
      SettingsListTile(
        label: Text(context.localized.settingsNextUpCutoffDays),
        trailing: IntInputField(
          suffix: context.localized.days(clientSettings.nextUpDateCutoff?.inDays ?? 1),
          controller: nextUpDaysEditor,
          onSubmitted: (value) {
            if (value != null) {
              ref.read(clientSettingsProvider.notifier).update((current) => current.copyWith(
                    nextUpDateCutoff: Duration(days: value),
                  ));
            }
          },
        ),
      ),
      SettingsListTileEnum.choice(
        context,
        label: Text(context.localized.libraryPageSizeTitle),
        subLabel: Text(context.localized.libraryPageSizeDesc),
        value: clientSettings.libraryPageSize ?? 100,
        choices: _pageSizeChoices,
        labelOf: (context, size) => size <= 0 ? context.localized.libraryPageSizeAll : size.toString(),
        onChanged: (size) =>
            ref.read(clientSettingsProvider.notifier).update((current) => current.copyWith(libraryPageSize: size)),
      ),
      // Pinching or dragging a slider: a remote does neither.
      if (SettingFields.posterZoom.appliesHere)
        SettingsListTile(
          label: Text(AdaptiveLayout.of(context).isDesktop
              ? context.localized.settingsShowScaleSlider
              : context.localized.settingsPosterPinch),
          onTap: () => ref.read(clientSettingsProvider.notifier).update(
                (current) => current.copyWith(pinchPosterZoom: !current.pinchPosterZoom),
              ),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.pinchPosterZoom),
        ),
      _PosterSizeRow(
        label: context.localized.settingsPosterSize,
        value: clientSettings.posterSize,
        onChanged: (value) => ref.read(clientSettingsProvider.notifier).setPosterSize(value),
      ),
      // Grids at the poster size unless set apart: switched on, the grid's
      // own size starts where the posters are and gets its own slider.
      SettingsWithDependents(
        show: clientSettings.gridPosterSize != null,
        parent: SettingsListTile(
          label: Text(context.localized.settingsGridPosterSizeSeparate),
          subLabel: Text(context.localized.settingsGridPosterSizeDesc),
          onTap: () => ref
              .read(clientSettingsProvider.notifier)
              .setGridPosterSize(clientSettings.gridPosterSize == null ? clientSettings.posterSize : null),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.gridPosterSize != null),
        ),
        dependents: [
          _PosterSizeRow(
            label: context.localized.settingsGridPosterSize,
            value: clientSettings.gridPosterMultiplier,
            onChanged: (value) => ref.read(clientSettingsProvider.notifier).setGridPosterSize(value),
          ),
        ],
      ),
    ],
  );
}

/// Posters a library loads at a time; 0 is the whole library at once.
const _pageSizeChoices = [50, 100, 200, 500, 0];

/// A poster size: its name and value, and a slider under them.
class _PosterSizeRow extends StatelessWidget {
  const _PosterSizeRow({required this.label, required this.value, required this.onChanged});

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SettingsListTile(
          label: Text(label),
          trailing: Text(
            value.toStringAsFixed(2),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: FladderSlider(
            min: 0.5,
            max: 1.5,
            value: value,
            divisions: 20,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
