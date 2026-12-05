// About's "Latest releases": the app's own releases only, not the engine
// build that shares the repository's release list.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/update_checker.dart';

Map<String, dynamic> _release(String tag) => {'tag_name': tag, 'body': 'notes', 'html_url': '', 'assets': []};

void main() {
  test('only v-numbered tags are app releases', () {
    final releases = UpdateChecker.parseReleases([
      _release('v0.14.1'),
      _release('engine-3.47.9-hdr'),
      _release('v0.14.0'),
      _release('v0.10.3-chudder.1'),
      _release('nightly'),
    ], '0.14.0');
    expect(releases.map((release) => release.version), ['0.14.1', '0.14.0', '0.10.3-chudder.1']);
    expect(releases.first.isNewerThanCurrent, isTrue);
    expect(releases[1].isNewerThanCurrent, isFalse);
  });
}
