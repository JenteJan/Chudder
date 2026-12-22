import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/subtitles/pgs_subtitles_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/picture_subtitles.dart';
import 'package:chudder/screens/video_player/components/player_notice_pill.dart';
import 'package:chudder/screens/video_player/components/subtitle_clock.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/subtitle_position_calculator.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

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
    if (picture) {
      final readUntil = ref.watch(pgsSubtitlesProvider.select((pgs) => pgs.readUntil));
      final lines = PictureSubtitles(showOverlay: showOverlay, controlsKey: controlsKey);
      if (readUntil == null) return lines;
      // Only the start of the track is in: past it, nothing is drawn yet.
      return Stack(children: [Positioned.fill(child: lines), PictureSubtitlesReading(readUntil: readUntil)]);
    }
    final waiting = ref.watch(pgsSubtitlesProvider.select((pgs) => pgs.waiting));
    if (waiting) return const PictureSubtitlesReading();
    final cues = ref.watch(subtitleTimingProvider.select((t) => t.cues != null));
    if (cues) return _AppSubtitles(showOverlay: showOverlay, controlsKey: controlsKey);
    return playerSubtitles ?? const SizedBox.shrink();
  }
}

/// Where a picture subtitle track is picked that nothing can show until the
/// app has read it (see [PgsSubtitles.waiting]): after a moment, a notice
/// low on the picture that it is being read, rather than nothing at all.
/// With the start of the track read ([readUntil]), only while the film is
/// past it - a film resumed in its middle. Not focusable: a remote's keys
/// go on to the controls.
class PictureSubtitlesReading extends ConsumerStatefulWidget {
  const PictureSubtitlesReading({this.readUntil, super.key});

  final Duration? readUntil;

  /// How long a read goes on before the notice shows: one that is quick
  /// shows its lines instead.
  @visibleForTesting
  static Duration delay = const Duration(milliseconds: 1500);

  @override
  ConsumerState<PictureSubtitlesReading> createState() => _PictureSubtitlesReadingState();
}

class _PictureSubtitlesReadingState extends ConsumerState<PictureSubtitlesReading> {
  Timer? _show;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _show = Timer(PictureSubtitlesReading.delay, () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _show?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final readUntil = widget.readUntil;
    final past = readUntil == null || ref.watch(mediaPlaybackProvider.select((value) => value.position > readUntil));
    return PlayerNoticePill(
      visible: _visible && past,
      alignment: const Alignment(0, 0.8),
      icon: const LookSpinner(size: 16),
      text: context.localized.subtitlesReading,
    );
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
