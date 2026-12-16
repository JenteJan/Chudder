import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/screens/video_player/components/subtitle_clock.dart';
import 'package:chudder/screens/video_player/components/subtitle_lift.dart';
import 'package:chudder/screens/video_player/components/video_picture_area.dart';
import 'package:chudder/util/subtitle_position_calculator.dart';

/// A Blu-ray PGS track, drawn by the app over the picture (see
/// [PgsSubtitlesNotifier]), for every player alike.
///
/// The pictures go where the disc put them on the frame, mapped onto the
/// picture where the player shows it ([VideoPictureAreas]). The position
/// setting moves them only once it is moved away from its default, as it
/// did when mpv drew them; the controls lift them only when they would
/// cover them.
class PictureSubtitles extends ConsumerStatefulWidget {
  const PictureSubtitles({required this.showOverlay, this.controlsKey, super.key});

  final bool showOverlay;
  final GlobalKey? controlsKey;

  @override
  ConsumerState<PictureSubtitles> createState() => _PictureSubtitlesState();
}

class _PictureSubtitlesState extends ConsumerState<PictureSubtitles> with SubtitleClock {
  /// Where in the stream the subtitles are, moved by the subtitle delay.
  final ValueNotifier<Duration> _position = ValueNotifier(Duration.zero);

  @override
  final Duration maxAhead = const Duration(seconds: 2);

  double? _menuHeight;

  @override
  void listenToContent(void Function() sync) =>
      ref.listenManual(pgsSubtitlesProvider.select((pgs) => pgs.timeline), (_, _) => sync());

  @override
  void showAt(Duration now) => _position.value = now;

  @override
  Duration? nextChangeAfter(Duration now) => ref.read(pgsSubtitlesProvider).timeline?.nextChangeAfter(now);

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final height = SubtitlePositionCalculator.controlsReach(context, widget.controlsKey);
      if (height != null && height != _menuHeight) setState(() => _menuHeight = height);
    });
  }

  @override
  Widget build(BuildContext context) {
    _measure();
    final timeline = ref.watch(pgsSubtitlesProvider.select((pgs) => pgs.timeline));
    // The whole area even with nothing on: the controls are measured
    // against its bottom.
    if (timeline == null) return const SizedBox.expand();
    final offset = ref.watch(subtitleSettingsProvider.select((settings) => settings.verticalOffset));
    final padding = MediaQuery.paddingOf(context);
    final controls = widget.showOverlay ? (_menuHeight ?? MediaQuery.sizeOf(context).height * 0.15) : 0.0;
    final keepClear =
        controls <= 0 ? 0.0 : math.max(0.0, controls + SubtitlePositionCalculator.controlsGap - padding.bottom);
    // Up with the controls at once, back down with their fade, as the app's
    // text moves.
    return SubtitleLift(
      lift: keepClear,
      builder: (context, keepClear, _) => LayoutBuilder(
        builder: (context, constraints) => PgsSubtitleView(
          timeline: timeline,
          position: _position,
          videoRect: VideoPictureAreas.rectIn,
          videoRectChanges: VideoPictureAreas.changes,
          lift: constraints.maxHeight.isFinite
              ? (offset - SubtitlePositionCalculator.pictureRestOffset) * constraints.maxHeight
              : 0,
          keepClearBottom: keepClear,
          padding: padding,
        ),
      ),
    );
  }
}
