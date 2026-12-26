import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/wrappers/players/volume_keys.dart';

class VideoPlayerVolumeIndicator extends ConsumerStatefulWidget {
  const VideoPlayerVolumeIndicator({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoPlayerVolumeIndicatorState();
}

class _VideoPlayerVolumeIndicatorState extends ConsumerState<VideoPlayerVolumeIndicator> {
  late double currentVolume = ref.read(videoPlayerSettingsProvider.select((value) => value.internalVolume));

  bool showIndicator = false;
  late final timer = RestartableTimer(const Duration(seconds: 1), () {
    setState(() {
      showIndicator = false;
    });
  });

  @override
  void initState() {
    super.initState();
    DisplayHdr.active.addListener(_onHdr);
    if (DisplayHdr.active.value) _onHdr();
  }

  /// With an HDR picture up the volume keys are the player's own.
  void _onHdr() => DisplayHdr.active.value ? VolumeKeys.take(_onKey) : VolumeKeys.giveBack();

  void _onKey(double volume) {
    if (!mounted) return;
    ref.read(videoPlayerSettingsProvider.notifier).noteVolume(volume);
    // Also when it was as high or low as it goes already.
    _show(volume);
  }

  void _show(double volume) {
    setState(() {
      showIndicator = true;
      currentVolume = volume;
    });
    timer.reset();
  }

  @override
  void dispose() {
    DisplayHdr.active.removeListener(_onHdr);
    if (DisplayHdr.active.value) VolumeKeys.giveBack();
    showIndicator = false;
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      videoPlayerSettingsProvider.select((value) => value.internalVolume),
      (previous, next) => _show(next),
    );
    return IgnorePointer(
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 250),
        opacity: showIndicator ? 1 : 0,
        child: Center(
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Icon(
                    volumeIcon(currentVolume),
                  ),
                  Text(
                    context.localized.volumeIndicator(currentVolume.round()),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Colors.white,
                        ),
                  )
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

IconData volumeIcon(double value) {
  if (value <= 0) {
    return IconsaxPlusLinear.volume_mute;
  }
  if (value < 50) {
    return IconsaxPlusLinear.volume_low_1;
  }
  return IconsaxPlusLinear.volume_high;
}
