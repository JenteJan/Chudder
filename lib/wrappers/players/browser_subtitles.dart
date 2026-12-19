import 'dart:async';

import 'package:collection/collection.dart';
import 'package:media_kit/media_kit.dart' show PlatformPlayer;

import 'package:chudder/models/subtitles/subtitle_cues.dart';
import 'package:chudder/wrappers/players/browser_subtitle_tracks.dart'
    if (dart.library.js_interop) 'package:chudder/wrappers/players/browser_subtitle_tracks_web.dart';

/// [cues] as a WebVTT file, for the browser to time. The text is the app's
/// plain text (see [SubtitleCueList.parse]), written so that it reads back
/// as itself through [browserCueLines].
String browserVtt(SubtitleCueList cues) {
  String time(Duration at) {
    String two(int value) => value.toString().padLeft(2, '0');
    final ms = at.inMilliseconds;
    return '${two(ms ~/ 3600000)}:${two(ms ~/ 60000 % 60)}:${two(ms ~/ 1000 % 60)}.'
        '${(ms % 1000).toString().padLeft(3, '0')}';
  }

  final out = StringBuffer('WEBVTT\n');
  for (final cue in cues.cues) {
    // The browser drops a cue that ends before it starts, and with it
    // nothing that could be shown.
    if (cue.end <= cue.start) continue;
    final text = cue.text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
    out.write('\n${time(cue.start)} --> ${time(cue.end)}\n$text\n');
  }
  return out.toString();
}

/// The lines of a WebVTT cue as the app draws them: the markup taken out,
/// the character references a cue may hold read, the line breaks kept.
List<String> browserCueLines(String cue) => cue
    .replaceAll(RegExp('<[^>]*>'), '')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&nbsp;', '\u00a0')
    .replaceAll('&lrm;', '\u200e')
    .replaceAll('&rlm;', '\u200f')
    // Last: "&amp;lt;" is the text "&lt;".
    .replaceAll('&amp;', '&')
    .split('\n')
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty)
    .toList();

/// A text subtitle shown by the browser's own player, for the app to draw.
///
/// media_kit's web player reads the lines of a track it is given in a way
/// that fails in a release build: every change of line threw, and nothing
/// was ever shown. Here the track is the app's own, and so are its lines;
/// the browser keeps the time, after a seek too. Outside a browser nothing
/// is shown, and [stream] stays quiet.
class BrowserSubtitles {
  final StreamController<List<String>> _lines = StreamController.broadcast();

  List<String> _current = const [];

  /// The lines showing now.
  List<String> get current => _current;

  /// The lines showing, each time they change.
  Stream<List<String>> get stream => _lines.stream;

  /// Shows [cues] in place of whatever showed.
  void show(PlatformPlayer? platform, SubtitleCueList cues) {
    clear(platform);
    attachBrowserSubtitleTrack(
      platform,
      browserVtt(cues),
      (showing) => _set([for (final cue in showing) ...browserCueLines(cue)]),
    );
  }

  /// Shows no subtitle: none of the app's, and none media_kit was given.
  void clear(PlatformPlayer? platform) {
    detachBrowserSubtitleTracks(platform);
    _set(const []);
  }

  void _set(List<String> lines) {
    if (const ListEquality<String>().equals(lines, _current)) return;
    _current = lines;
    _lines.add(lines);
  }
}
