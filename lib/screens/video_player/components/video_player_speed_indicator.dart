import 'dart:math';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/screens/video_player/components/player_notice_pill.dart';
import 'package:chudder/util/localization_helper.dart';

class VideoPlayerSpeedIndicator extends ConsumerStatefulWidget {
  const VideoPlayerSpeedIndicator({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoPlayerSpeedIndicatorState();
}

class _VideoPlayerSpeedIndicatorState extends ConsumerState<VideoPlayerSpeedIndicator> {
  late double currentSpeed = ref.read(playbackRateProvider);

  bool showIndicator = false;
  late final timer = RestartableTimer(const Duration(seconds: 1), () {
    setState(() {
      showIndicator = false;
    });
  });

  @override
  void dispose() {
    showIndicator = false;
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      playbackRateProvider,
      (previous, next) {
        setState(() {
          showIndicator = true;
          currentSpeed = next;
        });
        timer.reset();
      },
    );
    return PlayerNoticePill(
      visible: showIndicator,
      icon: Transform.rotate(
        angle: currentSpeed < 1 ? pi : 0,
        child: Icon(speedIcon(currentSpeed)),
      ),
      text: context.localized.speedIndicator(currentSpeed),
    );
  }
}

IconData speedIcon(double value) {
  if (value < 1) {
    return IconsaxPlusBroken.flash;
  }
  if (value == 1) {
    return IconsaxPlusLinear.flash_slash;
  }
  return IconsaxPlusLinear.flash;
}
