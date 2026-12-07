import 'dart:async';

/// How precisely a seek lands.
enum SeekPrecision {
  /// On the very frame asked for: mpv decodes from the keyframe before it up
  /// to the target, which on a long-GOP file is seconds of decoding on a
  /// weak box.
  exact,

  /// On the nearest keyframe: a picture as soon as one frame is decoded.
  keyframe,
}

/// Paces a run of seeks that come quickly one after the other - a skip
/// button pressed again and again, a remote's fast-forward held down - so
/// the picture keeps up with them.
///
/// Sent to mpv one by one as they came, every seek threw away the one before
/// it half done: an exact seek on a 10 s GOP decodes up to ten seconds of
/// film before it shows anything, and the next press came long before that,
/// so nothing at all was shown until the pressing stopped - then one more
/// full exact seek. Here:
///
/// - The first seek of a run is exact, at once: a single press lands where
///   it says.
/// - A seek asked for while one is on its way waits for it; only the newest
///   is kept, and it goes as a keyframe seek, which shows a picture near the
///   target straight away. An exact seek still decoding is given up for it.
/// - Once nothing has been asked for [quiet], one exact seek to the last
///   target ends the run, unless that is where an exact seek already went.
///
/// [target] is where the run is heading, for the next relative step to be
/// counted from: the position after a keyframe seek is the keyframe's.
class ScrubSeeker {
  ScrubSeeker({
    required this.send,
    required this.landed,
    this.quiet = const Duration(milliseconds: 300),
    this.landTimeout = const Duration(seconds: 4),
  });

  /// Sends one seek to the player.
  final Future<void> Function(Duration target, SeekPrecision precision) send;

  /// Completes once the player has landed the seek last sent: [abandoned]
  /// turns true when the wait is no longer wanted, and it may return then.
  final Future<void> Function(
    Duration target,
    SeekPrecision precision,
    bool Function() abandoned,
  )
  landed;

  /// How long without a new seek ends a run.
  final Duration quiet;

  /// The most a seek is waited for before the next one goes anyway.
  final Duration landTimeout;

  Duration? _wanted;
  bool _pending = false;
  bool _firstOfRun = false;
  bool _quietCame = false;
  bool _busy = false;
  SeekPrecision? _inFlight;
  Duration? _exactAt;
  Timer? _quietTimer;
  int _generation = 0;
  Completer<void>? _interrupt;

  /// Where the run of seeks is heading, while one is going on.
  Duration? get target => _wanted;

  /// Whether a run of seeks is going on.
  bool get active => _wanted != null;

  /// Seeks to [position] as part of a run.
  void scrub(Duration position) {
    _firstOfRun = _wanted == null;
    _wanted = position;
    _pending = true;
    _quietCame = false;
    _quietTimer?.cancel();
    _quietTimer = Timer(quiet, _onQuiet);
    // An exact seek still decoding its way to an older target is given up:
    // the keyframe seek to the newer one shows a picture far sooner.
    final interrupt = _interrupt;
    if (_busy &&
        _inFlight == SeekPrecision.exact &&
        interrupt != null &&
        !interrupt.isCompleted) {
      interrupt.complete();
    }
    _pump();
  }

  /// Ends the run without another seek: an ordinary seek, a new file.
  void cancel() {
    _generation++;
    _quietTimer?.cancel();
    _quietTimer = null;
    _wanted = null;
    _pending = false;
    _quietCame = false;
    _exactAt = null;
    if (!(_interrupt?.isCompleted ?? true)) _interrupt!.complete();
  }

  void dispose() => cancel();

  void _onQuiet() {
    _quietCame = true;
    _pump();
  }

  Future<void> _pump() async {
    if (_busy) return;
    final generation = _generation;
    _busy = true;
    try {
      while (generation == _generation) {
        final target = _wanted;
        if (target == null) break;
        final SeekPrecision precision;
        if (_pending) {
          precision = _firstOfRun
              ? SeekPrecision.exact
              : SeekPrecision.keyframe;
        } else if (_quietCame && _exactAt != target) {
          precision = SeekPrecision.exact;
        } else {
          break;
        }
        _pending = false;
        _firstOfRun = false;
        _inFlight = precision;
        final interrupt = _interrupt = Completer<void>();
        await send(target, precision);
        if (generation != _generation) break;
        await Future.any([
          landed(
            target,
            precision,
            () => interrupt.isCompleted || generation != _generation,
          ),
          interrupt.future,
        ]).timeout(landTimeout, onTimeout: () {});
        if (!interrupt.isCompleted) interrupt.complete();
        _exactAt = precision == SeekPrecision.exact ? target : null;
      }
      // Run over: the last target was sought exactly and nothing came since.
      if (generation == _generation &&
          _quietCame &&
          !_pending &&
          _exactAt == _wanted) {
        _wanted = null;
        _exactAt = null;
        _quietCame = false;
      }
    } finally {
      _busy = false;
      _inFlight = null;
      // Cancelled on the way and a new run begun meanwhile: it could not
      // start while this one was still waiting.
      if (generation != _generation && _wanted != null) unawaited(_pump());
    }
  }
}
