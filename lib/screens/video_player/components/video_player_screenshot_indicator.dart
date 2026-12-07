import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_notice_pill.dart';
import 'package:chudder/util/input_handler.dart';
import 'package:chudder/util/localization_helper.dart';

class VideoPlayerScreenshotIndicator extends ConsumerStatefulWidget {
  const VideoPlayerScreenshotIndicator({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => VideoPlayerScreenshotIndicatorState();
}

class VideoPlayerScreenshotIndicatorState extends ConsumerState<VideoPlayerScreenshotIndicator> {
  RestartableTimer? timer;

  bool visible = false;
  bool screenshotTaken = false;
  bool isCleanScreenshot = false;

  void onTimerEnd() {
    setState(() {
      visible = false;
    });

    timer?.cancel();
    timer = null;
  }

  void onTakeScreenshot(bool cleanScreenshot) async {
    bool result;

    if (cleanScreenshot) {
      final playbackModel = ref.watch(playBackModel);
      final player = ref.watch(videoPlayerProvider);
      final selectedSubs = playbackModel?.mediaStreams?.currentSubStream;
      final noSubsModel = await playbackModel?.setSubtitle(SubStreamModel.no(), player);

      ref.read(playBackModel.notifier).update((state) => noSubsModel);

      if (noSubsModel != null) {
        await ref.read(playbackModelHelper).shouldReload(
              noSubsModel,
              isLocalTrackSwitch: true,
            );
      }

      result = await ref.read(videoPlayerProvider.notifier).takeScreenshot();

      final restoredModel = await playbackModel?.setSubtitle(selectedSubs, player);
      ref.read(playBackModel.notifier).update((state) => restoredModel);

      if (restoredModel != null) {
        await ref.read(playbackModelHelper).shouldReload(
              restoredModel,
              isLocalTrackSwitch: true,
            );
      }
    } else {
      result = await ref.read(videoPlayerProvider.notifier).takeScreenshot();
    }

    if (timer == null) {
      timer = RestartableTimer(const Duration(milliseconds: 500), () => onTimerEnd());
    } else {
      timer?.reset();
    }

    setState(() {
      visible = true;
      screenshotTaken = result;
      isCleanScreenshot = cleanScreenshot;
    });
  }

  @override
  Widget build(BuildContext context) {
    return InputHandler<VideoHotKeys>(
      autoFocus: false,
      listenRawKeyboard: true,
      keyMap: ref.watch(videoPlayerSettingsProvider.select((value) => value.currentShortcuts)),
      keyMapResult: (result) => _onKey(result),
      child: PlayerNoticePill(
        visible: visible,
        fade: const Duration(milliseconds: 500),
        icon: const Icon(Icons.image),
        text: screenshotTaken
            ? isCleanScreenshot
                ? context.localized.screenshotCleanTaken
                : context.localized.screenshotTaken
            : context.localized.errorTakingScreenshot,
      ),
    );
  }

  void takeScreenshot() {
    onTakeScreenshot(false);
  }

  void takeScreenshotClean() {
    onTakeScreenshot(true);
  }

  bool _onKey(VideoHotKeys value) {
    switch (value) {
      case VideoHotKeys.takeScreenshot:
        takeScreenshot();
        return true;
      case VideoHotKeys.takeScreenshotClean:
        takeScreenshotClean();
        return true;
      default:
        return false;
    }
  }
}
