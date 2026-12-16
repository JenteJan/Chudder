import 'dart:math' as math;
import 'dart:typed_data';

import 'package:chudder/util/background_work.dart';

/// A subtitle timed for one frame rate and played at another: every time in
/// it is [from]/[to] times what it should be. Bazarr's `change_FPS(from, to)`
/// multiplies every time by exactly that.
class SubtitleRatePair {
  const SubtitleRatePair(this.from, this.to);

  final double from;
  final double to;

  /// What the file's times are multiplied by to fit the video.
  double get scale => from / to;

  /// The file was made for the video's own speed.
  bool get same => from == to;

  @override
  bool operator ==(Object other) => other is SubtitleRatePair && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => same ? 'same speed' : '$from -> $to fps';
}

/// The speeds a subtitle file is commonly made for and played at: a PAL
/// release (25), film (24), NTSC film (23.976) and NTSC video (29.97/30).
/// 30 to 29.97 is the same stretch as 24 to 23.976 (1000/1001): it is tried
/// once, and named after film.
const subtitleTimingRates = [
  SubtitleRatePair(1, 1),
  SubtitleRatePair(25, 23.976),
  SubtitleRatePair(23.976, 25),
  SubtitleRatePair(24, 23.976),
  SubtitleRatePair(23.976, 24),
  SubtitleRatePair(25, 24),
  SubtitleRatePair(24, 25),
  SubtitleRatePair(30, 29.97),
  SubtitleRatePair(29.97, 30),
];

/// How a file's times map onto the video's: `video = file * rate.scale +
/// offset` (seconds), and how many of the file's lines then start where a
/// line of the reference starts.
class SubtitleTimingFit {
  const SubtitleTimingFit(this.rate, this.offset, this.matches);

  final SubtitleRatePair rate;

  /// Seconds added after the speed change; negative is earlier.
  final double offset;
  final int matches;

  @override
  String toString() => '$rate, ${offset.toStringAsFixed(2)} s: $matches lines';
}

enum SubtitleTimingState {
  /// The file lines up with the video as it is.
  fits,

  /// The file is confidently off: [SubtitleTimingVerdict.best] says by how much.
  off,

  /// Nothing to tell: too few lines, or no fit clearly better than the others.
  unsure,
}

/// What the timing check found.
class SubtitleTimingVerdict {
  const SubtitleTimingVerdict({
    required this.state,
    required this.cues,
    required this.referenceCues,
    this.best,
    this.runnerUp,
    this.asIs = 0,
  });

  final SubtitleTimingState state;

  /// The best fit of all.
  final SubtitleTimingFit? best;

  /// The best fit that is not [best] (another speed, or more than a second
  /// away from it): how well chance does.
  final SubtitleTimingFit? runnerUp;

  /// Lines that line up with the file as it is (within a second either way).
  final int asIs;
  final int cues;
  final int referenceCues;

  bool get off => state == SubtitleTimingState.off;

  @override
  String toString() =>
      '${state.name}: best $best, runner-up $runnerUp, as is $asIs of $cues ($referenceCues reference)';
}

/// The thresholds of [fitSubtitleTiming], from Twelve Monkeys (a 25 fps
/// PAL .srt 72 s off a 23.976 fps Blu-ray, 1595 lines against its English
/// PGS track: the right fit lines up 821, the best wrong one 139 - chance,
/// about 9 %) and synthetic files (see test/subtitle_timing_fit_test.dart).
abstract final class SubtitleTimingThresholds {
  /// Two starts this close count as the same line: a PGS picture and a text
  /// line for the same words start within a frame or three of each other.
  static const tolerance = 0.12;

  /// How far off a file is looked for, either way.
  static const search = 15 * 60.0;

  /// Too few lines in either file to tell anything.
  static const minCues = 40;

  /// The best fit must line up at least this share of the smaller file's
  /// lines: chance lines up about 9 % at the best wrong offset.
  static const minShare = 0.2;

  /// ... and at least this many times as many lines as any other fit.
  static const minLead = 2.0;

  /// A file at the video's speed and less than this many seconds off fits:
  /// two subtitles made apart start their lines up to half a second apart.
  static const shiftWorthFixing = 1.0;
}

/// Finds how a subtitle file's lines ([cues], start times in seconds) map
/// onto the video's, against a [reference] of the same video (another
/// subtitle track inside it, any language: its start times in seconds).
///
/// Every speed in [subtitleTimingRates] and every offset within
/// [SubtitleTimingThresholds.search] is tried; the best fit is the one that
/// lines up the most starts. It is only trusted when it clearly beats
/// chance and every other fit; a file that fits as it is gets
/// [SubtitleTimingState.fits], never a warning.
SubtitleTimingVerdict fitSubtitleTiming(List<double> cues, List<double> reference) =>
    runSteppedWorkNow(SubtitleTimingFitter(cues, reference));

/// [fitSubtitleTiming] away from the UI thread (see [runSteppedWork]).
Future<SubtitleTimingVerdict> fitSubtitleTimingInBackground(List<double> cues, List<double> reference) {
  // Plain lists into the isolate, nothing else.
  final a = List<double>.of(cues), b = List<double>.of(reference);
  return runSteppedWork(() => SubtitleTimingFitter(a, b), debugName: 'subtitle timing fit');
}

/// [fitSubtitleTiming], a step at a time.
class SubtitleTimingFitter extends SteppedWork<SubtitleTimingVerdict> {
  SubtitleTimingFitter(List<double> cues, List<double> reference)
    : _cues = _sortedUnique(cues),
      _reference = _sortedUnique(reference);

  final Float64List _cues;
  final Float64List _reference;
  late SubtitleTimingVerdict _result;

  /// Histogram bins, seconds.
  static const _bin = 0.02;

  @override
  SubtitleTimingVerdict get result => _result;

  static Float64List _sortedUnique(List<double> values) {
    final sorted = [...values.where((v) => v.isFinite && v >= 0)]..sort();
    final unique = <double>[];
    for (final v in sorted) {
      if (unique.isEmpty || v - unique.last > 0.001) unique.add(v);
    }
    return Float64List.fromList(unique);
  }

  @override
  Iterable<void> steps() sync* {
    final cues = _cues, ref = _reference;
    if (cues.length < SubtitleTimingThresholds.minCues || ref.length < SubtitleTimingThresholds.minCues) {
      _result = SubtitleTimingVerdict(state: SubtitleTimingState.unsure, cues: cues.length, referenceCues: ref.length);
      return;
    }
    const search = SubtitleTimingThresholds.search;
    const tolerance = SubtitleTimingThresholds.tolerance;
    final bins = (2 * search / _bin).ceil() + 1;
    final window = (2 * tolerance / _bin).round();
    final fits = <SubtitleTimingFit>[];

    final tried = <double>[];
    for (final rate in subtitleTimingRates) {
      final scale = rate.scale;
      if (tried.any((t) => (t - scale).abs() < 1e-6)) continue;
      tried.add(scale);
      // Every pair of starts within the search: the offset that would line
      // them up, counted. The offsets of the right fit pile up in one place.
      final histogram = Int32List(bins);
      var low = 0;
      for (var i = 0; i < cues.length; i++) {
        final x = cues[i] * scale;
        while (low < ref.length && ref[low] < x - search) {
          low++;
        }
        for (var j = low; j < ref.length && ref[j] <= x + search; j++) {
          histogram[((ref[j] - x + search) / _bin).floor()]++;
        }
        if (i % 400 == 399) yield null;
      }
      // Pairs within a tolerance-wide window, its best few places.
      final sums = Int32List(bins);
      var sum = 0;
      for (var k = 0; k < bins; k++) {
        sum += histogram[k];
        if (k >= window) sum -= histogram[k - window];
        sums[k] = sum;
      }
      yield null;
      for (final peak in _peaks(sums, count: 3, apart: (1.0 / _bin).round())) {
        // The window ending at bin [peak] is centred half a window back.
        final centre = (peak - window / 2 + 0.5) * _bin - search;
        fits.add(_refine(rate, centre, span: 0.12));
      }
      yield null;
    }

    fits.sort((a, b) => b.matches.compareTo(a.matches));
    var best = fits.first;
    best = SubtitleTimingFit(best.rate, _medianOffset(best), best.matches);
    final runnerUp = fits.skip(1).where((f) => !_same(f, best)).firstOrNull;
    final asIs = _refine(const SubtitleRatePair(1, 1), 0, span: SubtitleTimingThresholds.shiftWorthFixing).matches;
    yield null;

    final smaller = math.min(cues.length, ref.length);
    final confident =
        best.matches >= SubtitleTimingThresholds.minShare * smaller &&
        best.matches >= SubtitleTimingThresholds.minLead * (runnerUp?.matches ?? 0);
    final atSpeed = best.rate.same && best.offset.abs() < SubtitleTimingThresholds.shiftWorthFixing;
    final state = !confident
        ? SubtitleTimingState.unsure
        : atSpeed
        ? SubtitleTimingState.fits
        : SubtitleTimingState.off;
    _result = SubtitleTimingVerdict(
      state: state,
      best: best,
      runnerUp: runnerUp,
      asIs: asIs,
      cues: cues.length,
      referenceCues: ref.length,
    );
  }

  static bool _same(SubtitleTimingFit a, SubtitleTimingFit b) =>
      (a.rate.scale - b.rate.scale).abs() < 1e-6 && (a.offset - b.offset).abs() < 1.0;

  /// The [count] highest places of [sums], at least [apart] bins from each
  /// other.
  static List<int> _peaks(Int32List sums, {required int count, required int apart}) {
    final picked = <int>[];
    for (var n = 0; n < count; n++) {
      var at = -1;
      for (var k = 0; k < sums.length; k++) {
        if (at != -1 && sums[k] <= sums[at]) continue;
        if (picked.any((p) => (p - k).abs() < apart)) continue;
        at = k;
      }
      if (at == -1 || sums[at] == 0) break;
      picked.add(at);
    }
    return picked;
  }

  /// The best offset within [span] of [centre] at [rate], in 10 ms steps,
  /// counted exactly: lines, not pairs.
  SubtitleTimingFit _refine(SubtitleRatePair rate, double centre, {required double span}) {
    var bestOffset = centre;
    var bestCount = -1;
    final steps = (span / 0.01).round();
    for (var s = -steps; s <= steps; s++) {
      final offset = centre + s * 0.01;
      final count = _count(rate.scale, offset);
      if (count > bestCount || (count == bestCount && offset.abs() < bestOffset.abs())) {
        bestCount = count;
        bestOffset = offset;
      }
    }
    return SubtitleTimingFit(rate, bestOffset, bestCount);
  }

  /// How many lines start within the tolerance of a reference start.
  int _count(double scale, double offset) {
    var n = 0;
    for (final c in _cues) {
      if (_nearest(c * scale + offset) != null) n++;
    }
    return n;
  }

  /// The reference start nearest [x], when within the tolerance.
  double? _nearest(double x) {
    final ref = _reference;
    var low = 0, high = ref.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (ref[mid] < x) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    double? best;
    for (final k in [low - 1, low]) {
      if (k < 0 || k >= ref.length) continue;
      final d = (ref[k] - x).abs();
      if (d <= SubtitleTimingThresholds.tolerance && (best == null || d < (best - x).abs())) best = ref[k];
    }
    return best;
  }

  /// [fit]'s offset made exact: the median of how far each lined-up line
  /// still is from its reference.
  double _medianOffset(SubtitleTimingFit fit) {
    final residuals = <double>[];
    for (final c in _cues) {
      final x = c * fit.rate.scale + fit.offset;
      final r = _nearest(x);
      if (r != null) residuals.add(r - x);
    }
    if (residuals.isEmpty) return fit.offset;
    residuals.sort();
    final offset = fit.offset + residuals[residuals.length ~/ 2];
    return (offset * 1000).round() / 1000;
  }
}
