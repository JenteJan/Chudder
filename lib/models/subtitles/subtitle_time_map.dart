import 'dart:convert';

import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';

/// How a subtitle file's times map onto the video's while it plays:
/// `video = file * scale + offset`, the same shape as the timing check's fit
/// ([SubtitleTimingFit]: `disc = srt * rate.scale + offset`). Every renderer
/// applies it through this one class - mpv as `sub-speed` and `sub-delay`,
/// the app's own drawing (text lines and Blu-ray pictures) through
/// [toFile], and a corrected copy for players that can do neither through
/// [toVideo].
///
/// The viewer's own subtitle delay is in video time and goes on top:
/// [withDelay].
class SubtitleTimeMap {
  const SubtitleTimeMap({this.rate = const SubtitleRatePair(1, 1), this.offset = Duration.zero});

  /// What the timing check found, as a map: the file's speed changed to
  /// the video's, then moved by the offset measured.
  factory SubtitleTimeMap.fromFit(SubtitleTimingFit fit) => SubtitleTimeMap(
    rate: fit.rate,
    offset: Duration(microseconds: (fit.offset * 1e6).round()),
  );

  static const identity = SubtitleTimeMap();

  /// The speed the file was made for and the one it plays at.
  final SubtitleRatePair rate;

  /// Moved after the speed change; negative shows the lines earlier.
  final Duration offset;

  /// What every time in the file is multiplied by.
  double get scale => rate.scale;

  bool get isIdentity => rate.same && offset == Duration.zero;

  /// This map with the viewer's [delay] on top of it (positive: later).
  SubtitleTimeMap withDelay(Duration delay) =>
      delay == Duration.zero ? this : SubtitleTimeMap(rate: rate, offset: offset + delay);

  /// Where in the video a time in the file shows.
  Duration toVideo(Duration file) => Duration(microseconds: (file.inMicroseconds * scale).round()) + offset;

  /// The time in the file that shows at [video].
  Duration toFile(Duration video) => Duration(microseconds: ((video - offset).inMicroseconds / scale).round());

  /// How long a stretch of the file lasts on screen.
  Duration toVideoSpan(Duration fileSpan) => Duration(microseconds: (fileSpan.inMicroseconds * scale).round());

  @override
  bool operator ==(Object other) => other is SubtitleTimeMap && other.rate == rate && other.offset == offset;

  @override
  int get hashCode => Object.hash(rate, offset);

  @override
  String toString() => isIdentity ? 'as the file says' : '$rate, ${offset.inMilliseconds / 1000} s';
}

/// What tells one version of a subtitle file from another: Jellyfin lists
/// neither a file's modified time nor its size, so its text as the server
/// hands it out stands in - its length and a hash of it. A file fixed,
/// replaced or edited on the server reads as another file.
String subtitleTextFingerprint(String text) {
  final bytes = utf8.encode(text);
  // FNV-1a, 32 bits: no crypto needed, only telling versions apart.
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return '${bytes.length}:${hash.toRadixString(16).padLeft(8, '0')}';
}

/// A weak guess, from a file alone, at the speed it was made for: when its
/// last line ends after the video does, by about the stretch between two
/// frame rates. Without a track inside the video to compare with this is
/// all there is to go on - and only a file that runs past the end says
/// anything: one that ends early may be made for another speed or may only
/// stop before the credits. A hint, never a correction.
///
/// [lastEnd] is when the file's last line ends, [runtime] the video's
/// length. Null when nothing is to be told.
SubtitleRatePair? guessSubtitleRateFromRuntime({required Duration lastEnd, required Duration runtime}) {
  if (runtime <= const Duration(minutes: 5) || lastEnd <= runtime + runtimeHintMargin) return null;
  // The smallest stretch that brings the last line inside the video, and
  // not so far that it ends before the last tenth of it.
  final candidates = [
    for (final rate in subtitleTimingRates)
      if (rate.scale < 1)
        if (lastEnd.inMicroseconds * rate.scale <= runtime.inMicroseconds)
          if (lastEnd.inMicroseconds * rate.scale >= runtime.inMicroseconds * 0.9) rate,
  ]..sort((a, b) => b.scale.compareTo(a.scale));
  return candidates.firstOrNull;
}

/// How far past the end of the video a file's last line must run before
/// [guessSubtitleRateFromRuntime] reads anything into it: a line over the
/// last frames is ordinary.
const runtimeHintMargin = Duration(seconds: 20);
