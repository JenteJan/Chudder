import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/remote_stream.dart';

void main() {
  test('the server is asked to keep the film\'s times', () {
    expect(withFilmTimes('https://server/videos/a/stream.mkv?x=1'), 'https://server/videos/a/stream.mkv?x=1&CopyTimestamps=true');
    expect(withFilmTimes('https://server/videos/a/stream.mkv'), 'https://server/videos/a/stream.mkv?CopyTimestamps=true');
  });
}
