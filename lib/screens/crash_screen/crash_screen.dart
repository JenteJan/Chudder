import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:share_plus/share_plus.dart';

import 'package:chudder/models/error_log_model.dart';
import 'package:chudder/providers/crash_log_provider.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/application_info.dart';
import 'package:chudder/util/clipboard_helper.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

final _selectedWarningProvider = StateProvider<ErrorType?>((ref) => null);

class CrashScreen extends ConsumerWidget {
  const CrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = ref.read(crashLogProvider.notifier);
    final selectedType = ref.watch(_selectedWarningProvider);
    final crashLogs =
        ref.watch(crashLogProvider).where((value) => selectedType == null ? true : value.type == selectedType);
    return Dialog.fullscreen(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            Row(
              spacing: 8,
              children: [
                Text(
                  context.localized.errorLogs,
                  style: LookPanel.titleStyle(context),
                ),
                const Spacer(),
                LookIconButton(
                  tooltip: context.localized.crashShareCastLog,
                  onTap: () async {
                    final file = await provider.castLogFile();
                    if (!context.mounted) return;
                    if (file == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(context.localized.crashNoCastLog)),
                      );
                      return;
                    }
                    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
                  },
                  icon: const Icon(Icons.cast_rounded),
                ),
                LookIconButton(
                  tooltip: context.localized.crashExportDiagnostics,
                  onTap: () => _exportDiagnostics(context, ref),
                  icon: const Icon(Icons.monitor_heart_outlined),
                ),
                LookButton(
                  role: LookRole.secondary,
                  onTap: provider.clearLogs,
                  child: Text(context.localized.clear),
                ),
                EnumBox(
                  current: selectedType == null ? context.localized.all : selectedType.name.capitalize(),
                  itemBuilder: (context) => [
                    ItemActionButton(
                      label: Text(context.localized.all),
                      action: () => ref.read(_selectedWarningProvider.notifier).update((state) => null),
                    ),
                    ...ErrorType.values.map(
                      (entry) => ItemActionButton(
                        label: Text(entry.name.capitalize()),
                        action: () => ref.read(_selectedWarningProvider.notifier).update((state) => entry),
                      ),
                    )
                  ],
                ),
                const CloseButton(),
              ],
            ),
            const Divider(),
            if (crashLogs.isNotEmpty)
              Flexible(
                child: Card(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    shrinkWrap: true,
                    children: crashLogs
                        .map(
                          (e) => Column(
                            mainAxisSize: MainAxisSize.max,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Card(
                                color: e.color.withValues(alpha: 0.1),
                                margin: const EdgeInsets.symmetric(vertical: 12),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.max,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Card(
                                              color: e.color.withValues(alpha: 0.2),
                                              child: Padding(
                                                padding: const EdgeInsets.all(4.0),
                                                child: Text(
                                                  e.label,
                                                  style:
                                                      Theme.of(context).textTheme.titleLarge?.copyWith(color: e.color),
                                                ),
                                              ),
                                            ),
                                          ),
                                          LookIconButton(
                                            tooltip: MaterialLocalizations.of(context).copyButtonLabel,
                                            onTap: () => context.copyToClipboard(e.clipBoard),
                                            icon: const Icon(Icons.copy_all_rounded),
                                          ),
                                        ],
                                      ),
                                      Text(e.content),
                                    ].addInBetween(const SizedBox(height: 16)),
                                  ),
                                ),
                              ),
                              const Divider(),
                            ],
                          ),
                        )
                        .toList(),
                  ),
                ),
              )
            else
              Text(context.localized.crashNoLogs)
          ].addInBetween(const SizedBox(height: 12)),
        ),
      ),
    );
  }

  /// The diagnostic log in one file, offered to the share sheet; where it
  /// was saved is shown too, since a television may have nothing to share
  /// to (on Android the folder is readable over adb without root).
  Future<void> _exportDiagnostics(BuildContext context, WidgetRef ref) async {
    final info = ref.read(applicationInfoProvider);
    final file = await ref
        .read(crashLogProvider.notifier)
        .exportDiagnostics(header: '${info.name} ${info.versionAndPlatform} #${info.buildNumber}');
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (file == null) {
      messenger.showSnackBar(SnackBar(content: Text(context.localized.crashNoDiagnostics)));
      return;
    }
    messenger.showSnackBar(SnackBar(content: Text(context.localized.crashDiagnosticsSaved(file.path))));
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
    } catch (_) {
      // Nothing to share to; the snack bar says where the file is.
    }
  }
}
