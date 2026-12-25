import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:logging/logging.dart';

final _log = Logger('SubtitleFont');

/// The font subtitles are drawn in.
const subtitleFontFamily = 'OpenSans';

const _asset = 'assets/fonts/opensans/OpenSans.ttf';

Future<void>? _loading;

/// Fetches the subtitles' font in a browser, once: there every font the app
/// lists is downloaded before its first frame, so web/index.html leaves this
/// one off the list. Everywhere else the engine reads it from the app by
/// itself.
Future<void> loadSubtitleFont({@visibleForTesting bool browser = kIsWeb}) {
  if (!browser) return Future.value();
  return _loading ??= (FontLoader(subtitleFontFamily)..addFont(rootBundle.load(_asset))).load().catchError((Object error) {
    _log.info('not loaded: $error');
    // The next film, or the next line, tries again.
    _loading = null;
  });
}
