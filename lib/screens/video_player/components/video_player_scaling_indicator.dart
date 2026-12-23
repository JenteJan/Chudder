import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/screens/video_player/components/player_notice_pill.dart';
import 'package:chudder/screens/video_player/components/player_option_glyphs.dart';
import 'package:chudder/util/input_handler.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/wrappers/players/mpv_scaling.dart';

/// The upscaling quality shortcut ([VideoHotKeys.cycleUpscaling]): each press
/// steps the tier on, Off - Sharp - Best and round, on the film playing at
/// once, and names the tier now in use in the middle of the picture, so the
/// three can be compared on the same frame. A press sets the tier as the
/// player's options do. Windows only, like the setting.
class VideoPlayerScalingIndicator extends ConsumerStatefulWidget {
  const VideoPlayerScalingIndicator({super.key});

  @override
  ConsumerState<VideoPlayerScalingIndicator> createState() =>
      _VideoPlayerScalingIndicatorState();
}

class _VideoPlayerScalingIndicatorState
    extends ConsumerState<VideoPlayerScalingIndicator> {
  bool _visible = false;

  /// The tier the notice names: the one the last press stepped to.
  VideoUpscaling _shown = VideoUpscaling.off;

  RestartableTimer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool _onKey(VideoHotKeys key) {
    if (key != VideoHotKeys.cycleUpscaling || !key.appliesHere) return false;
    final next = ref.read(videoPlayerSettingsProvider).upscaling.next;
    ref.read(videoPlayerSettingsProvider.notifier).setUpscaling(next);
    final timer = _timer ??= RestartableTimer(
      const Duration(milliseconds: 1500),
      () {
        if (mounted) setState(() => _visible = false);
      },
    );
    timer.reset();
    setState(() {
      _shown = next;
      _visible = true;
    });
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return InputHandler<VideoHotKeys>(
      autoFocus: false,
      listenRawKeyboard: true,
      keyMap: ref.watch(
        videoPlayerSettingsProvider.select((value) => value.currentShortcuts),
      ),
      keyMapResult: _onKey,
      child: PlayerNoticePill(
        visible: _visible,
        icon: const PlayerOptionGlyph(
          PlayerOptionIcon.upscale,
          color: Colors.white,
        ),
        text: upscalingNotice(
          context,
          _shown,
          ref.watch(upscalingSubjectProvider),
        ),
      ),
    );
  }
}

/// "Upscaling quality: Best · Animation": [tier] by name, and at Best what
/// its shader is tuned for on this film ([subject]).
String upscalingNotice(
  BuildContext context,
  VideoUpscaling tier,
  UpscalingSubject subject,
) {
  final localized = context.localized;
  final name = '${localized.upscalingTitle}: ${tier.label(context)}';
  if (tier != VideoUpscaling.best) return name;
  if (subject.poorFileCounts) return '$name · ${localized.upscalingPoorFile}';
  final kind = subject.animation
      ? UpscalingContent.animation
      : UpscalingContent.film;
  return '$name · ${kind.label(context)}';
}
