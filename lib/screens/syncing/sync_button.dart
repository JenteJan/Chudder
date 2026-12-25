import 'package:flutter/material.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/sync/download_badge_provider.dart';

/// How far the download of [item] is, in the [frame] of the card it is on.
/// Nothing at all for an item that is not under Downloads.
class SyncButton extends ConsumerWidget {
  final ItemBaseModel item;
  final Widget Function(Widget badge)? frame;
  const SyncButton({required this.item, this.frame, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(downloadRowsProvider.select((rows) => rows.value?.contains(item.id) ?? false))) {
      return const SizedBox.shrink();
    }
    final badge = Consumer(
      builder: (context, ref, _) {
        final download = ref.watch(downloadBadgeProvider((id: item.id, type: item.type)));
        final status = download?.status ?? TaskStatus.notFound;
        final progress = download?.progress ?? 0.0;

        return Stack(
          alignment: Alignment.center,
          children: [
            Icon(
              status == TaskStatus.notFound ? IconsaxPlusLinear.import : status.icon,
              color: status.color(context),
              size: status == TaskStatus.running && progress > 0 ? 16 : null,
            ),
            SizedBox.fromSize(
              size: const Size.fromRadius(10),
              child: TweenAnimationBuilder(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
                tween: Tween<double>(begin: 0, end: progress),
                builder: (context, value, child) => CircularProgressIndicator(
                  strokeCap: StrokeCap.round,
                  strokeWidth: 2,
                  color: status.color(context),
                  value: status == TaskStatus.running ? value.clamp(0.0, 1.0) : 0,
                ),
              ),
            ),
          ],
        );
      },
    );
    return frame?.call(badge) ?? badge;
  }
}
