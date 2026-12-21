import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/lib_mpv.dart';

void main() {
  test('the player keeps the unselected audio tracks in the cache', () {
    expect(mpvOptionalOptions['demuxer-cache-unselected-audio'], 'yes');
  });

  test('gpu-next keeps black at zero instead of lifting it to a 1000:1 floor', () {
    expect(mpvOptionalOptions['target-contrast'], 'inf');
  });

  test('a libmpv that refuses an option leaves the others set and plays on', () async {
    final set = <String, String>{};
    await setOptionalMpvOptions(
      {'unknown-option': 'yes', 'known-option': 'no'},
      (name, value) async {
        if (name == 'unknown-option') throw Exception('option not found');
        set[name] = value;
      },
    );
    expect(set, {'known-option': 'no'});
  });
}
