/// The least that has to be left of a film for its end to be no end. A
/// file's stated length can be a few seconds off, and a break this close to
/// the end costs nobody anything.
const _leastMissing = Duration(seconds: 10);

/// Whether a player that says the file has ended was cut off instead.
///
/// mpv does not tell the two apart. A server that goes away is tried again a
/// few times within a second or so (curl) or seven (FFmpeg), and then what
/// was read ahead is played out and the file is "at its end": an hour early,
/// for a server that restarted. An HLS stream does the same, every segment
/// left skipped at once.
bool endedEarly({required Duration position, required Duration duration, Duration leastMissing = _leastMissing}) =>
    duration > Duration.zero && duration - position > leastMissing;

/// Where the player was sent, until it gets there.
///
/// A seek to a part of the film that cannot be fetched puts mpv at the very
/// end of the file. Believed, that was told to the server, which marked the
/// film watched and forgot the place.
class HeadedFor {
  static const _near = Duration(seconds: 15);

  /// How far it has to play on from where it landed to be there.
  static const _settled = Duration(milliseconds: 300);

  Duration? _place;
  Duration? _from;
  Duration? _last;

  /// Where it landed, and the last heard since, while that is not certain.
  Duration? _landed;
  Duration? _heard;

  /// Where it was sent, or null once it is there.
  Duration? get place => _place;

  set place(Duration? value) {
    _place = value;
    _from = _last;
    _landed = null;
  }

  /// A new file is opened: nothing said of the last one counts.
  void open(Duration? start) {
    _last = null;
    place = start;
  }

  /// Whether [position], reported by the player of a film of [duration], is
  /// to be believed.
  bool takes(Duration position, Duration duration) {
    final atEnd = duration > Duration.zero && !endedEarly(position: position, duration: duration);
    final before = _last ?? _place;
    final jumped = before != null && position - before > _near;
    final sentThere = _place != null && (position - _place!).abs() < _near;
    final arrived = _arrives(position);
    // The end is played up to or asked for, never come upon.
    if (atEnd && jumped && !sentThere && !(arrived && position < duration)) return false;
    _last = position;
    if (arrived) _place = null;
    return true;
  }

  /// Whether [position] shows it plays on from where it landed. The place
  /// said back is no picture from there, and a word from about where it was
  /// sent away from is only late.
  bool _arrives(Duration position) {
    final place = _place, from = _from;
    if (place == null) return true;
    if ((position - place).abs() <= const Duration(milliseconds: 1)) return false;
    if (from != null) {
      final apart = (place - from).abs();
      final late = apart < const Duration(seconds: 4) ? apart ~/ 2 : const Duration(seconds: 2);
      if ((position - from).abs() < late) {
        _landed = null;
        return false;
      }
    }
    final landed = _landed, heard = _heard;
    _heard = position;
    if (landed == null || heard == null || position < heard || position - heard > const Duration(seconds: 2)) {
      _landed = position;
      return false;
    }
    return position - landed >= _settled;
  }
}

/// What mpv said about its connection at one moment.
class DeadStreamSample {
  const DeadStreamSample({required this.waiting, required this.bytesPerSecond, required this.ahead});

  /// Stopped for want of film to play: `paused-for-cache`, or a seek that
  /// has not landed.
  final bool waiting;

  /// `cache-speed`. It stands still at its last value, whatever that was,
  /// while a read waits on a dead connection; a slow one moves it.
  final int bytesPerSecond;

  /// `demuxer-cache-duration`.
  final Duration ahead;
}

/// Tells a connection that is dead without saying so - the network changed
/// under it, the server's machine went to sleep - from one that is slow:
/// the player waits, and for [patience] on end not one byte came in.
class DeadStreamJudge {
  DeadStreamJudge({required this.patience, this.silentFor = Duration.zero});

  /// Long for a conversion, which the server may be a while in starting.
  final Duration patience;

  /// How long nothing had come in when the film ran out: a connection that
  /// died under a full buffer has used up its patience by then.
  final Duration silentFor;

  /// The least that is waited for all that, for one just coming back.
  static const _least = Duration(seconds: 3);

  var _heard = false;

  Duration? _silentSince;
  DeadStreamSample? _before;

  /// Whether the connection is to be taken for dead, by [sample] at [at],
  /// from any fixed starting point.
  bool observe(Duration at, DeadStreamSample sample) {
    final before = _before;
    _before = sample;
    final silent =
        sample.waiting &&
        before != null &&
        sample.bytesPerSecond == before.bytesPerSecond &&
        sample.ahead == before.ahead;
    if (!silent) {
      _heard =
          _heard || before != null && (sample.bytesPerSecond != before.bytesPerSecond || sample.ahead > before.ahead);
      _silentSince = null;
      return false;
    }
    final since = _silentSince ??= at;
    final left = _heard ? patience : patience - silentFor;
    return at - since >= (left < _least ? _least : left);
  }
}
