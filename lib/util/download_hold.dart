import 'package:chudder/util/adaptive_quality.dart' show NetworkSample;

/// Whether the app's own downloads wait for the film that plays, judged by how
/// much of the film is in hand, one [NetworkSample] a second.
///
/// On a line with room for both, nothing is held: the film's store fills in
/// spite of them. Held once it runs short, let go once it is well filled, and
/// so on: the film gets what it needs and the downloads the rest.
class DownloadHold {
    /// Less than this in hand is short.
  static const short = Duration(seconds: 15);

  /// Short for this long, and not filling up.
  static const patience = Duration(seconds: 5);

  /// What it has to have in hand before the downloads go on.
  static const plenty = Duration(seconds: 45);

  /// A film with little in hand that no longer grows has its store full: a
  /// high bitrate fits no more seconds in it.
  static const full = Duration(seconds: 20);

  bool held = false;

  DateTime? _shortSince;
  Duration _aheadThen = Duration.zero;

  /// While held: about what there is in hand, and since when.
  Duration _level = Duration.zero;
  DateTime? _levelSince;

  /// Takes in [sample]; whether the downloads have to wait now.
  bool observe(NetworkSample sample) {
    // Paused, it only fills up; on its way to a new place it is always empty.
    if (sample.seeking) {
      _shortSince = null;
      return held;
    }
    return held = held ? !_filled(sample) : _runsShort(sample);
  }

  bool _runsShort(NetworkSample sample) {
    if (sample.paused || (!sample.stalled && sample.cachedAhead >= short)) {
      _shortSince = null;
      return false;
    }
    final since = _shortSince;
    if (since == null) {
      _shortSince = sample.at;
      _aheadThen = sample.cachedAhead;
      return false;
    }
    if (sample.at.difference(since) < patience) return false;
    // Judged over each stretch by itself: one that stays level is full.
    final fell = sample.stalled || sample.cachedAhead < _aheadThen - const Duration(seconds: 1);
    _shortSince = sample.at;
    _aheadThen = sample.cachedAhead;
    if (fell) {
      _shortSince = null;
      _levelSince = null;
    }
    return fell;
  }

  bool _filled(NetworkSample sample) {
    if (sample.cachedAhead >= plenty) return true;
    final since = _levelSince;
    if (since == null || sample.stalled || (sample.cachedAhead - _level).abs() > const Duration(seconds: 1)) {
      _levelSince = sample.at;
      _level = sample.cachedAhead;
      return false;
    }
    // Next to nothing in hand is not a full store but a line too slow for the
    // film by itself.
    return sample.cachedAhead > const Duration(seconds: 4) && sample.at.difference(since) >= full;
  }
}
