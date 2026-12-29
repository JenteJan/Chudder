import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_arrange.dart';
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
import 'package:chudder/screens/settings/settings_category.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

@RoutePage()
class ClientSettingsPage extends ConsumerStatefulWidget {
  const ClientSettingsPage({@QueryParam('category') this.category, super.key});

  /// The [SettingsCategory.id] of the subject open; the list of them without.
  final String? category;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ClientSettingsPageState();
}

class _ClientSettingsPageState extends ConsumerState<ClientSettingsPage> {
  @override
  Widget build(BuildContext context) {
    return SettingsCategoriesPage(
      label: context.localized.settingsClientTitle,
      categories: buildClientSettingsCategories(context, ref, setState: setState),
      openId: widget.category,
      routeOf: (id) => ClientSettingsRoute(category: id),
    );
  }
}

/// The Chudder page's subjects with their rows, split out so the settings
/// search can build and match them without the page being open.
List<SettingsCategory> buildClientSettingsCategories(
  BuildContext context,
  WidgetRef ref, {
  required Function setState,
}) {
  final l10n = context.localized;
  return SettingsCategory.offered([
    SettingsCategory(
      id: 'home',
      icon: IconsaxPlusLinear.home,
      title: l10n.arrangeSettingsTitle,
      items: [
        ...buildClientSettingsArrange(context),
        const SizedBox(height: 12),
        ...buildClientSettingsDashboard(context, ref),
      ],
    ),
    SettingsCategory.elsewhere(
      id: 'labels',
      icon: IconsaxPlusLinear.tag,
      title: l10n.labelsMine,
      onOpen: () => context.router.push(const LabelsRoute()),
    ),
    SettingsCategory(
      id: 'continue-watching',
      icon: IconsaxPlusLinear.play_circle,
      title: l10n.dashboardContinueWatching,
      items: buildClientSettingsContinue(context, ref),
    ),
    SettingsCategory(
      id: 'theme',
      icon: IconsaxPlusLinear.brush_2,
      title: l10n.theme,
      items: buildClientSettingsTheme(context, ref),
    ),
    SettingsCategory(
      id: 'visual',
      icon: IconsaxPlusLinear.eye,
      title: l10n.settingsVisual,
      items: buildClientSettingsVisual(context, ref),
    ),
    SettingsCategory(
      id: 'downloads',
      icon: IconsaxPlusLinear.arrow_down_2,
      title: l10n.downloadsTitle,
      items: buildClientSettingsDownload(context, ref, setState),
    ),
    SettingsCategory(
      id: 'image-cache',
      icon: IconsaxPlusLinear.gallery,
      title: l10n.imageCacheSize,
      items: buildClientSettingsImageCache(context, ref),
    ),
    SettingsCategory(
      id: 'controls',
      icon: IconsaxPlusLinear.keyboard,
      title: l10n.controls,
      items: [
        ...buildClientSettingsControls(context, ref),
        // Keys to press: not on a touch screen, and not on a television's remote.
        if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.touch && SettingFields.appShortcuts.appliesHere)
          ...buildClientSettingsShortCuts(context, ref),
      ],
    ),
    SettingsCategory(
      id: 'sync',
      icon: IconsaxPlusLinear.refresh_circle,
      title: l10n.settingsProfileSync,
      items: buildClientSettingsSync(context, ref),
    ),
    SettingsCategory(
      id: 'advanced',
      icon: IconsaxPlusLinear.setting_4,
      title: l10n.advanced,
      items: [...buildClientSettingsAdvanced(context, ref), ..._debugRows(context, ref)],
    ),
  ]);
}

List<Widget> _debugRows(BuildContext context, WidgetRef ref) => [
  if (kDebugMode) ...[
    const SizedBox(height: 64),
    SettingsListTile(
      label: const Text("Clear cache"),
      contentColor: Theme.of(context).colorScheme.error,
      onTap: () {
        PaintingBinding.instance.imageCache.clear();
      },
    ),
    SettingsListTile(
      label: Text(context.localized.clearAllSettings),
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

/// Dragging the page with a mouse: with a mouse in hand on a computer or in
/// a browser, with the gap under it that the group after it expects.
List<Widget> buildClientSettingsControls(BuildContext context, WidgetRef ref) {
  if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.pointer || !SettingFields.mouseDrag.appliesHere) {
    return const [];
  }
  final mouseDrag = ref.watch(clientSettingsProvider.select((value) => value.mouseDragSupport));
  return [
    ...settingsListGroup(context, SettingsLabelDivider(label: context.localized.controls), [
      SettingsListTile(
        label: Text(context.localized.mouseDragSupport),
        subLabel: Text(mouseDrag ? context.localized.enabled : context.localized.disabled),
        onTap: () => ref
            .read(clientSettingsProvider.notifier)
            .update((current) => current.copyWith(mouseDragSupport: !current.mouseDragSupport)),
        trailing: LookStateMark(kind: LookMarkKind.toggle, value: mouseDrag),
      ),
    ]),
    const SizedBox(height: 12),
  ];
}
