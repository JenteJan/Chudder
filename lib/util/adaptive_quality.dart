import 'dart:math' as math;

import 'package:chudder/util/bitrate_helper.dart';

/// How the film reaches the player, as far as stepping its quality goes.
enum AdaptiveStreamKind {
  /// The file itself, from a server on this network: never touched. A stall
  /// here is the disk or the wifi having a moment, and a transcode would only
  /// cost the server and the picture.
  directLocal,

  /// The file itself, over the internet: stepped down to a transcode only
  /// after the stalls go on, and said so.
  directRemote,

  /// A stream the server makes: stepped down and up freely.
  transcode,
}

/// What mpv says about its network side at one moment.
class NetworkSample {
  const NetworkSample({
    required this.at,
    required this.stalled,
    required this.paused,
    required this.seeking,
    required this.cacheSpeed,
    required this.cachedAhead,
  });

  /// When it was asked.
  final DateTime at;

  /// mpv's `paused-for-cache`: playing, but waiting for the network.
  final bool stalled;

  /// mpv's `pause`: held by the viewer (or the group), not waiting on
  /// anything.
  final bool paused;

  /// mpv's `seeking`: on the way to a new place, which always waits for the
  /// network first.
  final bool seeking;

  /// mpv's `cache-speed`: what came in over the last second, in bytes per
  /// second. Near the stream's own bitrate once the cache is full (it only
  /// tops up what was played), the network's speed while it fills.
  final int cacheSpeed;

  /// mpv's `demuxer-cache-duration`: how much film is in hand.
  final Duration cachedAhead;

  int get bitsPerSecond => cacheSpeed * 8;
}

/// What [AdaptiveQualityJudge] wants done.
sealed class AdaptiveStep {
  const AdaptiveStep();
}

/// To a lower quality, because the stalls go on. [leavesDirectPlay] when the
/// file played as it is until now and will be a transcode.
class StepDown extends AdaptiveStep {
  const StepDown(this.to, {required this.leavesDirectPlay});
  final Bitrate to;
  final bool leavesDirectPlay;

  @override
  String toString() => 'StepDown(${to.name}${leavesDirectPlay ? ', leaves direct play' : ''})';
}

/// Back up, because the network has been fine for a while. [to] is the
/// viewer's own choice once the way back reaches it.
class StepUp extends AdaptiveStep {
  const StepUp(this.to);
  final Bitrate to;

  @override
  String toString() => 'StepUp(${to.name})';
}

/// In a SyncPlay group nothing is switched on the group's behalf: a reload
/// holds every member. The viewer is told instead.
class GroupHint extends AdaptiveStep {
  const GroupHint();

  @override
  String toString() => 'GroupHint';
}

/// Which [AdaptiveStreamKind] a stream is: a transcode wherever it comes
/// from, the file itself by where the server is.
AdaptiveStreamKind adaptiveKindOf({required bool transcoded, required bool onLocalNetwork}) {
  if (transcoded) return AdaptiveStreamKind.transcode;
  return onLocalNetwork ? AdaptiveStreamKind.directLocal : AdaptiveStreamKind.directRemote;
}

/// The thresholds, together so a test can read them back.
class AdaptiveQualityConfig {
  const AdaptiveQualityConfig({
    this.stallsInWindow = 2,
    this.stallWindow = const Duration(seconds: 60),
    this.longStall = const Duration(seconds: 4),
    this.settleGrace = const Duration(seconds: 10),
    this.seekGrace = const Duration(seconds: 3),
    this.downCooldown = const Duration(seconds: 30),
    this.headroom = 0.7,
    this.upEvery = const Duration(minutes: 5),
    this.upHealthy = const Duration(minutes: 3),
    this.upHeadroom = 1.5,
    this.upAhead = const Duration(seconds: 20),
    this.probeAfter = const Duration(minutes: 10),
    this.failedUpWindow = const Duration(minutes: 2),
    this.evidenceAge = const Duration(minutes: 10),
    this.groupHintEvery = const Duration(minutes: 10),
  });

  /// So many stalls inside [stallWindow] are a slow network, not a blip.
  final int stallsInWindow;
  final Duration stallWindow;

  /// One stall this long is too.
  final Duration longStall;

  /// After a start, a reload or a quality switch: the first fill is waited
  /// for, not counted.
  final Duration settleGrace;

  /// After a seek has landed: the refill is the seek's, not the network's.
  final Duration seekGrace;

  /// Between two steps down: the lower stream gets the time to fill.
  final Duration downCooldown;

  /// A step down goes to the rung under this share of the measured speed.
  final double headroom;

  /// Never more than one step up in this time, and none this soon after any
  /// switch.
  final Duration upEvery;

  /// A step up waits for this long without a stall,
  final Duration upHealthy;

  /// and for a measured speed this many times the next rung's bitrate,
  final double upHeadroom;

  /// with at least this much film in hand.
  final Duration upAhead;

  /// Without a speed to go by - a full cache only tops up what was played,
  /// so it says nothing of the network - one rung up is tried after this
  /// long healthy; doubled each time a try fails.
  final Duration probeAfter;

  /// A step down this soon after a step up means the step up failed: back to
  /// where it came from, and the next try waits longer.
  final Duration failedUpWindow;

  /// How long a measured speed counts as evidence for a step up.
  final Duration evidenceAge;

  /// How often a group member is told the connection is slow, at most.
  final Duration groupHintEvery;
}

/// Decides when a stream that keeps stalling goes down a quality, and when it
/// goes back up. Fed a [NetworkSample] about once a second while the film
/// plays; owns no timers, so it runs the same on a virtual clock.
///
/// Down: two stalls in a minute, or one of four seconds, outside the settling
/// after a start, a switch or a seek. To the highest rung at or under 70% of
/// the speed measured while it stalled, and always at least one rung down.
/// Up: no stall for three minutes, the cache well filled, at most once every
/// five minutes, and only as far as a measured speed of 1.5 times the rung
/// allows - or, with no speed to go by, one rung after ten healthy minutes
/// (doubled after each try that stalls). Never above the viewer's choice.
class AdaptiveQualityJudge {
  AdaptiveQualityJudge({
    required this.kind,
    required Bitrate userChoice,
    required List<Bitrate> rungs,
    this.sourceBitrate,
    required DateTime startedAt,
    this.config = const AdaptiveQualityConfig(),
  }) : _userChoice = userChoice,
       _current = userChoice,
       _rungs = (rungs.where((rung) => (rung.bitRate ?? 0) > 0).toList()
         ..sort((a, b) => b.calculatedBitRate.compareTo(a.calculatedBitRate))),
       _graceUntil = startedAt.add(config.settleGrace),
       _healthySince = startedAt,
       _probeAfter = config.probeAfter;

  final AdaptiveQualityConfig config;

  /// Changes when a switch turns a direct play into a transcode, or the
  /// viewer's pick turns it back.
  AdaptiveStreamKind kind;

  /// The file's own bitrate, for what "original" costs.
  int? sourceBitrate;

  /// Whether the player is in a SyncPlay group now.
  bool inGroup = false;

  final List<Bitrate> _rungs;
  Bitrate _userChoice;
  Bitrate _current;

  /// The viewer said to keep the quality as it is: nothing more for this
  /// item.
  bool _pinned = false;

  DateTime _graceUntil;
  bool _wasSeeking = false;

  DateTime? _stallStart;
  final List<DateTime> _stallStarts = [];
  bool _stallActed = false;

  /// What came in while stalled, bits per second, with when.
  final List<(DateTime, int)> _fillSpeeds = [];

  /// Speeds clearly above the stream's bitrate: the network's, not the
  /// player's appetite.
  final List<(DateTime, int)> _evidence = [];

  DateTime _healthySince;
  DateTime? _lastDown;
  DateTime? _lastUp;
  DateTime? _lastSwitch;
  Bitrate? _beforeUp;
  Duration _probeAfter;
  DateTime? _lastGroupHint;

  /// The quality the viewer chose.
  Bitrate get userChoice => _userChoice;

  /// The quality in force.
  Bitrate get current => _current;

  /// Whether the quality is below the viewer's choice on the judge's say.
  bool get steppedDown => _current != _userChoice;

  bool get pinned => _pinned;

  /// The rungs from the top, every one with a bitrate.
  List<Bitrate> get rungs => List.unmodifiable(_rungs);

  /// What [quality] costs, bits per second: its cap, or the file's own for
  /// the original (and Auto, which caps nothing either).
  int bitrateOf(Bitrate quality) {
    final cap = quality.bitRate ?? 0;
    if (cap > 0) return math.min(cap, sourceBitrate ?? cap);
    return sourceBitrate ?? (_rungs.isEmpty ? 0 : _rungs.first.calculatedBitRate);
  }

  /// The viewer picked a quality themselves: that is the new ceiling, and
  /// whatever the judge had stepped is forgotten.
  void userPicked(Bitrate quality, DateTime at) {
    _userChoice = quality;
    _current = quality;
    _probeAfter = config.probeAfter;
    _beforeUp = null;
    _noteSwitch(at);
  }

  /// Back to the viewer's choice and left there, from the notice's button.
  void pin() => _pinned = true;

  /// A switch the judge asked for has been made.
  void switched(Bitrate to, DateTime at) {
    _current = to;
    _noteSwitch(at);
  }

  void _noteSwitch(DateTime at) {
    _lastSwitch = at;
    _graceUntil = at.add(config.settleGrace);
    _stallStart = null;
    _stallStarts.clear();
    _stallActed = false;
    _fillSpeeds.clear();
    _healthySince = at;
  }

  AdaptiveStep? observe(NetworkSample sample) {
    final at = sample.at;
    if (kind == AdaptiveStreamKind.directLocal) return null;

    // On the way somewhere: the refill afterwards is the seek's.
    if (sample.seeking) {
      _wasSeeking = true;
      _stallStart = null;
      return null;
    }
    if (_wasSeeking) {
      _wasSeeking = false;
      final until = at.add(config.seekGrace);
      if (until.isAfter(_graceUntil)) _graceUntil = until;
    }
    // Held by the viewer or the group: says nothing either way.
    if (sample.paused) {
      _stallStart = null;
      return null;
    }

    _forgetOld(at);
    final bitrate = bitrateOf(_current);
    if (sample.cacheSpeed > 0 && sample.bitsPerSecond > bitrate * 1.2) {
      _evidence.add((at, sample.bitsPerSecond));
    }

    if (sample.stalled) return _onStall(sample);

    if (_stallStart != null) {
      _stallStart = null;
      _stallActed = false;
    }
    return _maybeUp(sample);
  }

  AdaptiveStep? _onStall(NetworkSample sample) {
    final at = sample.at;
    _healthySince = at;
    if (sample.cacheSpeed > 0) _fillSpeeds.add((at, sample.bitsPerSecond));
    if (at.isBefore(_graceUntil)) return null;

    if (_stallStart == null) {
      _stallStart = at;
      _stallStarts.add(at);
      // What the network managed before it slowed down is no promise now.
      _evidence.clear();
    }
    if (_stallActed) return null;

    final long = at.difference(_stallStart!) >= config.longStall;
    final many = _stallStarts.length >= config.stallsInWindow;
    if (!long && !many) return null;
    _stallActed = true;

    if (inGroup) {
      final last = _lastGroupHint;
      if (last != null && at.difference(last) < config.groupHintEvery) return null;
      _lastGroupHint = at;
      return const GroupHint();
    }
    if (_pinned) return null;
    final lastDown = _lastDown;
    if (lastDown != null && at.difference(lastDown) < config.downCooldown) return null;

    final to = _downTarget(at);
    if (to == null) return null;
    _lastDown = at;
    return StepDown(to, leavesDirectPlay: kind == AdaptiveStreamKind.directRemote);
  }

  Bitrate? _downTarget(DateTime at) {
    final now = bitrateOf(_current);
    // A step up that stalled at once goes back to where it came from, and
    // the next try waits twice as long.
    final lastUp = _lastUp;
    final from = _beforeUp;
    if (lastUp != null && from != null && at.difference(lastUp) <= config.failedUpWindow) {
      _beforeUp = null;
      _probeAfter *= 2;
      if (bitrateOf(from) < now) return from;
    }

    final speed = _fillSpeed(at);
    // At least one rung down; further when the measured speed says so.
    final under = speed == null ? now * 0.75 : math.min(speed * config.headroom, now * 0.75);
    final below = _rungs.where((rung) => rung.calculatedBitRate < now);
    return below.where((rung) => rung.calculatedBitRate <= under).firstOrNull ?? below.lastOrNull;
  }

  /// The speed the stalls filled at: their middle sample.
  double? _fillSpeed(DateTime at) {
    final recent = _fillSpeeds.where((entry) => at.difference(entry.$1) <= config.stallWindow).map((e) => e.$2).toList()
      ..sort();
    if (recent.isEmpty) return null;
    return recent[recent.length ~/ 2].toDouble();
  }

  AdaptiveStep? _maybeUp(NetworkSample sample) {
    if (!steppedDown || _pinned || inGroup) return null;
    final at = sample.at;
    final lastSwitch = _lastSwitch;
    if (lastSwitch != null && at.difference(lastSwitch) < config.upEvery) return null;
    final lastUp = _lastUp;
    if (lastUp != null && at.difference(lastUp) < config.upEvery) return null;
    final healthy = at.difference(_healthySince);
    if (healthy < config.upHealthy || sample.cachedAhead < config.upAhead) return null;

    final ceiling = bitrateOf(_userChoice);
    final now = bitrateOf(_current);
    final above = _rungs.reversed.where((rung) => rung.calculatedBitRate > now && rung.calculatedBitRate < ceiling);

    Bitrate? to;
    final speed = _evidence.isEmpty ? null : _evidence.map((e) => e.$2).reduce(math.max);
    if (speed != null) {
      final affordable = speed / config.upHeadroom;
      if (ceiling <= affordable) {
        to = _userChoice;
      } else {
        to = above.where((rung) => rung.calculatedBitRate <= affordable).lastOrNull;
      }
    }
    // Nothing measured says yes: one rung, after a long healthy spell.
    if (to == null && healthy >= _probeAfter) {
      to = above.firstOrNull ?? _userChoice;
    }
    if (to == null) return null;
    _beforeUp = _current;
    _lastUp = at;
    return StepUp(to);
  }

  void _forgetOld(DateTime at) {
    _stallStarts.removeWhere((start) => at.difference(start) > config.stallWindow);
    _fillSpeeds.removeWhere((entry) => at.difference(entry.$1) > config.stallWindow);
    _evidence.removeWhere((entry) => at.difference(entry.$1) > config.evidenceAge);
  }
}
