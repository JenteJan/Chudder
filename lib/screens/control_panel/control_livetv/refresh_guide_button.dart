import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/control_panel/control_active_tasks_provider.dart';
import 'package:chudder/providers/control_panel/control_livetv_provider.dart';
import 'package:chudder/screens/control_panel/control_livetv/listing_provider_edit_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

class RefreshGuideButton extends ConsumerWidget {
  static const String refreshGuideTaskId = 'bea9b218c97bbf98c5dc1303bdb9a0ca';

  const RefreshGuideButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeTasks = ref.watch(controlActiveTasksProvider);
    final refreshTask = activeTasks.firstWhere(
      (task) => task.id == refreshGuideTaskId,
      orElse: () => const TaskInfo(),
    );
    final isRunning = refreshTask.state == TaskState.running;
    final progress = refreshTask.currentProgressPercentage;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Row(
          children: [
            LookButton(
              role: LookRole.secondary,
              onTap: () async {
                final liveTvState = ref.watch(controlLiveTvProvider);
                final tunerHosts = liveTvState.liveTvOptions?.tunerHosts ?? [];

                final result = await showTvDialog<ListingsProviderInfo>(
                  context: context,
                  builder: (context) => ListingProviderEditDialog(availableTuners: tunerHosts),
                );
                if (result != null && context.mounted) {
                  final response = await FladderSnack.showResponse<ListingsProviderInfo>(
                    ref.read(controlLiveTvProvider.notifier).addListingProvider(result),
                    successTitle: context.localized.epgProviderAddedSuccessfully,
                    errorTitle: (err) => context.localized.failedToAddEpgProvider(err),
                  );
                  if (response.isSuccess && context.mounted) {
                    await context.refreshData();
                  }
                }
              },
              icon: const Icon(IconsaxPlusLinear.add),
              child: Text(context.localized.addProvider),
            ),
            const SizedBox(width: 8),
            LookButton(
              role: LookRole.primary,
              onTap: isRunning
                  ? null
                  : () {
                      ref.read(controlActiveTasksProvider.notifier).startTask(taskId: refreshGuideTaskId);
                    },
              icon: Icon(isRunning ? Icons.refresh_rounded : IconsaxPlusLinear.refresh),
              child: Text(context.localized.refresh),
            ),
          ],
        ),
        if (isRunning)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Row(
                children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: progress != null ? (progress / 100) : null,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(16),
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      color: Theme.of(context).colorScheme.primaryContainer,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    "${progress?.toStringAsFixed(1) ?? '0'}%",
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              Text(
                refreshTask.name ?? context.localized.refresh,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
                    ),
              ),
            ],
          ),
      ],
    );
  }
}
