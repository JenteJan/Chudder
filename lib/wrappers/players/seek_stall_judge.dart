/// What mpv said about itself at one moment after a seek.
class SeekSample {
  const SeekSample({
    required this.at,
    required this.seeking,
    required this.paused,
    required this.position,
    required this.cached,
  });

  /// When it was asked, from any fixed starting point.
  final Duration at;

  /// mpv's `seeking`: the seek has not landed on a picture yet.
  final bool seeking;

  /// mpv's `pause`: held by the viewer, not waiting on anything.
  final bool paused;

  /// mpv's `time-pos`, null while it has none.
  final Duration? position;

  /// mpv's `demuxer-cache-duration`: how much of the film is read ahead of
  /// the position, in hand to decode.
  final Duration cached;
}

enum SeekStallVerdict {
  /// Still on its way, or waiting on the network: nothing to do yet.
  wait,

  /// Playing on from the seek, or held where it landed: stop watching.
  settled,

  /// Stuck with the film in hand: the decoder holds its pictures and gives no
  /// more. Re-open it at the position.
  stalled,
}

/// Tells a seek that is taking its time from one that never will.
///
/// On a television a few quick seeks back left the hardware decoder holding
/// every picture it had made with none coming out. The player sat on its
/// loading circle with seconds of film read ahead, pause and play did nothing,
/// and only leaving the player got out of it. A slow network looks alike from
/// the outside but has nothing read ahead; a stalled decoder has plenty.
///
/// Fed what mpv says about once a second from the seek on. Stalled is still
/// seeking [patience] long with at least [inHand] read ahead, or landed,
/// playing and not moving for as long with as much read ahead. Settled is
/// landed and either moving, or paused there.
class SeekStallJudge {
  SeekStallJudge({this.patience = const Duration(seconds: 6), this.inHand = const Duration(seconds: 2)});

  final Duration patience;
  final Duration inHand;

  Duration? _stuckSince;
  Duration? _stuckAt;

  SeekStallVerdict observe(SeekSample sample) {
    final enough = sample.cached >= inHand;
    if (sample.seeking) {
      // Waiting on the network is not stuck: the clock only runs while the
      // film is in hand.
      if (!enough) {
        _stuckSince = null;
        return SeekStallVerdict.wait;
      }
      _stuckSince ??= sample.at;
      _stuckAt = null;
      return sample.at - _stuckSince! >= patience ? SeekStallVerdict.stalled : SeekStallVerdict.wait;
    }
    // Landed, and held there by the viewer: nothing more to see.
    if (sample.paused) return SeekStallVerdict.settled;
    final position = sample.position;
    if (position == null) {
      _stuckSince = null;
      return SeekStallVerdict.wait;
    }
    final last = _stuckAt;
    if (last != null && (position - last).abs() >= const Duration(milliseconds: 500)) {
      return SeekStallVerdict.settled;
    }
    if (last == null || !enough) {
      _stuckAt = position;
      _stuckSince = enough ? sample.at : null;
      return SeekStallVerdict.wait;
    }
    _stuckSince ??= sample.at;
    return sample.at - _stuckSince! >= patience ? SeekStallVerdict.stalled : SeekStallVerdict.wait;
  }
}
