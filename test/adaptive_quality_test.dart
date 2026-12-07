// Adaptive quality on a virtual clock: a stream whose cache fills at the
// network's speed and drains at the film's bitrate, sampled once a second
// the way the app samples mpv, and switched the way the quality picker
// switches. Proves the ladder steps down once on a slow line and settles,
// steps back up when the line recovers, and leaves a direct play on the home
// network and a SyncPlay group alone.
import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/adaptive_quality.dart';
import 'package:chudder/util/bitrate_helper.dart';

const _mbps = 1000000;

/// What the app offers for a 20 Mbps film: getVideoQualityOptions' rungs.
final _rungs = getVideoQualityOptions(
  VideoQualitySettings(maxBitRate: Bitrate.original, videoBitRate: 20 * _mbps, videoCodec: 'h264'),
).keys.toList();

/// mpv on one stream: a cache filled at [throughput] and played from at the
/// stream's bitrate, a reload that starts from an empty cache.
class _SimStream {
  _SimStream({required this.sourceBitrate, required this.quality, required this.throughput});

  final int sourceBitrate;
  Bitrate quality;
  int Function(Duration elapsed) throughput;

  static const _cacheBytes = 150 * 1024 * 1024;
  static const _loadTime = Duration(seconds: 2);
  static const _resumeAt = 2.0;

  double ahead = 0;
  bool stalled = false;
  bool paused = false;
  Duration? _loadingUntil;
  int lastInflow = 0;
  Duration stalledFor = Duration.zero;
  Duration elapsed = Duration.zero;

  int get bitrate {
    final cap = quality.bitRate ?? 0;
    return cap > 0 ? math.min(cap, sourceBitrate) : sourceBitrate;
  }

  double get _maxAhead => _cacheBytes * 8 / bitrate;

  bool get loading => _loadingUntil != null && elapsed < _loadingUntil!;

  void reload(Bitrate to) {
    quality = to;
    ahead = 0;
    stalled = false;
    _loadingUntil = elapsed + _loadTime;
  }

  /// A seek out of the cache: an empty cache and a wait, like a reload.
  void seekOut() {
    ahead = 0;
    _loadingUntil = elapsed + const Duration(seconds: 1);
  }

  void tick(Duration dt) {
    elapsed += dt;
    final seconds = dt.inMicroseconds / 1e6;
    final net = throughput(elapsed);
    // A full cache only tops up what was played.
    final full = ahead >= _maxAhead;
    final inflow = full ? math.min(net, bitrate) : net;
    lastInflow = inflow;
    ahead = math.min(_maxAhead, ahead + inflow * seconds / bitrate);
    if (loading) return;
    if (paused) return;
    if (stalled) {
      stalledFor += dt;
      if (ahead >= _resumeAt) stalled = false;
      return;
    }
    ahead -= seconds;
    if (ahead <= 0) {
      ahead = 0;
      stalled = true;
    }
  }

  NetworkSample sample() => NetworkSample(
    at: clock.now(),
    stalled: stalled,
    paused: paused,
    seeking: loading,
    cacheSpeed: lastInflow ~/ 8,
    cachedAhead: Duration(milliseconds: (ahead * 1000).round()),
  );
}

/// The app's loop around the judge: sample every second, switch on a step
/// after the PlaybackInfo round trip, tell the judge it is done.
class _Run {
  _Run(this.stream, this.judge);

  final _SimStream stream;
  final AdaptiveQualityJudge judge;
  final steps = <(Duration, AdaptiveStep)>[];
  Duration stallAfter(Duration from) => const Duration(milliseconds: 250) * _stallLog.where((e) => e > from).length;
  final _stallLog = <Duration>[];
  Duration? get firstStall => _stallLog.firstOrNull;

  void start(FakeAsync async, Duration length) {
    final physics = Timer.periodic(const Duration(milliseconds: 250), (_) {
      stream.tick(const Duration(milliseconds: 250));
      if (stream.stalled) _stallLog.add(stream.elapsed);
    });
    final sampler = Timer.periodic(const Duration(seconds: 1), (_) {
      final step = judge.observe(stream.sample());
      if (step == null) return;
      steps.add((stream.elapsed, step));
      final to = switch (step) {
        StepDown(:final to) => to,
        StepUp(:final to) => to,
        GroupHint() => null,
      };
      if (to == null) return;
      // PlaybackInfo, then the reload at the position.
      Timer(const Duration(milliseconds: 300), () {
        stream.reload(to);
        if (judge.kind == AdaptiveStreamKind.directRemote && to.bitRate != null) {
          judge.kind = AdaptiveStreamKind.transcode;
        }
        judge.switched(to, clock.now());
      });
    });
    async.elapse(length);
    physics.cancel();
    sampler.cancel();
  }

  List<Duration> get switchTimes => [
    for (final (at, step) in steps)
      if (step is! GroupHint) at,
  ];
}

AdaptiveQualityJudge _judge(AdaptiveStreamKind kind, {Bitrate choice = Bitrate.original}) => AdaptiveQualityJudge(
  kind: kind,
  userChoice: choice,
  rungs: _rungs,
  sourceBitrate: 20 * _mbps,
  startedAt: clock.now(),
);

AdaptiveQualityJudge _judgeAt(AdaptiveStreamKind kind, DateTime start) => AdaptiveQualityJudge(
  kind: kind,
  userChoice: Bitrate.original,
  rungs: _rungs,
  sourceBitrate: 20 * _mbps,
  startedAt: start,
);

NetworkSample _sample(DateTime at, {bool stalled = false}) => NetworkSample(
  at: at,
  stalled: stalled,
  paused: false,
  seeking: false,
  cacheSpeed: stalled ? 400000 : 2500000,
  cachedAhead: stalled ? Duration.zero : const Duration(seconds: 30),
);

/// A line at [fast] that drops to [slow] from [dropAt], and back to [fast]
/// from [recoverAt].
int Function(Duration) _line({
  int fast = 100 * _mbps,
  int slow = 5 * _mbps,
  Duration dropAt = const Duration(minutes: 2),
  Duration? recoverAt,
}) =>
    (elapsed) => elapsed >= dropAt && (recoverAt == null || elapsed < recoverAt) ? slow : fast;

void main() {
  test('the ladder is the picker\'s rungs for a 20 Mbps film', () {
    final judge = _judge(AdaptiveStreamKind.transcode);
    expect(judge.rungs.first, Bitrate.b40Mbps);
    expect(judge.rungs.last, Bitrate.b420Kbps);
  });

  test('which streams count as what', () {
    expect(adaptiveKindOf(transcoded: false, onLocalNetwork: true), AdaptiveStreamKind.directLocal);
    expect(adaptiveKindOf(transcoded: false, onLocalNetwork: false), AdaptiveStreamKind.directRemote);
    expect(adaptiveKindOf(transcoded: true, onLocalNetwork: true), AdaptiveStreamKind.transcode);
  });

  test('a direct play on the home network is never switched, however slow', () {
    fakeAsync((async) {
      final stream = _SimStream(sourceBitrate: 20 * _mbps, quality: Bitrate.original, throughput: _line());
      final run = _Run(stream, _judge(AdaptiveStreamKind.directLocal));
      run.start(async, const Duration(minutes: 30));
      expect(stream.stalledFor, greaterThan(const Duration(minutes: 1)), reason: 'the line really was too slow');
      expect(run.steps, isEmpty);
      expect(stream.quality, Bitrate.original);
    });
  });

  test('a transcode on a throttled line steps down once, to 70% of the speed, and settles', () {
    fakeAsync((async) {
      final stream = _SimStream(sourceBitrate: 20 * _mbps, quality: Bitrate.original, throughput: _line());
      final run = _Run(stream, _judge(AdaptiveStreamKind.transcode));
      run.start(async, const Duration(minutes: 11));

      expect(run.steps, hasLength(1), reason: '${run.steps}');
      final (at, step) = run.steps.single;
      expect(step, isA<StepDown>());
      // 70% of 5 Mbps is 3.5: the rung under it.
      expect((step as StepDown).to, Bitrate.b3Mbps);
      expect(step.leavesDirectPlay, isFalse);
      // The cache carried a minute of film into the slow line; four seconds
      // into the first stall that came of it, it was a slow line.
      expect(at - run.firstStall!, lessThanOrEqualTo(const Duration(seconds: 5)));
      // Settled: no stall once the lower stream had filled.
      expect(run.stallAfter(at + const Duration(seconds: 20)), Duration.zero);
      expect(stream.quality, Bitrate.b3Mbps);
    });
  });

  test('a single short stall is a blip, not a slow line', () {
    final start = DateTime(2026);
    final judge = _judgeAt(AdaptiveStreamKind.directRemote, start);
    // A minute of playing, three seconds stalled, then on again.
    for (var second = 0; second < 300; second++) {
      final stalled = second >= 60 && second < 63;
      final step = judge.observe(_sample(start.add(Duration(seconds: second)), stalled: stalled));
      expect(step, isNull, reason: 'at ${second}s');
    }
    expect(judge.current, Bitrate.original);
  });

  test('two stalls in a minute, or one of four seconds, are a slow line', () {
    final start = DateTime(2026);
    var judge = _judgeAt(AdaptiveStreamKind.transcode, start);
    final steps = <AdaptiveStep>[];
    for (var second = 0; second < 120; second++) {
      final stalled = (second >= 30 && second < 32) || (second >= 60 && second < 62);
      final step = judge.observe(_sample(start.add(Duration(seconds: second)), stalled: stalled));
      if (step != null) steps.add(step);
    }
    expect(steps, [isA<StepDown>()]);

    judge = _judgeAt(AdaptiveStreamKind.transcode, start);
    steps.clear();
    for (var second = 0; second < 120; second++) {
      final stalled = second >= 30 && second < 36;
      final step = judge.observe(_sample(start.add(Duration(seconds: second)), stalled: stalled));
      if (step != null) steps.add(step);
      if (step != null) expect(second, 34, reason: 'four seconds into the stall');
    }
    expect(steps, [isA<StepDown>()]);
  });

  test('a stall while the stream starts is waited for, not counted', () {
    final start = DateTime(2026);
    final judge = _judgeAt(AdaptiveStreamKind.transcode, start);
    for (var second = 0; second < 60; second++) {
      final step = judge.observe(_sample(start.add(Duration(seconds: second)), stalled: second < 9));
      expect(step, isNull);
    }
  });

  test('a remote direct play goes to a transcode only after the stalls go on', () {
    fakeAsync((async) {
      final stream = _SimStream(sourceBitrate: 20 * _mbps, quality: Bitrate.original, throughput: _line());
      final judge = _judge(AdaptiveStreamKind.directRemote);
      final run = _Run(stream, judge);
      run.start(async, const Duration(minutes: 8));

      expect(run.steps.first.$2, isA<StepDown>());
      final first = run.steps.first.$2 as StepDown;
      expect(first.leavesDirectPlay, isTrue);
      expect(judge.kind, AdaptiveStreamKind.transcode);
      expect(run.switchTimes, hasLength(1));
    });
  });

  test('a seek out of the cache is not a stall', () {
    fakeAsync((async) {
      final stream = _SimStream(sourceBitrate: 20 * _mbps, quality: Bitrate.original, throughput: (_) => 30 * _mbps);
      final run = _Run(stream, _judge(AdaptiveStreamKind.transcode));
      for (var i = 0; i < 6; i++) {
        run.start(async, const Duration(seconds: 25));
        stream.seekOut();
      }
      run.start(async, const Duration(seconds: 30));
      expect(run.steps, isEmpty);
    });
  });

  test('the line recovers: back up a step at a time, five minutes apart, to the viewer\'s choice', () {
    fakeAsync((async) {
      final stream = _SimStream(
        sourceBitrate: 20 * _mbps,
        quality: Bitrate.original,
        throughput: _line(recoverAt: const Duration(minutes: 4)),
      );
      final judge = _judge(AdaptiveStreamKind.transcode);
      final run = _Run(stream, judge);
      run.start(async, const Duration(minutes: 30));

      expect(run.steps.first.$2, isA<StepDown>());
      final ups = run.steps.where((entry) => entry.$2 is StepUp).toList();
      expect(ups, isNotEmpty);
      final downAt = run.steps.first.$1;
      expect(ups.first.$1 - downAt, greaterThanOrEqualTo(const Duration(minutes: 5)));
      for (var i = 1; i < ups.length; i++) {
        expect(ups[i].$1 - ups[i - 1].$1, greaterThanOrEqualTo(const Duration(minutes: 5)));
      }
      expect(stream.quality, Bitrate.original);
      expect(judge.steppedDown, isFalse);
      // Only the one step down.
      expect(run.steps.where((e) => e.$2 is StepDown), hasLength(1));
    });
  });

  test('never back above the viewer\'s own choice', () {
    fakeAsync((async) {
      final stream = _SimStream(
        sourceBitrate: 20 * _mbps,
        quality: Bitrate.b8Mbps,
        throughput: _line(slow: 3 * _mbps, recoverAt: const Duration(minutes: 12)),
      );
      final judge = _judge(AdaptiveStreamKind.transcode, choice: Bitrate.b8Mbps);
      final run = _Run(stream, judge);
      run.start(async, const Duration(minutes: 40));

      expect(run.steps.first.$2, isA<StepDown>());
      for (final (_, step) in run.steps) {
        if (step is StepUp) {
          expect(judge.bitrateOf(step.to), lessThanOrEqualTo(8 * _mbps));
        }
      }
      expect(stream.quality, Bitrate.b8Mbps);
    });
  });

  test('without a measured speed, one rung is tried after ten healthy minutes; a failed try goes back', () {
    fakeAsync((async) {
      // 5 Mbps for good: the cache full at 3 Mbps only tops up what plays.
      final stream = _SimStream(sourceBitrate: 20 * _mbps, quality: Bitrate.original, throughput: _line());
      final run = _Run(stream, _judge(AdaptiveStreamKind.transcode));
      run.start(async, const Duration(minutes: 60));

      final ups = run.steps.where((e) => e.$2 is StepUp).toList();
      expect(ups, isNotEmpty);
      final downAt = run.steps.first.$1;
      expect(ups.first.$1 - downAt, greaterThanOrEqualTo(const Duration(minutes: 10)));
      // Never above what the line carries for long, and few switches all told.
      expect(run.switchTimes.length, lessThanOrEqualTo(6), reason: '${run.steps}');
      expect(stream.bitrate, lessThanOrEqualTo(5 * _mbps));
    });
  });

  test('in a SyncPlay group nothing is switched; the viewer gets a hint', () {
    fakeAsync((async) {
      final stream = _SimStream(
        sourceBitrate: 20 * _mbps,
        quality: Bitrate.original,
        throughput: _line(recoverAt: const Duration(minutes: 25)),
      );
      final judge = _judge(AdaptiveStreamKind.transcode)..inGroup = true;
      final run = _Run(stream, judge);
      run.start(async, const Duration(minutes: 40));

      expect(run.switchTimes, isEmpty);
      expect(stream.quality, Bitrate.original);
      final hints = run.steps.where((e) => e.$2 is GroupHint).toList();
      expect(hints, isNotEmpty);
      for (var i = 1; i < hints.length; i++) {
        expect(hints[i].$1 - hints[i - 1].$1, greaterThanOrEqualTo(const Duration(minutes: 10)));
      }
    });
  });

  test('the viewer\'s own pick is the new ceiling, and pinning stops the stepping', () {
    final start = DateTime(2026);
    final judge = AdaptiveQualityJudge(
      kind: AdaptiveStreamKind.transcode,
      userChoice: Bitrate.original,
      rungs: _rungs,
      sourceBitrate: 20 * _mbps,
      startedAt: start,
    );
    judge.switched(Bitrate.b3Mbps, start);
    expect(judge.steppedDown, isTrue);
    judge.userPicked(Bitrate.b6Mbps, start);
    expect(judge.steppedDown, isFalse);
    expect(judge.userChoice, Bitrate.b6Mbps);

    judge.pin();
    var at = start.add(const Duration(minutes: 1));
    for (var i = 0; i < 30; i++) {
      at = at.add(const Duration(seconds: 1));
      final step = judge.observe(
        NetworkSample(
          at: at,
          stalled: true,
          paused: false,
          seeking: false,
          cacheSpeed: 100000,
          cachedAhead: Duration.zero,
        ),
      );
      expect(step, isNull);
    }
  });
}
