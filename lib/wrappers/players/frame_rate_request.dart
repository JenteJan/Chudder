import 'dart:async';

import 'package:logging/logging.dart';

final _log = Logger('Playback');

/// A frame rate asked of the screen for as long as the player is open, not
/// for each file: the television's display mode (a black moment of a second
/// or two each time it changes) and a phone's layer hint.
///
/// [want] with the rate held already does nothing; another rate is asked
/// for once. [release] lets go only after [grace], and a [want] in that time
/// takes the request over as it is: the stop between one episode and the
/// next, or the player set up again for the next item, used to put the
/// screen back to its own rate and the next file straight back to the
/// film's - the TV dropping out of 24 Hz and back for nothing. Only once
/// nothing has asked for [grace] does the screen get its own rate back.
class FrameRateRequest {
  FrameRateRequest({
    required this.name,
    required Future<void> Function(double fps) apply,
    required Future<void> Function() clear,
    this.grace = defaultGrace,
  }) : _apply = apply,
       _clear = clear;

  /// Long enough for the next item to open and show its rate (nine in ten
  /// loads on the television played within two seconds), short enough that
  /// the menus are back at the screen's own rate soon after the player
  /// closes.
  static const defaultGrace = Duration(seconds: 5);

  /// What is asked for, for the log.
  final String name;
  final Duration grace;
  final Future<void> Function(double fps) _apply;
  final Future<void> Function() _clear;

  double? _held;
  Timer? _release;

  /// The rate asked for, none when the screen has its own.
  double? get held => _held;

  /// Whether a [release] is waiting out its grace.
  bool get releasing => _release?.isActive ?? false;

  /// The screen at [fps] (above 0), unless it is there already.
  Future<void> want(double fps) async {
    if (fps <= 0) return;
    final wasReleasing = releasing;
    _release?.cancel();
    _release = null;
    final was = _held;
    if (was == fps) {
      if (wasReleasing) _log.info('$name: ${_fps(fps)} fps kept for what plays next');
      return;
    }
    _held = fps;
    _log.info('$name: ${_fps(fps)} fps asked for (was ${was == null ? 'the screen\'s own' : '${_fps(was)} fps'})');
    try {
      await _apply(fps);
    } catch (error) {
      _log.warning('$name: ${_fps(fps)} fps not asked for: $error');
    }
  }

  /// Gives the screen its own rate back after [grace], unless something
  /// [want]s a rate before then.
  void release() {
    if (_held == null || releasing) return;
    _log.info('$name: let go in ${grace.inSeconds}s unless something plays');
    _release = Timer(grace, () => unawaited(_releaseNow()));
  }

  Future<void> _releaseNow() async {
    _release = null;
    final was = _held;
    if (was == null) return;
    _held = null;
    _log.info('$name: ${_fps(was)} fps let go, the screen at its own rate');
    try {
      await _clear();
    } catch (error) {
      _log.warning('$name: not let go: $error');
    }
  }

  static String _fps(double fps) => fps.toStringAsFixed(3);
}
