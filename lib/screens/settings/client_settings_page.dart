import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_advanced.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_sync.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_continue.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_dashboard.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_download.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_shortcuts.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_image_cache.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_theme.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_visual.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/simple_duration_picker.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

@RoutePage()
class ClientSettingsPage extends ConsumerStatefulWidget {
  const ClientSettingsPage({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ClientSettingsPageState();
}

class _ClientSettingsPageState extends ConsumerState<ClientSettingsPage> {
  late final nextUpDaysEditor = TextEditingController(
      text: ref.read(clientSettingsProvider.select((value) => value.nextUpDateCutoff?.inDays ?? 14)).toString());

  late final libraryPageSizeController = TextEditingController(
      text: ref.read(clientSettingsProvider.select((value) => value.libraryPageSize))?.toString() ?? "");

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      label: "Chudder",
      items: buildClientSettingsItems(
        context,
        ref,
        setState: setState,
        nextUpDaysEditor: nextUpDaysEditor,
        libraryPageSizeController: libraryPageSizeController,
      ),
    );
  }
}

/// The Chudder settings rows, split out so the settings search can build and
/// match them without the page being open.
List<Widget> buildClientSettingsItems(
  BuildContext context,
  WidgetRef ref, {
  required Function setState,
  required TextEditingController nextUpDaysEditor,
  required TextEditingController libraryPageSizeController,
}) {
  final clientSettings = ref.watch(clientSettingsProvider);
  return [
    ...buildClientSettingsDownload(context, ref, setState),
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.lockscreen),
      [
        SettingsListTile(
          label: Text(context.localized.timeOut),
          subLabel: Text(timePickerString(context, clientSettings.timeOut)),
          onTap: () async {
            final timePicker = await showSimpleDurationPicker(
              context: context,
              initialValue: clientSettings.timeOut ?? const Duration(),
            );

            if (timePicker == null) return;

            ref.read(clientSettingsProvider.notifier).setTimeOut(timePicker != Duration.zero
                ? Duration(minutes: timePicker.inMinutes, seconds: timePicker.inSeconds % 60)
                : null);
          },
        ),
      ],
    ),
    if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.touch) ...[
      const SizedBox(height: 12),
      ...buildClientSettingsShortCuts(context, ref),
    ],
    const SizedBox(height: 12),
    ...buildClientSettingsDashboard(context, ref),
    const SizedBox(height: 12),
    ...buildClientSettingsContinue(context, ref),
    const SizedBox(height: 12),
    ...buildClientSettingsVisual(context, ref, nextUpDaysEditor, libraryPageSizeController),
    const SizedBox(height: 12),
    ...buildClientSettingsTheme(context, ref),
    const SizedBox(height: 12),
    ...buildClientSettingsImageCache(context, ref),
    const SizedBox(height: 12),
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer) ...[
      ...settingsListGroup(context, SettingsLabelDivider(label: context.localized.controls), [
        SettingsListTile(
          label: Text(context.localized.mouseDragSupport),
          subLabel: Text(clientSettings.mouseDragSupport ? context.localized.enabled : context.localized.disabled),
          onTap: () => ref
              .read(clientSettingsProvider.notifier)
              .update((current) => current.copyWith(mouseDragSupport: !clientSettings.mouseDragSupport)),
          trailing: LookStateMark(kind: LookMarkKind.toggle, value: clientSettings.mouseDragSupport),
        ),
      ]),
      const SizedBox(height: 12),
    ],
    ...buildClientSettingsSync(context, ref),
    const SizedBox(height: 12),
    ...buildClientSettingsAdvanced(context, ref),
    if (kDebugMode) ...[
      const SizedBox(height: 64),
      SettingsListTile(
        label: const Text(
          "Clear cache",
        ),
        contentColor: Theme.of(context).colorScheme.error,
        onTap: () {
          PaintingBinding.instance.imageCache.clear();
        },
      ),
      SettingsListTile(
        label: Text(
          context.localized.clearAllSettings,
        ),
        contentColor: Theme.of(context).colorScheme.error,
        onTap: () {
          showLookConfirm(
            context,
            danger: true,
            title: context.localized.clearAllSettingsQuestion,
            message: context.localized.unableToReverseAction,
            confirmLabel: context.localized.clear,
            onConfirm: (dialogContext) async {
              await ref.read(sharedPreferencesProvider).clear();
              if (context.mounted) context.router.push(LoginRoute());
            },
          );
        },
      ),
    ],
  ];
}
