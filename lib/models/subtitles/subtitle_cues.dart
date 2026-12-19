import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/util/background_work.dart';

/// One line (or block of lines) of a text subtitle and when it shows.
class SubtitleCue {
  const SubtitleCue(this.start, this.end, this.text);
  final Duration start;
  final Duration end;
  final String text;
}

/// A subtitle file's cues in time order, for drawing them in the app
/// instead of the player - which is how subtitles can be moved in time on a
/// player that cannot move them itself.
class SubtitleCueList {
  SubtitleCueList(List<SubtitleCue> cues) : cues = List.unmodifiable([...cues]..sort((a, b) => a.start.compareTo(b.start)));

  final List<SubtitleCue> cues;

  /// The same lines where [map] shows them in the video.
  SubtitleCueList retimed(SubtitleTimeMap map) => map.isIdentity
      ? this
      : SubtitleCueList([for (final cue in cues) SubtitleCue(map.toVideo(cue.start), map.toVideo(cue.end), cue.text)]);

  /// The text on screen at [time]: every cue that covers it, in file order.
  String textAt(Duration time) {
    // Cues are sorted by start; find the last one that has started and walk
    // back over the ones that may still be running.
    final last = _lastStarted(time);
    if (last == -1) return '';
    final showing = <String>[];
    // Overlapping cues are rare and short; a small window back is enough.
    for (var i = last; i >= 0 && i > last - 8; i--) {
      final cue = cues[i];
      if (cue.end > time) showing.insert(0, cue.text);
    }
    return showing.join('\n');
  }

  /// When the text on screen next changes after [time] - a cue starting or
  /// one showing ending - or null when nothing comes any more.
  Duration? nextChangeAfter(Duration time) {
    final last = _lastStarted(time);
    Duration? next = last + 1 < cues.length ? cues[last + 1].start : null;
    // The same window back as [textAt] looks over.
    for (var i = last; i >= 0 && i > last - 8; i--) {
      final end = cues[i].end;
      if (end > time && (next == null || end < next)) next = end;
    }
    return next;
  }

  /// The index of the last cue that has started at [time], or -1.
  int _lastStarted(Duration time) {
    var low = 0;
    var high = cues.length - 1;
    var last = -1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (cues[mid].start <= time) {
        last = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return last;
  }

  /// Reads SubRip, WebVTT or ASS/SSA. Formatting tags are dropped: the app
  /// draws the text in the viewer's own subtitle style.
  factory SubtitleCueList.parse(String text) {
    final cues = <SubtitleCue>[];
    for (final _ in parseSteps(text, cues)) {}
    return SubtitleCueList(cues);
  }

  /// [SubtitleCueList.parse] a line or block at a time, each read into
  /// [into]: for reading a file between frames (see SteppedWork).
  static Iterable<void> parseSteps(String text, List<SubtitleCue> into) {
    if (RegExp(r'^\[Events\]', multiLine: true).hasMatch(text)) return _assSteps(text, into);
    return _blockSteps(text, into);
  }

  static Iterable<void> _blockSteps(String text, List<SubtitleCue> cues) sync* {
    final blocks = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split(RegExp(r'\n\s*\n'));
    final timing = RegExp(r'((?:\d+:)?\d{1,2}:\d{2}[,.]\d{1,3})\s*-->\s*((?:\d+:)?\d{1,2}:\d{2}[,.]\d{1,3})');
    for (final block in blocks) {
      yield null;
      final lines = block.split('\n');
      final at = lines.indexWhere((l) => timing.hasMatch(l));
      if (at == -1) continue;
      final m = timing.firstMatch(lines[at])!;
      final body = lines
          .skip(at + 1)
          .map((l) => l.replaceAll(RegExp(r'<[^>]*>|\{\\[^}]*\}'), '').trim())
          .where((l) => l.isNotEmpty)
          .join('\n');
      if (body.isEmpty) continue;
      cues.add(SubtitleCue(_parse(m[1]!), _parse(m[2]!), body));
    }
  }

  /// The dialogue of an ASS/SSA file - what a download keeps of an ASS
  /// track, where the server would have handed out SubRip.
  static Iterable<void> _assSteps(String text, List<SubtitleCue> cues) sync* {
    var start = 1, end = 2, body = 9;
    for (final raw in text.replaceAll('\r\n', '\n').split('\n')) {
      yield null;
      final line = raw.trimLeft();
      if (line.startsWith('Format:')) {
        final fields = line.substring(7).split(',').map((f) => f.trim().toLowerCase()).toList();
        if (fields.contains('start') && fields.contains('end') && fields.contains('text')) {
          start = fields.indexOf('start');
          end = fields.indexOf('end');
          body = fields.indexOf('text');
        }
        continue;
      }
      if (!line.startsWith('Dialogue:')) continue;
      final fields = line.substring(9).split(',');
      if (fields.length <= body) continue;
      final words = fields
          .skip(body)
          .join(',')
          .replaceAll(RegExp(r'\{[^}]*\}'), '')
          .replaceAll(RegExp(r'\\[Nn]'), '\n')
          .replaceAll(r'\h', ' ')
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .join('\n');
      if (words.isEmpty) continue;
      try {
        cues.add(SubtitleCue(_parse(fields[start].trim()), _parse(fields[end].trim()), words));
      } on FormatException {
        continue;
      }
    }
  }

  static Duration _parse(String value) {
    final parts = value.replaceAll(',', '.').split(':');
    final seconds = parts.removeLast().split('.');
    final minutes = int.parse(parts.removeLast());
    final hours = parts.isEmpty ? 0 : int.parse(parts.last);
    return Duration(
      hours: hours,
      minutes: minutes,
      seconds: int.parse(seconds[0]),
      milliseconds: int.parse((seconds.length > 1 ? seconds[1] : '0').padRight(3, '0').substring(0, 3)),
    );
  }
}

/// [SubtitleCueList.parse] away from the UI thread, or a step at a time on
/// the web (see [runSteppedWork]): an ASS file can run to megabytes.
Future<SubtitleCueList> parseSubtitleCuesInBackground(String text) =>
    runSteppedWork(() => _CueParse(text), debugName: 'subtitle cues');

class _CueParse extends SteppedWork<SubtitleCueList> {
  _CueParse(this._text);
  final String _text;
  final List<SubtitleCue> _cues = [];

  @override
  Iterable<void> steps() => SubtitleCueList.parseSteps(_text, _cues);

  @override
  SubtitleCueList get result => SubtitleCueList(_cues);
}
