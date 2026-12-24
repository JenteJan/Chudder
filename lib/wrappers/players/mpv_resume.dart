import 'dart:async';

/// Starts a film gone on with on the keyframe before the place it was left.
///
/// mpv starts a file on the exact place asked for: it decodes everything from
/// the keyframe before it, without showing it. Keyframes are up to ten
/// seconds apart in most files, and that was most of the wait for the first
/// picture (measured on a PC through this player: 4K HEVC, 4 s past a
/// keyframe, 654 ms against 288 on the keyframe itself).
///
/// Going on a moment earlier is no loss, going on half a minute earlier is:
/// where the keyframe is more than [reach] back, one exact seek goes to the
/// place as soon as the film has started. That is the slow way: a picture is
/// up sooner, but the place itself comes later than with an exact start (on a
/// Mac, 10 s past a keyframe: 7 s against 5).
///
/// `hr-seek` says how both the start and a plain seek land, so it is off only
/// until the film has started.
class MpvResume {
  MpvResume({required this.setProperty, required this.position, required this.seek});

  final Future<void> Function(String name, String value) setProperty;

  /// Where the film stands, or null when mpv does not say.
  final Future<Duration?> Function() position;

  /// An exact seek.
  final Future<void> Function(Duration target) seek;

  /// How much earlier than its place a film may go on. Just over the longest
  /// distance x264 and x265 leave between keyframes unless told otherwise:
  /// 250 frames, 10.4 s at 24 a second.
  static const reach = Duration(seconds: 11);

  Duration? _place;

  /// Goes up with every file opened and every seek asked for.
  int _asked = 0;

  /// Whether a film is being started on its keyframe.
  bool get pending => _place != null;

  /// A file is about to be opened at [place]; near it is enough when [near].
  Future<void> begin(Duration place, {required bool near}) async {
    await cancel();
    if (!near || place <= Duration.zero) return;
    _place = place;
    await setProperty('hr-seek', 'no');
  }

  /// mpv has started the file (its first `playback-restart`).
  Future<void> started() async {
    final place = _place;
    if (place == null) return;
    // Noted before anything is waited for: a seek that comes in meanwhile
    // stands, wherever the film is by the time its place is known.
    final asked = _asked;
    _place = null;
    await setProperty('hr-seek', 'yes');
    final at = await position();
    if (at == null || asked != _asked) return;
    if (at < place - reach) await seek(place);
  }

  /// Seeks are exact again, and the film stays where it is put: someone
  /// sought, or another file is opened.
  Future<void> cancel() async {
    _asked++;
    if (_place == null) return;
    _place = null;
    await setProperty('hr-seek', 'yes');
  }
}
