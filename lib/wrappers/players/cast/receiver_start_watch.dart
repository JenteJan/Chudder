import 'dart:async';

import 'package:clock/clock.dart' as time;

/// Asks a receiver that fetches the film itself for an item again until it
/// starts. Asked while its server is away for a moment it says that it heard,
/// fails, and never says another word, not even once the server is back.
///
/// Where this app gets to the server too, that decides when to ask again. A
/// receiver that is merely slow is left alone for long: asked twice, it loads
/// the item twice.
///
/// Time counts only while the app is awake; after a sleep the receiver may have
/// a word to say first.
class ReceiverStartWatch {
  ReceiverStartWatch({required this.ask, required this.giveUp, required this.serverAnswers, required this.linkDown});

  /// Sends the item once more; false when that is not due from here.
  final bool Function() ask;
  final void Function() giveUp;

  /// Whether this app gets an answer from the server; null when it cannot say.
  final Future<bool>? Function() serverAnswers;
  final bool Function() linkDown;

  /// How long a receiver may stay silent with the server there all the time.
  Duration deadline = const Duration(seconds: 50);

  /// And in all, with a server that comes and goes or cannot be seen from here.
  static const limit = Duration(minutes: 4);

  static const _unseen = [Duration(seconds: 8), Duration(seconds: 15), Duration(seconds: 25), Duration(seconds: 30)];
  static const _returned = [Duration(seconds: 15), Duration(seconds: 25), Duration(seconds: 30)];

  Timer? _timer;
  int _run = 0;
  bool _looking = false;
  late DateTime _last;
  Duration _total = Duration.zero;
  Duration _sinceAsked = Duration.zero;
  int _asks = 0;

  /// The server has answered this app at some time: when it does not, it is away.
  bool _reached = false;
  bool _wasAway = false;

  /// Nothing was asked since the server was away.
  bool _owed = false;

  bool get isActive => _timer != null;
  bool get reached => _reached;

  /// The server was away since the item was sent, or that cannot be seen here.
  bool get mayBeAway => isActive && (_wasAway || !_reached);

  /// The item was sent; or is to be, once the server is there, when not [sent].
  /// Without [afresh] the time spent on it before counts too.
  void begin({bool sent = true, bool afresh = true}) {
    stop();
    if (afresh) _total = Duration.zero;
    _sinceAsked = Duration.zero;
    _asks = 0;
    _wasAway = _owed = !sent;
    _last = time.clock.now();
    final step = deadline ~/ 10;
    _timer = Timer.periodic(step < const Duration(seconds: 3) ? step : const Duration(seconds: 3), (_) => _tick());
    unawaited(_look());
  }

  /// The item went out once more, by whatever way.
  void sent() => _sinceAsked = Duration.zero;

  /// It starts, or is no longer wanted.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _run++;
    _looking = false;
  }

  void _tick() {
    final now = time.clock.now();
    final passed = now.difference(_last);
    _last = now;
    if (passed > const Duration(seconds: 9)) return;
    _total += passed;
    _sinceAsked += passed;
    if (!_looking) unawaited(_look());
  }

  Future<void> _look() async {
    final run = _run;
    _looking = true;
    final asked = serverAnswers();
    final answers = asked == null || await asked;
    if (run != _run) return;
    _looking = false;
    _reached |= answers;
    final away = !answers && _reached;
    if (away) _wasAway = _owed = true;
    if (_total >= (answers && !_wasAway ? deadline : limit)) {
      stop();
      return giveUp();
    }
    final wait = switch (null) {
      _ when away => const Duration(seconds: 30),
      _ when answers && _owed => const Duration(seconds: 2),
      _ when answers && !_wasAway => const Duration(seconds: 20),
      _ => (answers ? _returned : _unseen)[_asks.clamp(0, answers ? _returned.length - 1 : _unseen.length - 1)],
    };
    if (_sinceAsked < wait || linkDown() || !ask()) return;
    if (!away) {
      if (!_owed) _asks++;
      _owed = false;
    }
    _sinceAsked = Duration.zero;
  }
}
