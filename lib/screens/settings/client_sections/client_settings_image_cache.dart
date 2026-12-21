import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/library_snapshot_provider.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/custom_cache_manager.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';

/// What the artwork caches occupy on disk right now.
final imageCacheUsageProvider = FutureProvider.autoDispose<int>((ref) => CustomCacheManager.diskUsage());

List<Widget> buildClientSettingsImageCache(BuildContext context, WidgetRef ref) {
  final settings = ref.watch(clientSettingsProvider);
  final notifier = ref.read(clientSettingsProvider.notifier);
  final usage = kIsWeb ? null : ref.watch(imageCacheUsageProvider).value;
  final savingMemory = ref.watch(lowMemoryProvider.select((value) => value.active));

  return settingsListGroup(context, SettingsLabelDivider(label: context.localized.imageCacheSize), [
    SettingsListTileEnum.choice(
      context,
      label: Text(context.localized.imageCacheSize),
      subLabel: Text(settings.imageCacheSize.description(context)),
      value: settings.imageCacheSize,
      choices: ImageCacheSize.values,
      labelOf: (context, size) => size.label(context),
      onChanged: notifier.setImageCacheSize,
    ),
    SettingsListTileEnum.choice(
      context,
      label: Text(context.localized.imageKeepTime),
      subLabel: Text(context.localized.imageKeepTimeDesc),
      value: settings.imageKeepTime,
      choices: ImageKeepTime.values,
      labelOf: (context, time) => time.label(context),
      onChanged: notifier.setImageKeepTime,
    ),
    SettingsListTileEnum.choice(
      context,
      label: Text(context.localized.lowMemoryMode),
      subLabel: Text([
        if (savingMemory) context.localized.lowMemoryModeActive,
        context.localized.lowMemoryModeDesc,
        if (settings.lowMemoryMode == LowMemoryMode.auto) context.localized.lowMemoryModeAutoDesc,
      ].join(' · ')),
      value: settings.lowMemoryMode,
      choices: LowMemoryMode.values,
      labelOf: (context, mode) => mode.label(context),
      onChanged: notifier.setLowMemoryMode,
    ),
    for (final (kind, label) in [
      (ImageKind.discover, context.localized.imageCacheDiscover),
      (ImageKind.photos, context.localized.imageCachePhotos),
      (ImageKind.chapters, context.localized.imageCacheChapters),
    ])
      SettingsListTileEnum.choice(
        context,
        label: Text(label),
        value: settings.imageCachePolicies[kind] ?? ImageCachePolicy.keep,
        choices: ImageCachePolicy.values,
        labelOf: (context, policy) => policy.label(context),
        onChanged: (policy) => notifier.setImageCachePolicy(kind, policy),
      ),
    if (!kIsWeb)
      SettingsListTile(
        label: Text(context.localized.imageCacheClear),
        subLabel: Text([
          if (usage != null) context.localized.imageCacheInUse(formatBytes(usage)),
          // Where nothing is downloaded (a television) there is no artwork of
          // downloads to reassure about.
          DeviceCan.download ? context.localized.imageCacheClearDesc : context.localized.imageCacheClearDescNoDownloads,
        ].join(' · ')),
        onTap: () async {
          await CustomCacheManager.clear();
          // And the libraries kept to show at once: they come again with the
          // server's next answer.
          await ref.read(librarySnapshotProvider).clearAll();
          ref.invalidate(imageCacheUsageProvider);
          if (context.mounted) FladderSnack.show(context.localized.imageCacheCleared, context: context);
        },
      ),
  ]);
}
