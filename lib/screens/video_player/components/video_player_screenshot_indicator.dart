import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  ScreenshotResult result = ScreenshotResult.failed;
  bool isCleanScreenshot = false;

  void onTimerEnd() {
    setState(() {
      visible = false;
    });

    timer?.cancel();
    timer = null;
  }

  Future<void> onTakeScreenshot(bool cleanScreenshot) async {
    final taken = await ref.read(videoPlayerProvider.notifier).takeScreenshot(subtitles: !cleanScreenshot);
    if (!mounted) return;

    if (timer == null) {
      timer = RestartableTimer(const Duration(milliseconds: 500), () => onTimerEnd());
    } else {
      timer?.reset();
    }

    setState(() {
      visible = true;
      result = taken;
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
        text: switch (result) {
          ScreenshotResult.saved when isCleanScreenshot => context.localized.screenshotCleanTaken,
          ScreenshotResult.saved => context.localized.screenshotTaken,
          ScreenshotResult.noFolder => context.localized.screenshotNoFolder,
          ScreenshotResult.failed => context.localized.errorTakingScreenshot,
        },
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
    if (!ref.read(videoPlayerProvider).canTakeScreenshot) return false;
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
