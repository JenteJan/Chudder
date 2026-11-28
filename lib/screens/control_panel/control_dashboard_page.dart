import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/control_panel/control_active_tasks_provider.dart';
import 'package:chudder/providers/control_panel/control_activity_provider.dart';
import 'package:chudder/providers/control_panel/control_dashboard_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/control_panel/widgets/control_panel_activity_card.dart';
import 'package:chudder/screens/control_panel/widgets/control_panel_card.dart';
import 'package:chudder/screens/control_panel/widgets/control_panel_info_item.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';

@RoutePage()
class ControlDashboardPage extends ConsumerStatefulWidget {
  const ControlDashboardPage({super.key});

  @override
  ConsumerState<ControlDashboardPage> createState() => _ControlDashboardPageState();
}

class _ControlDashboardPageState extends ConsumerState<ControlDashboardPage> {
  @override
  Widget build(BuildContext context) {
    final controlDashboard = ref.watch(controlDashboardProvider);
    final dashboardProvider = ref.read(controlDashboardProvider.notifier);
    final itemCounts = controlDashboard.itemCounts;

    final storagePaths = controlDashboard.storagePaths;

    final activity = ref.watch(controlActivityProvider);
    final activeTasks = ref.watch(controlActiveTasksProvider).where(
          (element) => element.state == TaskState.running,
        );
    return PullToRefresh(
      onRefresh: () => ref.read(controlDashboardProvider.notifier).refreshDashboard(),
      child: (context) => SettingsScaffold(
        label: context.localized.controlDashboard,
        itemSpacing: 12.0,
        items: [
          ControlPanelCard(
            title: context.localized.server,
            navigationChild: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                ControlPanelInfoItem(label: context.localized.serverName, info: controlDashboard.serverName ?? "--"),
                ControlPanelInfoItem(
                    label: context.localized.serverVersion, info: controlDashboard.serverVersion ?? "--"),
                ControlPanelInfoItem(label: context.localized.webVersion, info: controlDashboard.webVersion ?? "--"),
              ],
            ),
          ),
          _SystemButtons(dashboardProvider: dashboardProvider),
          if (itemCounts != null) ...[
            _ItemCount(itemCounts: itemCounts),
          ],
          if (activeTasks.isNotEmpty)
            ControlPanelCard(
              title: context.localized.activeTasks,
              navigationChild: true,
              onTapTitle: () => const ControlActiveTasksRoute().navigate(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: activeTasks
                    .map(
                      (e) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            e.name ?? "",
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Row(
                            spacing: 12,
                            children: [
                              Flexible(
                                child: _ProgressBar(
                                  value: (e.currentProgressPercentage != null)
                                      ? (e.currentProgressPercentage! / 100)
                                      : null,
                                ),
                              ),
                              Text("${e.currentProgressPercentage?.round() ?? 0}%"),
                            ],
                          ),
                        ],
                      ),
                    )
                    .toList(),
              ),
            ),
          if (activity.isNotEmpty)
            ControlPanelCard(
              title: context.localized.devices,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.start,
                    runAlignment: WrapAlignment.spaceBetween,
                    alignment: WrapAlignment.spaceBetween,
                    children: activity.map(
                      (activity) {
                        final fullWidth = constraints.maxWidth < 600;
                        return ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: fullWidth
                                ? constraints.maxWidth
                                : (constraints.maxWidth / 2).clamp(250, double.infinity) - 5,
                          ),
                          child: ControlPanelActivityCard(activity: activity),
                        );
                      },
                    ).toList(),
                  );
                },
              ),
            ),
          if (storagePaths != null && _StoragePaths.hasAny(storagePaths)) _StoragePaths(storage: storagePaths),
        ],
      ),
    );
  }
}

class _StoragePaths extends StatelessWidget {
  final SystemStorageDto storage;
  const _StoragePaths({
    required this.storage,
  });

  /// Only a card with something in it: the server can report no folders,
  /// and an empty card read as broken.
  static bool hasAny(SystemStorageDto storage) => [
        storage.programDataFolder,
        storage.webFolder,
        storage.cacheFolder,
        storage.logFolder,
        storage.transcodingTempFolder,
      ].any((folder) => folder != null);

  @override
  Widget build(BuildContext context) {
    Widget infoBuilder(String name, FolderStorageDto storage) {
      final freeSpace = (storage.freeSpace ?? 0) / (1024 * 1024 * 1024);
      final usedSpace = (storage.usedSpace ?? 0) / (1024 * 1024 * 1024);
      final totalSpace = freeSpace + usedSpace;
      return FocusButton(
        onTap: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad ? () {} : null,
        onFocusChanged: (value) {
          if (value) {
            context.ensureVisible();
          }
        },
        child: Row(
          spacing: 12,
          children: [
            const Icon(IconsaxPlusBold.box),
            Flexible(
              child: Column(
                spacing: 2,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  Text(storage.path ?? "--"),
                  _ProgressBar(value: totalSpace == 0 ? 0 : usedSpace / totalSpace),
                  Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                          "${context.localized.used}: ${usedSpace.toStringAsFixed(2)} GB / ${totalSpace.toStringAsFixed(2)} GB")),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return ControlPanelCard(
      title: context.localized.storagePaths,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          if (storage.programDataFolder != null)
            infoBuilder(
              context.localized.programData,
              storage.programDataFolder!,
            ),
          if (storage.webFolder != null)
            infoBuilder(
              context.localized.web,
              storage.webFolder!,
            ),
          if (storage.cacheFolder != null)
            infoBuilder(
              context.localized.cache,
              storage.cacheFolder!,
            ),
          if (storage.logFolder != null)
            infoBuilder(
              context.localized.logs,
              storage.logFolder!,
            ),
          if (storage.transcodingTempFolder != null)
            infoBuilder(
              context.localized.transcodingTemp,
              storage.transcodingTempFolder!,
            ),
        ],
      ),
    );
  }
}

class _ItemCount extends StatelessWidget {
  final ItemCounts itemCounts;
  const _ItemCount({
    required this.itemCounts,
  });

  @override
  Widget build(BuildContext context) {
    final localized = context.localized;
    // Every kind its own label and number, in one even grid: the series
    // count sat beside the episodes label and read as belonging to it.
    final entries = [
      (FladderItemType.movie, itemCounts.movieCount),
      (FladderItemType.series, itemCounts.seriesCount),
      (FladderItemType.episode, itemCounts.episodeCount),
      (FladderItemType.musicAlbum, itemCounts.albumCount),
      (FladderItemType.audio, itemCounts.songCount),
      (FladderItemType.book, itemCounts.bookCount),
      (FladderItemType.boxset, itemCounts.boxSetCount),
    ].where((entry) => (entry.$2 ?? 0) != 0);
    final cells = [
      for (final (type, count) in entries)
        ControlPanelInfoItem(
          icon: Icon(type.icon),
          label: type.label(localized, count: count ?? 1),
          info: count.toString(),
        ),
    ];
    return ControlPanelCard(
      title: localized.count,
      navigationChild: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 24.0;
          final columns = constraints.maxWidth >= 420 ? 2 : 1;
          final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: 8,
            children: [for (final cell in cells) SizedBox(width: width, child: cell)],
          );
        },
      ),
    );
  }
}

/// A task's or a disk's progress: the part done in the accent at full
/// strength on a faint track. It was drawn the other way round, the done
/// part dark and the rest bright, and read as nearly finished.
class _ProgressBar extends StatelessWidget {
  final double? value;
  const _ProgressBar({required this.value});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LinearProgressIndicator(
      value: value,
      minHeight: 6,
      borderRadius: BorderRadius.circular(16),
      backgroundColor: scheme.onSurface.withValues(alpha: 0.14),
      color: scheme.primary,
    );
  }
}

class _SystemButtons extends StatelessWidget {
  const _SystemButtons({
    required this.dashboardProvider,
  });

  final ControlDashboard dashboardProvider;

  @override
  Widget build(BuildContext context) {
    // Sized to their words on every width, side by side as far as they fit,
    // in line with the cards' left edge: full width on a phone, the two red
    // ones were the loudest things on the page and the easiest to hit by
    // mistake. Both still ask first, and the question's button is the solid
    // red one; here a restart is the quiet secondary button and shutting down
    // the same with red words - the danger said, not shouted.
    final error = Theme.of(context).colorScheme.error;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        LookButton(
          role: LookRole.primary,
          icon: const Icon(IconsaxPlusLinear.refresh),
          onTap: () {
            showDefaultAlertDialog(
              context,
              context.localized.scanAllLibraries,
              null,
              (context) {
                dashboardProvider.refreshLibrary();
                context.pop();
              },
              context.localized.accept,
              (context) => context.pop(),
              context.localized.cancel,
              danger: false,
            );
          },
          child: Text(context.localized.scanAllLibraries),
        ),
        LookButton(
          role: LookRole.secondary,
          icon: const Icon(IconsaxPlusLinear.refresh_2),
          onTap: () {
            showDefaultAlertDialog(
              context,
              context.localized.restartServer,
              null,
              (context) {
                dashboardProvider.restartServer();
                context.pop();
              },
              context.localized.accept,
              (context) => context.pop(),
              context.localized.cancel,
            );
          },
          child: Text(context.localized.restartServer),
        ),
        LookButton(
          role: LookRole.secondary,
          content: error,
          icon: const Icon(Icons.power_rounded),
          onTap: () {
            showDefaultAlertDialog(
              context,
              context.localized.shutDownServer,
              null,
              (context) {
                dashboardProvider.shutdownServer();
                context.pop();
              },
              context.localized.accept,
              (context) => context.pop(),
              context.localized.cancel,
            );
          },
          child: Text(context.localized.shutDownServer),
        ),
      ],
    );
  }
}
