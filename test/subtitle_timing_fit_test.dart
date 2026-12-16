import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations_en.dart';
import 'package:chudder/models/subtitles/subtitle_timing_fit.dart';
import 'package:chudder/screens/subtitles/subtitle_timing_tile.dart';

/// A film's worth of line starts, as a track inside the video has them: a
/// line every few seconds, never two closer than 0.8 s.
List<double> _reference(Random random, {int lines = 1766, double length = 7800}) {
  final starts = <double>[];
  var t = 60.0 + random.nextDouble() * 30;
  while (starts.length < lines && t < length) {
    starts.add(t);
    t += 0.8 + -log(1 - random.nextDouble()) * (length / lines - 0.8);
  }
  return starts;
}

/// A subtitle file for the same film, made apart from [reference]: most of
/// its lines, a few of its own, each start a little off - then timed for
/// another release, `video = file * rate.scale + offset`.
List<double> _file(
  Random random,
  List<double> reference, {
  SubtitleRatePair rate = const SubtitleRatePair(1, 1),
  double offset = 0,
  double keep = 0.85,
  double extra = 0.1,
  double jitter = 0.05,
}) {
  final video = <double>[
    for (final r in reference)
      if (random.nextDouble() < keep) r + (random.nextDouble() * 2 - 1) * jitter,
    for (var i = 0; i < reference.length * extra; i++)
      reference.first + random.nextDouble() * (reference.last - reference.first),
  ];
  return [for (final v in video) (v - offset) / rate.scale].where((t) => t >= 0).toList()..sort();
}

void main() {
  final en = AppLocalizationsEn();

  group('fitSubtitleTiming', () {
    test('a 25 fps PAL file 72 s off a 23.976 fps video (Twelve Monkeys) is found, speed and offset', () {
      final random = Random(12);
      final reference = _reference(random);
      // Twelve Monkeys: 821 of the file's 1595 lines start on a PGS picture.
      final file = _file(
        random,
        reference,
        rate: const SubtitleRatePair(25, 23.976),
        offset: -72.04,
        keep: 0.6,
        extra: 0.3,
      );
      final verdict = fitSubtitleTiming(file, reference);
      expect(verdict.state, SubtitleTimingState.off);
      expect(verdict.best!.rate, const SubtitleRatePair(25, 23.976));
      expect(verdict.best!.offset, closeTo(-72.04, 0.05));
      expect(verdict.best!.matches, greaterThan(verdict.runnerUp!.matches * SubtitleTimingThresholds.minLead));
      expect(subtitleTimingVerdictLine(en, verdict), 'Made for a 25 fps version and 72 s off');
    });

    test('the same file put right fits, with no warning', () {
      final random = Random(12);
      final reference = _reference(random);
      final file = _file(
        random,
        reference,
        rate: const SubtitleRatePair(25, 23.976),
        offset: -72.04,
        keep: 0.6,
        extra: 0.3,
      );
      final best = fitSubtitleTiming(file, reference).best!;
      final fixed = [for (final t in file) t * best.rate.scale + best.offset];
      final verdict = fitSubtitleTiming(fixed, reference);
      expect(verdict.state, SubtitleTimingState.fits);
      expect(verdict.best!.rate.same, isTrue);
      expect(verdict.best!.offset.abs(), lessThan(0.05));
      expect(subtitleTimingVerdictLine(en, verdict), isNull);
    });

    test('a correct file fits, and so does one a few tenths of a second apart', () {
      for (final offset in [0.0, 0.4, -0.6]) {
        final random = Random(7);
        final reference = _reference(random);
        final verdict = fitSubtitleTiming(_file(random, reference, offset: offset), reference);
        expect(verdict.state, SubtitleTimingState.fits, reason: 'offset $offset: $verdict');
        expect(subtitleTimingVerdictLine(en, verdict), isNull);
      }
    });

    test('a file only shifted is found at the right speed, early or late', () {
      final random = Random(3);
      final reference = _reference(random);
      final early = fitSubtitleTiming(_file(random, reference, offset: 2.5), reference);
      expect(early.state, SubtitleTimingState.off);
      expect(early.best!.rate.same, isTrue);
      expect(early.best!.offset, closeTo(2.5, 0.05));
      expect(subtitleTimingVerdictLine(en, early), 'Every line 2.5 s early');

      final late = fitSubtitleTiming(_file(random, reference, offset: -312), reference);
      expect(late.state, SubtitleTimingState.off);
      expect(late.best!.offset, closeTo(-312, 0.05));
      expect(subtitleTimingVerdictLine(en, late), 'Every line 5 min 12 s late');
    });

    test('every speed pair is told apart', () {
      for (final rate in subtitleTimingRates.where((r) => !r.same)) {
        final random = Random(rate.hashCode);
        final reference = _reference(random);
        final verdict = fitSubtitleTiming(_file(random, reference, rate: rate, offset: 4), reference);
        expect(verdict.state, SubtitleTimingState.off, reason: '$rate: $verdict');
        // 30 to 29.97 is 24 to 23.976 again, and named so.
        expect(verdict.best!.rate.scale, closeTo(rate.scale, 1e-6));
        expect(verdict.best!.offset, closeTo(4, 0.05));
      }
    });

    test('a reference in another language, split into lines its own way, still tells', () {
      final random = Random(5);
      final reference = _reference(random);
      final verdict = fitSubtitleTiming(
        _file(
          random,
          reference,
          rate: const SubtitleRatePair(25, 23.976),
          offset: 10,
          keep: 0.4,
          extra: 0.4,
          jitter: 0.08,
        ),
        reference,
      );
      expect(verdict.state, SubtitleTimingState.off, reason: '$verdict');
      expect(verdict.best!.rate, const SubtitleRatePair(25, 23.976));
    });

    test('a file for another film is never called off: unsure', () {
      final random = Random(9);
      final reference = _reference(random);
      final other = _reference(Random(99), lines: 1500);
      final verdict = fitSubtitleTiming(other, reference);
      expect(verdict.state, SubtitleTimingState.unsure, reason: '$verdict');
      expect(subtitleTimingVerdictLine(en, verdict), isNull);
    });

    test('noise around the right lines does not hide them', () {
      final random = Random(11);
      final reference = _reference(random);
      final verdict = fitSubtitleTiming(
        _file(random, reference, offset: -20, keep: 0.5, extra: 1.0, jitter: 0.09),
        reference,
      );
      expect(verdict.state, SubtitleTimingState.off, reason: '$verdict');
      expect(verdict.best!.offset, closeTo(-20, 0.06));
    });

    test('a sparse reference - a forced track, a few lines - tells nothing', () {
      final random = Random(4);
      final reference = _reference(random);
      final sparse = [for (var i = 0; i < reference.length; i += 60) reference[i]];
      final verdict = fitSubtitleTiming(_file(random, reference, offset: 30), sparse);
      expect(sparse.length, lessThan(SubtitleTimingThresholds.minCues));
      expect(verdict.state, SubtitleTimingState.unsure);
    });

    test('off the UI thread it finds the same', () async {
      final random = Random(12);
      final reference = _reference(random);
      final file = _file(
        random,
        reference,
        rate: const SubtitleRatePair(25, 23.976),
        offset: -72.04,
        keep: 0.6,
        extra: 0.3,
      );
      final here = fitSubtitleTiming(file, reference);
      final there = await fitSubtitleTimingInBackground(file, reference);
      expect(there.state, here.state);
      expect(there.best!.offset, here.best!.offset);
      expect(there.best!.matches, here.best!.matches);
    });
  });

  test('offsets and rates read as people write them', () {
    expect(subtitleTimingOffsetText(en, 2.46), '2.5 s');
    expect(subtitleTimingOffsetText(en, -72.04), '72 s');
    expect(subtitleTimingOffsetText(en, 125), '2 min 5 s');
    expect(subtitleFrameRateText(25), '25');
    expect(subtitleFrameRateText(23.976), '23.976');
  });
}
