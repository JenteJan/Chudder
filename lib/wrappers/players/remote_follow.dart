import 'dart:async';

import 'package:clock/clock.dart' as time;

/// Where a remote device is in its item between its own reports, for the
/// controls here: the last position it reported and when that came - a
/// wall-clock anchor, so a process frozen meanwhile (Android's cached-app
/// freezer) wakes up with the position still right instead of minutes behind
/// - and a one-second ticker that moves the controls on while it plays.
///
/// The Jellyfin cast receiver and another Jellyfin app under remote control
/// both report every second or few; the clock runs on between.
class RemotePositionClock {
  RemotePositionClock(this.onTick);

  /// Each second while running, with where the device is by now.
  final void Function(Duration position) onTick;

  Duration _position = Duration.zero;
  DateTime? _at;
  Timer? _ticker;

  /// The device is at [position] now.
  void set(Duration position) {
    _position = position;
    _at = time.clock.now();
  }

  /// Where the device is by now: where it last was, moved on by the time
  /// since when [playing].
  Duration now({required bool playing}) {
    final at = _at;
    return at == null || !playing ? _position : _position + time.clock.now().difference(at);
  }

  /// Ticks while [running], and stops otherwise.
  void run(bool running) {
    _ticker?.cancel();
    _ticker = null;
    if (!running) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_at == null) return;
      onTick(now(playing: true));
    });
  }

  void stop() => run(false);
}

/// Following a device that moved on to another item by itself - the next in
/// its queue, or a skip on its own remote - so the app shows what really
/// plays there.
///
/// The device keeps reporting the item it left for a moment after a switch
/// from here, and following those reports would drag the app back; an item
/// being followed is not followed again on each report that comes meanwhile,
/// and a follow that failed is tried again only after a while.
class RemoteItemFollower {
  /// How long an item just left is not followed back to.
  static const leftFor = Duration(seconds: 8);

  /// How long a failed follow waits before a report may try again.
  static const retryAfter = Duration(seconds: 10);

  final Map<String, DateTime> _recentlyLeft = {};
  String? _following;
  Timer? _retry;

  /// Whether the queue was changed here since the device was given it.
  bool queueChanged = false;

  /// Whether [itemId] is only what came after [current] in the queue as it was
  /// [sent], and [next] does here now. Any other item was picked there.
  bool isOutdated(String itemId, {required Object? current, required List<String> sent, required Object? next}) {
    if (!queueChanged || itemId == next || current is! String) return false;
    final at = sent.indexOf(current);
    return at >= 0 && at + 1 < sent.length && sent[at + 1] == itemId;
  }

  /// The app now points the device at [next], away from [leaving]: whatever
  /// was being followed is done.
  void pointedAt(Object? leaving, Object? next) {
    // The one being followed too, when something else plays instead.
    for (final left in [leaving, _following]) {
      if (left is String && left != next) _recentlyLeft[left] = time.clock.now();
    }
    _following = null;
    _retry?.cancel();
  }

  /// Whether a report of [itemId] is one to follow: not the one already
  /// being followed, and not one just left.
  bool wants(String itemId) {
    if (_following == itemId) return false;
    final left = _recentlyLeft[itemId];
    return left == null || time.clock.now().difference(left) >= leftFor;
  }

  /// Follows to [itemId] with [follow]. Done, [pointedAt] says so; failed
  /// ([onError]), a later report tries again after [retryAfter].
  void follow(
    String itemId,
    Future<void> Function(String itemId) follow, {
    required void Function(Object error) onError,
    required bool Function() closed,
  }) {
    _following = itemId;
    follow(itemId).catchError(onError).whenComplete(() {
      if (_following != itemId || closed()) return;
      _retry?.cancel();
      _retry = Timer(retryAfter, () {
        if (_following == itemId) _following = null;
      });
    });
  }

  void dispose() => _retry?.cancel();
}
