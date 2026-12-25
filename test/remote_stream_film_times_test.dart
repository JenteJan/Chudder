import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/remote_stream.dart';

void main() {
  const url = 'https://server/videos/a/stream.mkv?playSessionId=one&StartTimeTicks=30000000000&ApiKey=k';

  test('a conversion is measured on the film\'s times, under a session of its own', () {
    final query = Uri.parse(conversionToMeasure(url, session: 'two')).queryParameters;
    expect(query, {'StartTimeTicks': '30000000000', 'ApiKey': 'k', 'CopyTimestamps': 'true', 'PlaySessionId': 'two'});
  });

  test('and asked for again from where it begins, under the session it had', () {
    final query = Uri.parse(conversionFrom(url, const Duration(milliseconds: 2990052))).queryParameters;
    expect(query, {'playSessionId': 'one', 'ApiKey': 'k', 'StartTimeTicks': '29900520000'});
  });

  group('a copied picture begins on its keyframe', () {
    const asked = Duration(minutes: 50);
    Duration startOf(String url) =>
        Duration(microseconds: int.parse(Uri.parse(url).queryParameters['StartTimeTicks']!) ~/ 10);

    test('asked for again far enough past it for FFmpeg to find that one, and not the one before', () {
      const keyframe = Duration(minutes: 49, seconds: 52);
      final (address, begins) = conversionOnKeyframe(url, asked, keyframe);
      expect(begins, keyframe, reason: 'the subtitles and the place count from here');
      // FFmpeg's own allowance for B-frames: three frames at 23 a second.
      expect(startOf(address) - keyframe, greaterThan(const Duration(microseconds: 3 * 1000000 ~/ 23)));
      expect(startOf(address), lessThan(asked));
    });

    test('close before the place asked for, the same stream counts from the keyframe', () {
      final keyframe = asked - const Duration(milliseconds: 400);
      expect(conversionOnKeyframe(url, asked, keyframe), (url, keyframe));
    });

    test('unknown, it counts from the place asked for', () {
      expect(conversionOnKeyframe(url, asked, null), (url, asked));
    });
  });
}
