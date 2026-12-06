import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_option_labels.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';

/// The stream's quality: Auto, the file as it is, or a cap on the bitrate.
/// [anchorKey] is the button it came from, for the menu above it on a desk.
Future<void> openQualityOptions(BuildContext context, {GlobalKey? anchorKey}) {
  final options = ProviderScope.containerOf(context, listen: false).read(playBackModel)?.bitRateOptions;
  final current = options?.enabledFirst.keys.firstOrNull;
  return showPlayerChoice(
    context,
    title: context.localized.qualityOptionsTitle,
    subtitle: current == null ? null : qualityLabel(context, current),
    anchorKey: anchorKey,
    builder: (context) => const _QualityOptions(),
  );
}

class _QualityOptions extends ConsumerWidget {
  const _QualityOptions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playbackModel = ref.watch(playBackModel);
    final qualityOptions = playbackModel?.bitRateOptions;
    final picker = ModalRoute.of(context);

    return ListView(
      // Every row built, not only those in sight: the chosen one is where
      // a remote's selection starts, however far down the list it is.
      scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        ...?qualityOptions?.entries.map(
          (entry) => LookChoiceRow(
            title: qualityLabel(context, entry.key),
            selected: entry.value,
            onTap: () async {
              final newModel = await playbackModel?.setQualityOption(
                qualityOptions.map((key, value) => MapEntry(key, key == entry.key)),
              );
              ref.read(playBackModel.notifier).update((state) => newModel);
              if (newModel != null) {
                final player = ref.read(videoPlayerProvider);
                if (player.isCasting) {
                  // The receiver negotiates its own stream; hand it the new
                  // bitrate cap instead of rebuilding a local stream.
                  await player.applyCastQuality(newModel);
                } else {
                  await ref.read(playbackModelHelper).shouldReload(newModel);
                }
              }
              // The await above (esp. a cast reload) can outlast the picker;
              // close only the picker, and only if it is still there.
              if (picker != null && picker.isActive) {
                if (picker.isCurrent) {
                  picker.navigator?.pop();
                } else {
                  picker.navigator?.removeRoute(picker);
                }
              }
            },
          ),
        ),
      ],
    );
  }
}
