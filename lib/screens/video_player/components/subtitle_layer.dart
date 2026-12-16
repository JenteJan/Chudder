import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/screens/video_player/components/picture_subtitles.dart';
import 'package:chudder/screens/video_player/components/subtitle_clock.dart';
import 'package:chudder/util/subtitle_position_calculator.dart';

/// The subtitles over the picture. The player draws them - except while
/// they are moved in time on a player that cannot move them itself; then
/// the app draws the same lines from the subtitle file, later or earlier.
/// A Blu-ray PGS track the app always draws itself ([PictureSubtitles]).
class SubtitleLayer extends ConsumerWidget {
  const SubtitleLayer({
    required this.playerSubtitles,
    required this.showOverlay,
    this.controlsKey,
    super.key,
  });

  final Widget? playerSubtitles;
  final bool showOverlay;
  final GlobalKey? controlsKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // While a line is timed by ear the subtitles would lead the tap.
    final tapping = ref.watch(subtitleTimingProvider.select((t) => t.match?.picked != null));
    if (tapping) return const SizedBox.shrink();
    final picture = ref.watch(pgsSubtitlesProvider.select((pgs) => pgs.active));
    if (picture) return PictureSubtitles(showOverlay: showOverlay, controlsKey: controlsKey);
    final cues = ref.watch(subtitleTimingProvider.select((t) => t.cues != null));
    if (cues) return _AppSubtitles(showOverlay: showOverlay, controlsKey: controlsKey);
    return playerSubtitles ?? const SizedBox.shrink();
  }
}

class _AppSubtitles extends ConsumerStatefulWidget {
  const _AppSubtitles({required this.showOverlay, this.controlsKey});
  final bool showOverlay;
  final GlobalKey? controlsKey;

  @override
  ConsumerState<_AppSubtitles> createState() => _AppSubtitlesState();
}

class _AppSubtitlesState extends ConsumerState<_AppSubtitles> with SubtitleClock {
  String _text = '';
  double? _menuHeight;

  /// Whether the controls have been measured once. The clock shows a line
  /// as soon as it starts; drawn before that, the first line sat at a guessed
  /// height and then slid to the measured one.
  bool _measured = false;

  @override
  final Duration maxAhead = const Duration(seconds: 1);

  @override
  void listenToContent(void Function() sync) =>
      ref.listenManual(subtitleTimingProvider.select((timing) => timing.cues), (_, _) => sync());

  @override
  void showAt(Duration now) {
    final text = ref.read(subtitleTimingProvider).cues?.textAt(now) ?? '';
    if (text != _text) setState(() => _text = text);
  }

  @override
  Duration? nextChangeAfter(Duration now) => ref.read(subtitleTimingProvider).cues?.nextChangeAfter(now);

  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final height = SubtitlePositionCalculator.controlsReach(context, widget.controlsKey);
      if (!_measured || (height != null && height != _menuHeight)) {
        setState(() {
          _measured = true;
          if (height != null) _menuHeight = height;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _measure();
    // The whole area even with no line on: the controls are measured against
    // its bottom, and an empty box in its corner measured them as nothing.
    if (_text.isEmpty || !_measured) return const SizedBox.expand();
    final SubtitleSettingsModel settings = ref.watch(subtitleSettingsProvider);
    return SubtitleText(
      subModel: settings,
      padding: MediaQuery.paddingOf(context),
      offset: settings.verticalOffset,
      controlsHeight: widget.showOverlay ? (_menuHeight ?? MediaQuery.sizeOf(context).height * 0.15) : 0,
      text: _text,
    );
  }
}
