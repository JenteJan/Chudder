import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:media_kit/media_kit.dart' as mpv;

/// Opens a file with [open], on its way to [place].
///
/// hls.js, which plays what the server converts in most browsers, begins to
/// fetch at the beginning unless told otherwise, and the seek to [place] only
/// came after: the server had started converting at 0:00 by then, stopped, and
/// started again. media_kit has no way to tell it, but hls.js takes what it is
/// not told from its own defaults, so the place goes there for this one file.
Future<void> openOnTheWayTo(mpv.Player? player, Duration place, Future<void> Function() open) async {
  if (place <= Duration.zero) return open();
  // media_kit loads hls.js along with the player.
  await player?.platform?.waitForPlayerInitialization;
  final defaults = globalContext.getProperty<JSObject?>('Hls'.toJS)?.getProperty<JSObject?>('DefaultConfig'.toJS);
  if (defaults == null) return open();
  final key = 'startPosition'.toJS;
  defaults.setProperty(key, (place.inMilliseconds / 1000).toJS);
  try {
    await open();
  } finally {
    // From the beginning, or wherever a live stream is.
    defaults.setProperty(key, (-1).toJS);
  }
}
