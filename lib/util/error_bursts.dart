import 'dart:async';

/// Lets the first of an error through and counts its repeats.
///
/// An error raised on every frame - a widget that fails each time a window
/// being resized builds it again - went into the crash log in full each time:
/// its message and stack trace turned into text, the log's list copied, the
/// diagnostic log written and the file saved again, every frame for as long as
/// it lasted. The first of a kind is logged as before; the same one again
/// within [window] is only counted, and the count is reported once the window
/// is over - every [window] while it keeps coming, so a storm still shows in
/// the log, as one line per window instead of one per frame.
class ErrorBursts {
  ErrorBursts({
    required this.onRepeats,
    this.window = const Duration(seconds: 5),
    this.maxTracked = 64,
  });

  /// Told, at the end of a window, how often [message] came again in it.
  final void Function(String message, int repeats) onRepeats;

  final Duration window;

  /// Kinds of error followed at once, at most; one more than that is let
  /// through without being followed.
  final int maxTracked;

  final Map<String, _Burst> _bursts = {};

  /// Whether an error of [signature] is to be logged: the first of its kind
  /// in a window is, a repeat is counted instead. [message] is what the
  /// count is reported under.
  bool admit(String signature, String message) {
    final burst = _bursts[signature];
    if (burst != null) {
      burst.repeats++;
      return false;
    }
    if (_bursts.length >= maxTracked) return true;
    _bursts[signature] = _Burst(message)
      ..timer = Timer(window, () => _close(signature));
    return true;
  }

  void _close(String signature) {
    final burst = _bursts[signature];
    if (burst == null) return;
    if (burst.repeats == 0) {
      // Quiet for a whole window: the next one is news again.
      _bursts.remove(signature);
      return;
    }
    final repeats = burst.repeats;
    burst.repeats = 0;
    // Still coming: counted on through another window rather than let
    // through in full again.
    burst.timer = Timer(window, () => _close(signature));
    onRepeats(burst.message, repeats);
  }

  /// What makes two errors the same: the kind of error, its first line with
  /// object ids taken out (a render box's "#1a2b3" is a new one on every
  /// frame), and the top of its stack.
  static String signatureOf(
    Object exception,
    StackTrace? stack, {
    String? description,
  }) {
    final text = description ?? exception.toString();
    final newline = text.indexOf('\n');
    final firstLine = (newline < 0 ? text : text.substring(0, newline))
        .replaceAll(_objectIds, '#');
    return '${exception.runtimeType}|$firstLine|${_topFrames(stack)}';
  }

  static final RegExp _objectIds = RegExp(r'#[0-9a-f]{5}\b');

  static String _topFrames(StackTrace? stack, [int frames = 4]) {
    if (stack == null) return '';
    final text = stack.toString();
    var end = 0;
    for (var i = 0; i < frames; i++) {
      final next = text.indexOf('\n', end + 1);
      if (next < 0) return text;
      end = next;
    }
    return text.substring(0, end);
  }

  void dispose() {
    for (final burst in _bursts.values) {
      burst.timer?.cancel();
    }
    _bursts.clear();
  }
}

class _Burst {
  _Burst(this.message);

  final String message;
  int repeats = 0;
  Timer? timer;
}
