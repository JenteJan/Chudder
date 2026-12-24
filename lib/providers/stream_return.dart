import 'dart:async';

import 'package:logging/logging.dart';

final _log = Logger('Playback');

/// How one try at getting a broken-off film back went.
enum ReturnTry {
  /// It is loading again.
  back,

  /// The server does not answer yet.
  notYet,

  /// Not wanted now (paused by the person): asked again without counting.
  held,

  /// Something else plays, or nothing: no concern of this break any more.
  over,
}

/// Brings a film back after its connection broke (see
/// PlaybackFailure.brokeOff): the server is asked for it again until it
/// answers, for as long as a server takes to restart or update.
///
/// Counted in tries and not in time: a computer that slept through the night
/// has all of them left when it wakes.
class StreamReturn {
  StreamReturn({required this.attempt, required this.onGivenUp});

  final Future<ReturnTry> Function() attempt;

  /// Every try is spent.
  final void Function() onGivenUp;

  /// Ten minutes and some, and quick at first: most breaks are a blip.
  static const maxTries = 125;

  static Duration waitAfter(int tries) => switch (tries) {
    1 => const Duration(seconds: 1),
    2 => const Duration(seconds: 2),
    3 => const Duration(seconds: 3),
    _ => const Duration(seconds: 5),
  };

  /// How often the same place may break before it is taken for where the file
  /// really ends: one shorter than it says it is.
  static const _endsAfter = 2;
  static const _samePlace = Duration(seconds: 3);

  bool _running = false;
  String? _itemId;
  Duration? _brokeAt;
  int _cleanEnds = 0;

  /// Tries spent on the break at [_brokeAt]: a return that breaks there again
  /// got nowhere, and goes on counting.
  int _tries = 0;

  /// It broke again while a try was still under way.
  bool _again = false;

  bool get running => _running;

  /// Notes a break of [itemId] at [position]. False when the film has now
  /// come to a [cleanEnd] there after being brought back for one already:
  /// that is where the file stops. A stream that would not open, or that the
  /// network cut off again, says nothing about the file.
  bool isBreak(String itemId, Duration position, {required bool cleanEnd}) {
    final before = _brokeAt;
    final same = itemId == _itemId && before != null && (position - before).abs() < _samePlace;
    if (same) {
      _tries++;
    } else {
      _tries = 0;
      _cleanEnds = 0;
    }
    if (cleanEnd) _cleanEnds++;
    _itemId = itemId;
    _brokeAt = position;
    return _cleanEnds <= _endsAfter;
  }

  Future<void> start() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      if (_tries > 0) await Future<void>.delayed(waitAfter(_tries));
      while (_tries < maxTries) {
        _again = false;
        final ReturnTry went;
        try {
          went = await attempt();
        } catch (error) {
          _log.warning('film broken off: try ${_tries + 1} failed', error);
          await Future<void>.delayed(waitAfter(++_tries));
          continue;
        }
        switch (went) {
          case ReturnTry.back when _again:
            await Future<void>.delayed(waitAfter(_tries));
          case ReturnTry.back:
            _log.info('film broken off: loading again after $_tries failed tries');
            return;
          case ReturnTry.over:
            _log.info('film broken off: something else happened to it');
            return;
          case ReturnTry.held:
            await Future<void>.delayed(const Duration(milliseconds: 500));
          case ReturnTry.notYet:
            await Future<void>.delayed(waitAfter(++_tries));
        }
      }
      _brokeAt = null;
      _log.warning('film broken off: the server never came back');
      onGivenUp();
    } finally {
      _running = false;
    }
  }
}
