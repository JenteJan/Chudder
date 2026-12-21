import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/keyboard_layout_style.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/settings/widgets/settings_message_box.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/on_screen_keyboard_policy.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

List<Widget> buildClientSettingsAdvanced(BuildContext context, WidgetRef ref) {
  final systemKeyboard = ref.watch(clientSettingsProvider.select((value) => value.useSystemIME));
  return settingsListGroup(
    context,
    SettingsLabelDivider(label: context.localized.advanced),
    [
      // The app's own keyboard, wherever a controller or a remote can steer
      // (OnScreenKeyboardPolicy) - with a mouse in hand too.
      if (OnScreenKeyboardPolicy.settingsApply(context)) ...[
        SettingsListTile(
          label: Text(context.localized.clientSettingsUseSystemIMETitle),
          subLabel: Text(context.localized.clientSettingsUseSystemIMEDesc),
          onTap: () => ref.read(clientSettingsProvider.notifier).useSystemIME(!systemKeyboard),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: systemKeyboard),
        ),
        if (!systemKeyboard) ...[
          if (OnScreenKeyboardPolicy.arrowKeysChoiceApplies(context))
            SettingsListTile(
              label: Text(context.localized.keyboardWithArrowKeysTitle),
              subLabel: Text(context.localized.keyboardWithArrowKeysDesc),
              onTap: () => ref
                  .read(clientSettingsProvider.notifier)
                  .update((current) => current.copyWith(keyboardWithArrowKeys: !current.keyboardWithArrowKeys)),
              trailing: LookStateMark(
                kind: LookMarkKind.toggle,
                value: ref.watch(clientSettingsProvider.select((value) => value.keyboardWithArrowKeys)),
              ),
            ),
          SettingsListTileEnum.choice(
            context,
            label: Text(context.localized.keyboardLayoutTitle),
            subLabel: Text(context.localized.keyboardLayoutDesc),
            value: ref.watch(clientSettingsProvider.select((value) => value.keyboardLayout)),
            choices: KeyboardLayoutStyle.values,
            labelOf: (context, style) => style.label(context),
            onChanged: (style) =>
                ref.read(clientSettingsProvider.notifier).update((current) => current.copyWith(keyboardLayout: style)),
          ),
        ],
      ],
      if (defaultTargetPlatform == TargetPlatform.android)
        Column(
          children: [
            SettingsListTileCheckbox(
              label: Text(context.localized.leanBackModeTitle),
              subLabel: Text(context.localized.leanBackModeDesc),
              value: ref.watch(clientSettingsProvider.select((value) => value.forceLeanBackMode)),
              onChanged: (value) => ref.read(clientSettingsProvider.notifier).setForceLeanBackMode(value ?? false),
            ),
            SettingsMessageBox(
              context.localized.leanBackModeInfo,
            ),
          ],
        ),
      // DLNA casts from every app but the web one, and the address is used
      // on each; a television is cast to, not from.
      if (SettingFields.castServerUrl.appliesHere)
        SettingsListTile(
          label: Text(context.localized.castServerUrlTitle),
          subLabel: Text(context.localized.castServerUrlDesc),
          trailing: SizedBox(
            width: 260,
            child: OutlinedTextField(
              controller: TextEditingController(
                  text: ref.watch(clientSettingsProvider.select((value) => value.castServerUrl)) ?? ''),
              placeHolder: 'http://192.168.0.50:8096',
              keyboardType: TextInputType.url,
              autocorrect: false,
              // Save on every change so the value persists even without an explicit submit.
              onChanged: (value) => ref.read(clientSettingsProvider.notifier).setCastServerUrl(value),
              onSubmitted: (value) => ref.read(clientSettingsProvider.notifier).setCastServerUrl(value),
            ),
          ),
        ),
      SettingsListTile(
        label: Text(context.localized.settingsOmdbApiKeyTitle),
        subLabel: Text(context.localized.settingsOmdbApiKeyDesc),
        trailing: SizedBox(
          width: 260,
          child: OutlinedTextField(
            controller: TextEditingController(
                text: ref.watch(clientSettingsProvider.select((value) => value.omdbApiKey)) ?? ''),
            placeHolder: 'omdbapi.com',
            keyboardType: TextInputType.text,
            autocorrect: false,
            onChanged: (value) => ref.read(clientSettingsProvider.notifier).setOmdbApiKey(value),
            onSubmitted: (value) => ref.read(clientSettingsProvider.notifier).setOmdbApiKey(value),
          ),
        ),
      ),
    ],
  );
}
