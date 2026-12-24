import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_conversion_open.dart';

const _fmp4 = 'https://server/videos/1/master.m3u8?SegmentContainer=mp4&PlaySessionId=a';
const _ts = 'https://server/videos/1/master.m3u8?SegmentContainer=ts';
const _place = Duration(minutes: 10);

void main() {
  late Map<String, String> set;
  late int writes;
  late MpvConversionOpen open;

  setUp(() {
    set = {};
    writes = 0;
    open = MpvConversionOpen(
      setProperty: (name, value) async {
        set[name] = value;
        writes++;
      },
      command: (_) async {},
    );
  });

  test('a conversion gone on with is not inspected, and its frame rate is told', () async {
    await open.prepare(_fmp4, _place, conversion: true, frameRate: 23.976);
    expect(set, {'container-fps-override': '23.976', 'demuxer-lavf-probe-info': 'nostreams'});
  });

  test('the next file does not keep the rate or the shortcut of the last', () async {
    await open.prepare(_fmp4, _place, conversion: true, frameRate: 23.976);
    await open.prepare('https://server/videos/2/stream.mkv', _place, conversion: false, frameRate: 25);
    expect(set, {'container-fps-override': '0', 'demuxer-lavf-probe-info': 'auto'});
  });

  test('everything else is left to mpv', () async {
    await open.prepare(_fmp4, Duration.zero, conversion: true, frameRate: 24);
    await open.prepare(_fmp4, _place, conversion: false, frameRate: 24);
    await open.prepare(_fmp4, _place, conversion: true);
    await open.prepare(_ts, _place, conversion: true, frameRate: 24);
    expect(writes, 0);
  });

  test('the beginning is no start for mpv', () {
    expect(mpvStart(Duration.zero), 'none');
    expect(mpvStart(const Duration(milliseconds: 90500)), '90.5');
  });
}
