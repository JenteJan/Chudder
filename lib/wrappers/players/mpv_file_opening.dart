import 'dart:async';

/// mpv's ids for the events [MpvFileOpening] follows (`mpv_event_id` in
/// libmpv's client.h, which keeps them fixed).
const mpvEventStartFile = 6;
const mpvEventFileLoaded = 8;

/// Whether mpv has opened the file it was last told to open: read it, chosen
/// its tracks and started playback (`file-loaded`).
///
/// A track asked for before then is only remembered as an option, and mpv's
/// opening of the file still decides. When the file before had its tracks
/// switched and this one lists other tracks, mpv sets every chosen track back
/// to its own default as the file opens; a choice that comes in after mpv has
/// chosen, but before playback starts, is kept for the next file only. Either
/// way the film opens on a track nobody picked. On a television a subtitle
/// file that was in before mpv had read the film was dropped like that, and
/// the film played with no subtitle. A pick waits for [untilOpened] and is
/// then a switch mpv carries out.
class MpvFileOpening {
  Completer<void> _opened = Completer<void>()..complete();
  bool _started = false;

  /// Whether a file is being opened.
  bool get isOpening => !_opened.isCompleted;

  /// A file is about to be opened. Events about the file before (its end, or
  /// a load that was still under way) do not count for this one: only a
  /// `file-loaded` after the next `start-file` does.
  void begin() {
    if (_opened.isCompleted) _opened = Completer<void>();
    _started = false;
  }

  /// mpv's `start-file`.
  void startFile() {
    if (isOpening) _started = true;
  }

  /// mpv's `file-loaded`.
  void fileLoaded() {
    if (_started && isOpening) _opened.complete();
  }

  /// Nothing is being opened any more (the player is gone): nobody waits.
  void release() {
    if (isOpening) _opened.complete();
  }

  /// Done once the file being opened is open, at once when none is. Done
  /// after [timeout] all the same: a file that does not open is tried again
  /// or given up on, and the pick then goes ahead as it would have.
  Future<void> untilOpened({Duration timeout = const Duration(seconds: 10)}) {
    if (!isOpening) return Future<void>.value();
    return _opened.future.timeout(timeout, onTimeout: () {});
  }
}
