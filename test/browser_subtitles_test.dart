import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/subtitles/subtitle_cues.dart';
import 'package:chudder/wrappers/players/browser_subtitles.dart';

void main() {
  test('a cue loses its markup and keeps its line breaks', () {
    expect(browserCueLines('<v Anna><i>Look</i> out!</v>\n<c.yellow>Now</c>'), ['Look out!', 'Now']);
    expect(browserCueLines('  one  \n\n two '), ['one', 'two']);
    expect(browserCueLines(''), isEmpty);
  });

  test('character references are read once', () {
    expect(browserCueLines('Tom &amp; Jerry &lt;3 &gt;'), ['Tom & Jerry <3 >']);
    expect(browserCueLines('&amp;lt; stays text'), ['&lt; stays text']);
    expect(browserCueLines('a&nbsp;b'), ['a\u00a0b']);
  });

  test('the WebVTT file times every cue and its text reads back as itself', () {
    final cues = SubtitleCueList([
      const SubtitleCue(
        Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 45),
        Duration(hours: 1, minutes: 2, seconds: 4),
        'Later',
      ),
      const SubtitleCue(
        Duration(milliseconds: 1500),
        Duration(seconds: 3),
        'Tom & Jerry --> <b>not bold</b>\nline two',
      ),
      // Never on screen.
      const SubtitleCue(Duration(seconds: 5), Duration(seconds: 5), 'Empty'),
    ]);
    final vtt = browserVtt(cues);
    expect(
      vtt,
      'WEBVTT\n'
      '\n00:00:01.500 --> 00:00:03.000\nTom &amp; Jerry --&gt; &lt;b&gt;not bold&lt;/b&gt;\nline two\n'
      '\n01:02:03.045 --> 01:02:04.000\nLater\n',
    );
    final payload = vtt.split('\n\n')[1].split('\n').skip(1).join('\n');
    expect(browserCueLines(payload), ['Tom & Jerry --> <b>not bold</b>', 'line two']);
  });

  test('an ASS file shows its dialogue as text, not its comments', () {
    const ass =
        '[Script Info]\nScriptType: v4.00+\n\n[Events]\n'
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n'
        r'Dialogue: 0,0:00:02.00,0:00:08.00,Top,,0,0,0,,{\an8}TOP SIGN, with a comma\Nand a break'
        '\n'
        'Comment: 0,0:00:00.00,0:01:30.00,Default,,0,0,0,,This comment line must never be shown.\n';
    expect(
      browserVtt(SubtitleCueList.parse(ass)),
      'WEBVTT\n\n00:00:02.000 --> 00:00:08.000\nTOP SIGN, with a comma\nand a break\n',
    );
  });

  test('read in the background, a file gives the same lines', () async {
    const srt = '1\n00:00:01,000 --> 00:00:02,500\n<i>One</i>\n\n2\n00:00:03,000 --> 00:00:04,000\nTwo\nlines\n';
    final cues = await parseSubtitleCuesInBackground(srt);
    expect(browserVtt(cues), browserVtt(SubtitleCueList.parse(srt)));
    expect(cues.cues.map((cue) => cue.text), ['One', 'Two\nlines']);
  });

  test('outside a browser nothing is shown, and nothing is said', () async {
    final subtitles = BrowserSubtitles();
    final seen = <List<String>>[];
    subtitles.stream.listen(seen.add);
    subtitles.show(null, SubtitleCueList([const SubtitleCue(Duration.zero, Duration(seconds: 1), 'Hello')]));
    subtitles.clear(null);
    await Future<void>.delayed(Duration.zero);
    expect(subtitles.current, isEmpty);
    expect(seen, isEmpty);
  });
}
