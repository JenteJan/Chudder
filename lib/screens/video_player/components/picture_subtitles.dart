import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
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

class _PictureSubtitlesState extends ConsumerState<PictureSubtitles> {
  /// Where in the stream the subtitles are, moved by the subtitle delay.
  final ValueNotifier<Duration> _position = ValueNotifier(Duration.zero);

  /// The last position the player reported, and how long ago: reports come
  /// a few times a second, a line is due between them.
  Duration _anchor = Duration.zero;
  final Stopwatch _since = Stopwatch();

  /// How far past the last report the clock runs on its own. Further than
  /// that without a word from the player, it is stuck, not playing.
  static const _maxAhead = Duration(seconds: 2);

  Timer? _wake;
  double? _menuHeight;

  @override
  void initState() {
    super.initState();
    _anchor = ref.read(mediaPlaybackProvider).position;
    _since.start();
    ref.listenManual(mediaPlaybackProvider.select((value) => (value.position, value.playing)), (_, next) {
      if (next.$1 != _anchor) {
        _anchor = next.$1;
        _since
          ..reset()
          ..start();
      }
      _sync();
    });
    ref.listenManual(playbackRateProvider, (_, _) => _sync());
    ref.listenManual(subtitleTimingProvider.select((timing) => timing.delay), (_, _) => _sync());
    ref.listenManual(pgsSubtitlesProvider.select((pgs) => pgs.timeline), (_, _) => _sync());
    _sync();
  }

  @override
  void dispose() {
    _wake?.cancel();
    _position.dispose();
    super.dispose();
  }

  double get _speed => ref.read(mediaPlaybackProvider).playing ? ref.read(playbackRateProvider) : 0.0;

  /// Sets the position to now, and wakes again when the next line is due -
  /// a timer rather than a ticker, so nothing is drawn between lines.
  void _sync() {
    if (!mounted) return;
    _wake?.cancel();
    final speed = _speed;
    final elapsed = _since.elapsed > _maxAhead ? _maxAhead : _since.elapsed;
    final delay = ref.read(subtitleTimingProvider).delay;
    // Moved later means a line shows when the picture is that much further on.
    final now = _anchor + elapsed * speed - delay;
    _position.value = now;
    final next = ref.read(pgsSubtitlesProvider).timeline?.nextChangeAfter(now);
    if (next == null || speed <= 0) return;
    final wait = Duration(microseconds: ((next - now).inMicroseconds / speed).ceil() + 1000);
    if (_since.elapsed + wait > _maxAhead) return;
    _wake = Timer(wait, _sync);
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
    // Up with the controls and back down with them, as the app's text moves.
    return TweenAnimationBuilder<double>(
      tween: Tween(end: keepClear),
      duration: SubtitlePositionCalculator.liftDuration,
      curve: SubtitlePositionCalculator.liftCurve,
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
