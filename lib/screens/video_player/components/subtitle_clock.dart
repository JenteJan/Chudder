import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';

/// The clock subtitles the app draws itself run on: the player's position,
/// run on between its reports (they come a few times a second, a line is due
/// between them), mapped to the file's time by the subtitle timing (a
/// file's corrected speed and offset, the viewer's delay - see
/// [SubtitleTimeMap.toFile]) - and a timer to the next line,
/// not a ticker, so nothing is drawn between lines.
///
/// A user says what is on screen at a time ([showAt]), when that next
/// changes ([nextChangeAfter]), and what else is to wake it
/// ([listenToContent]).
mixin SubtitleClock<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// How far past the last report the clock runs on its own. Further than
  /// that without a word from the player, it is stuck, not playing.
  Duration get maxAhead;

  /// Shows what is on screen at [now].
  void showAt(Duration now);

  /// When what is on screen next changes after [now], or null for never.
  Duration? nextChangeAfter(Duration now);

  /// Calls [sync] whenever what is drawn changes (a new file, a new list).
  void listenToContent(void Function() sync) {}

  Duration _anchor = Duration.zero;
  final Stopwatch _since = Stopwatch();
  Timer? _wake;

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
      syncSubtitles();
    });
    ref.listenManual(playbackRateProvider, (_, _) => syncSubtitles());
    ref.listenManual(subtitleTimingProvider.select((timing) => timing.map), (_, _) => syncSubtitles());
    listenToContent(syncSubtitles);
    syncSubtitles();
  }

  @override
  void dispose() {
    _wake?.cancel();
    super.dispose();
  }

  double get _speed => ref.read(mediaPlaybackProvider).playing ? ref.read(playbackRateProvider) : 0.0;

  /// Shows what is on screen now, and wakes again when the next line is due.
  void syncSubtitles() {
    if (!mounted) return;
    _wake?.cancel();
    final speed = _speed;
    final elapsed = _since.elapsed > maxAhead ? maxAhead : _since.elapsed;
    final map = ref.read(subtitleTimingProvider).map;
    // Moved later means a line shows when the picture is that much further
    // on; a file made for a faster speed is stretched to the video's.
    final now = map.toFile(_anchor + elapsed * speed);
    showAt(now);
    final next = nextChangeAfter(now);
    if (next == null || speed <= 0) return;
    final wait = Duration(microseconds: (map.toVideoSpan(next - now).inMicroseconds / speed).ceil() + 1000);
    // Past the clock's reach the next report from the player wakes it.
    if (_since.elapsed + wait > maxAhead) return;
    _wake = Timer(wait, syncSubtitles);
  }
}
