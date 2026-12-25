import 'dart:async';

import 'package:clock/clock.dart' as time;

/// A timer that counts only while the app is awake. An ordinary one that ran
/// out while the phone slept goes off the moment it wakes, before anything the
/// device said meanwhile is read, and blames the device.
class AwakeTimer {
  /// Calls [onDone] after [limit], or later: not as long as [unless] holds.
  AwakeTimer(this.limit, this.onDone, {this.unless}) {
    final step = limit ~/ 20;
    _timer = Timer.periodic(step > _second ? _second : step, _tick);
  }

  static const _second = Duration(seconds: 1);

  final Duration limit;
  final void Function() onDone;
  final bool Function()? unless;
  late final Timer _timer;
  Duration _awake = Duration.zero;
  DateTime _last = time.clock.now();

  bool get isActive => _timer.isActive;

  void cancel() => _timer.cancel();

  void _tick(Timer timer) {
    final now = time.clock.now();
    final passed = now.difference(_last);
    _last = now;
    _awake += passed > _second * 3 ? _second : passed;
    if (_awake < limit || (unless?.call() ?? false)) return;
    timer.cancel();
    onDone();
  }
}

/// Tells a picture that stands still while the device says it plays, from one
/// position after another.
class StandstillWatch {
  StandstillWatch(this.limit);

  Duration limit;
  Duration? _furthest;
  DateTime? _since;
  DateTime? _heard;

  void reset() => _furthest = null;

  /// Whether nothing has moved for [limit], the device now being [at]. After a
  /// silence it counts afresh: then it was this app that stood still.
  bool stands(Duration at) {
    final now = time.clock.now();
    final heard = _heard;
    final furthest = _furthest;
    _heard = now;
    if (furthest == null ||
        heard == null ||
        now.difference(heard) > const Duration(seconds: 3) ||
        // A sender that counts on by itself between two answers goes a little
        // ahead and back again: neither is the picture moving.
        at >= furthest + const Duration(seconds: 1) ||
        at < furthest - const Duration(seconds: 8)) {
      _furthest = at;
      _since = now;
      return false;
    }
    return now.difference(_since!) >= limit;
  }
}

/// Since when a television has stood still, paused or done, by the clock on
/// the wall: a phone that sleeps through the pause has no timers.
///
/// After a pause as long as [covers] the television may have put its
/// screensaver over the receiver. Resumed, there is only the sound, with
/// nothing in what the device says to show it, and no other stream gets a
/// picture either: only a receiver started anew has one.
class LongStill {
  static const covers = Duration(minutes: 5);

  DateTime? _since;

  /// When the device was last heard, and the silence before that: what comes
  /// first after it can be from before it.
  DateTime? _heardAt;
  ({DateTime from, DateTime to})? _silence;

  bool get mayBeCovered => switch (_since) {
    final since? => time.clock.now().difference(since) >= covers,
    null => false,
  };

  /// The device was heard, of whatever.
  void heard() {
    final now = time.clock.now();
    if (_heardAt case final last? when now.difference(last) > const Duration(seconds: 3)) {
      _silence = (from: last, to: now);
    }
    _heardAt = now;
  }

  /// How long nothing was heard before what comes in now; zero when that was
  /// a moment ago.
  Duration get unheard => switch (_silence) {
    final silence? when time.clock.now().difference(silence.to) < const Duration(seconds: 3) =>
      silence.to.difference(silence.from),
    _ => Duration.zero,
  };

  /// The film's place as last told of while it was on, and as it was before
  /// the silence.
  ({Duration place, DateTime at, bool playing})? _told;
  ({Duration place, DateTime at, bool playing})? _toldBefore;

  ({Duration place, DateTime at, bool playing})? get told => _told;

  /// The device told that the film is at [place], or was sent there.
  void placed(Duration place, {required bool playing}) {
    final silence = _silence;
    if (_told case final told? when silence != null && !told.at.isAfter(silence.from)) _toldBefore = told;
    _told = (place: place, at: time.clock.now(), playing: playing);
  }

  /// This phone had the device do something else: what was told before that
  /// says nothing about it.
  void commanded() => _told = _toldBefore = null;

  ({Duration place, DateTime at, bool playing})? get _beforeSilence => switch ((_told, _silence)) {
    (final told?, final silence?) when !told.at.isAfter(silence.from) => told,
    _ => _toldBefore,
  };

  /// Whether a film of [total] that is not on any more can have come to its
  /// end in the silence. What came in after that says where it was, and then
  /// nothing is added.
  bool canHaveEnded(Duration total) {
    final told = _told;
    final silence = _silence;
    if (told == null || silence == null || told.at.isAfter(silence.from) || total <= Duration.zero) return false;
    if (unheard <= const Duration(seconds: 15)) return false;
    return told.place + silence.to.difference(told.at) >= total - const Duration(seconds: 30);
  }

  /// Whether a film of [total] that is over was so long before the silence
  /// ended: nobody is there for the next one.
  bool longOver(Duration total) {
    final silence = _silence;
    if (silence == null || total <= Duration.zero) return false;
    if (time.clock.now().difference(silence.to) > const Duration(minutes: 1)) return false;
    final told = _beforeSilence;
    // Paused then, it may have been resumed only just now.
    if (told == null || !told.playing) return false;
    return endedLongAgo(told.place, total, silence.to.difference(told.at));
  }

  /// What broke off meanwhile is not started again: it would come on at a
  /// television nobody watches any more. A film that was paused may still be
  /// waited for a good while longer.
  bool get silentForLong => unheard >= ((_beforeSilence?.playing ?? false) ? tooLong : tooLongPaused);
  static const tooLong = Duration(minutes: 30);
  static const tooLongPaused = Duration(hours: 2);

  /// The same for a film that was at [place], [since] ago.
  static bool endedLongAgo(Duration place, Duration total, Duration since) =>
      place + since > total + const Duration(minutes: 10);

  void moves() => _since = null;

  /// Nothing plays from now on.
  void stops() => _since ??= time.clock.now();

  /// The device says it is paused. Paused with its own remote while this phone
  /// slept, that can have been any moment since.
  void pauses() {
    _since ??= time.clock.now().subtract(unheard);
  }
}
