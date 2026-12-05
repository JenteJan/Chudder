import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/button_look_picker.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/util/color_extensions.dart';
import 'package:chudder/util/custom_color_themes.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/theme_mode_extension.dart';
import 'package:chudder/widgets/shared/adaptive_color.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

List<Widget> buildClientSettingsTheme(BuildContext context, WidgetRef ref) {
  final clientSettings = ref.watch(clientSettingsProvider);
  return settingsListGroup(context, SettingsLabelDivider(label: context.localized.theme), [
    // Pure black only means something on a dark theme.
    SettingsWithDependents(
      show: clientSettings.themeMode != ThemeMode.light,
      parent: SettingsListTileEnum.choice(
        context,
        label: Text(context.localized.mode),
        value: clientSettings.themeMode,
        choices: ThemeMode.values,
        labelOf: (context, mode) => mode.label(context),
        onChanged: ref.read(clientSettingsProvider.notifier).setThemeMode,
      ),
      dependents: [
        SettingsListTile(
          label: Text(context.localized.amoledBlack),
          subLabel: Text(clientSettings.amoledBlack ? context.localized.enabled : context.localized.disabled),
          onTap: () => ref.read(clientSettingsProvider.notifier).setAmoledBlack(!clientSettings.amoledBlack),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.amoledBlack),
        ),
      ],
    ),
    // A colour of two can be worn as one; a single colour already is.
    SettingsWithDependents(
      show: clientSettings.themeColor?.isDual ?? false,
      parent: SettingsListTileEnum.choice(
        context,
        label: Text(context.localized.color),
        value: clientSettings.themeColor,
        choices: [null, ...ColorThemes.values],
        labelOf: (context, color) =>
            color?.name ??
            (AdaptiveColorState.systemColors.value ? context.localized.dynamicText : context.localized.defaultLabel),
        iconOf: (color) => _Swatch(color, singleColor: clientSettings.singleColorTheme),
        onChanged: ref.read(clientSettingsProvider.notifier).setThemeColor,
      ),
      dependents: [
        SettingsListTile(
          label: Text(context.localized.singleColorTheme),
          subLabel: Text(context.localized.singleColorThemeDesc),
          onTap: () => ref.read(clientSettingsProvider.notifier).setSingleColorTheme(!clientSettings.singleColorTheme),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.singleColorTheme),
        ),
      ],
    ),
    SettingsListTileEnum.choice(
      context,
      label: Text(context.localized.clientSettingsSchemeVariantTitle),
      value: clientSettings.schemeVariant,
      choices: DynamicSchemeVariant.values,
      labelOf: (context, variant) => variant.label(context),
      onChanged: ref.read(clientSettingsProvider.notifier).setSchemeVariant,
    ),
    const ButtonLookPicker(),
    SettingsListTile(
      label: Text(context.localized.itemColorsTitle),
      subLabel: Text(context.localized.itemColorsDesc),
      onTap: () =>
          ref.read(clientSettingsProvider.notifier).setDerivedColorsFromItem(!clientSettings.deriveColorsFromItem),
      trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.deriveColorsFromItem),
    ),
    SettingsListTile(
      label: Text(context.localized.posterColorsTitle),
      subLabel: Text(context.localized.posterColorsDesc),
      onTap: () =>
          ref.read(clientSettingsProvider.notifier).setDynamicPosterColors(!clientSettings.dynamicPosterColors),
      trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.dynamicPosterColors),
    ),
  ]);
}

/// A theme colour as a small square: split corner to corner for a colour of
/// two (unless worn as one), the four Google colours round for the dynamic one.
class _Swatch extends StatelessWidget {
  const _Swatch(this.color, {required this.singleColor});

  final ColorThemes? color;
  final bool singleColor;

  @override
  Widget build(BuildContext context) {
    final color = this.color;
    final accent = color?.accentFor(singleColor: singleColor);
    return Container(
      height: 24,
      width: 24,
      decoration: BoxDecoration(
        color: accent == null ? color?.color : null,
        gradient: color == null
            ? const SweepGradient(
                center: FractionalOffset.center,
                colors: <Color>[
                  Color(0xFF4285F4), // blue
                  Color(0xFF34A853), // green
                  Color(0xFFFBBC05), // yellow
                  Color(0xFFEA4335), // red
                  Color(0xFF4285F4), // blue again to seamlessly transition to the start
                ],
                stops: <double>[0.0, 0.25, 0.5, 0.75, 1.0],
              )
            : accent != null
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [color.color, color.color, accent, accent],
                    stops: const [0.0, 0.5, 0.5, 1.0],
                  )
                : null,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}
