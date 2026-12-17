import 'package:logging/logging.dart';

final _log = Logger('Playback');

/// A frame rate asked of the screen for the whole player session, not for
/// each file: the television's display mode (a black moment of a second or
/// two each time it changes) and a phone's layer hint.
///
/// [want] with the rate held already does nothing; another rate is asked for
/// once. Nothing between items lets go - the stop between one episode and
/// the next, a SyncPlay load, the player set up again: each used to put the
/// screen back to its own rate and the next file straight back to the
/// film's, the TV dropping out of 24 Hz and back for nothing. Only the end of
/// the session ([release]: the player closed for good, not minimized) gives
/// the screen its own rate back, at once.
///
/// Leaving the app ([leftApp]: home, another app) gives the screen back at
/// once too, so the launcher never comes up in the film's rate; a rate still
/// wanted then (the player left open behind the launcher, or a file that
/// reported its rate while away) is asked for again by [backInApp].
class FrameRateRequest {
  FrameRateRequest({
    required this.name,
    required Future<void> Function(double fps) apply,
    required Future<void> Function() clear,
  }) : _apply = apply,
       _clear = clear;

  /// What is asked for, for the log.
  final String name;
  final Future<void> Function(double fps) _apply;
  final Future<void> Function() _clear;

  double? _held;

  /// Whether the app is out of sight (see [leftApp]).
  bool _away = false;

  /// The rate to ask for again when the app is back.
  double? _parked;

  /// The rate asked of the screen, none when it has its own.
  double? get held => _held;

  /// The rate asked for again when the app is back, if any.
  double? get parked => _parked;

  /// The screen at [fps] (above 0), unless it is there already. With the app
  /// away, only noted for when it is back.
  Future<void> want(double fps) async {
    if (fps <= 0) return;
    if (_away) {
      if (_parked != fps) _log.info('$name: ${_fps(fps)} fps asked for when the app is back');
      _parked = fps;
      return;
    }
    final was = _held;
    if (was == fps) return;
    _held = fps;
    _log.info('$name: ${_fps(fps)} fps asked for (was ${was == null ? 'the screen\'s own' : '${_fps(was)} fps'})');
    try {
      await _apply(fps);
    } catch (error) {
      _log.warning('$name: ${_fps(fps)} fps not asked for: $error');
    }
  }

  /// The session over: the screen gets its own rate back now, and nothing
  /// is asked for again when the app is back.
  Future<void> release() async {
    _parked = null;
    await _giveBack('let go');
  }

  /// The app out of sight: the screen gets its own rate back now, and the
  /// rate held is asked for again by [backInApp] unless the session ends
  /// first.
  Future<void> leftApp() async {
    if (_away) return;
    _away = true;
    _parked = _held;
    await _giveBack('given back while the app is away');
  }

  /// The app in sight again: a rate still wanted is asked for.
  Future<void> backInApp() async {
    if (!_away) return;
    _away = false;
    final parked = _parked;
    _parked = null;
    if (parked != null) await want(parked);
  }

  Future<void> _giveBack(String why) async {
    final was = _held;
    if (was == null) return;
    _held = null;
    _log.info('$name: ${_fps(was)} fps $why, the screen at its own rate');
    try {
      await _clear();
    } catch (error) {
      _log.warning('$name: not let go: $error');
    }
  }

  static String _fps(double fps) => fps.toStringAsFixed(3);
}
