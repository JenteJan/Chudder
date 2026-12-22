import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/profiles/dlna_profile.dart';

void main() {
  test('the original file is not held to the limits of a conversion', () {
    expect(dlnaDirectProfile.codecProfiles, isEmpty);
    expect(dlnaDirectProfile.maxStreamingBitrate, greaterThan(dlnaMaxBitrate));
    expect(dlnaDirectProfile.directPlayProfiles, dlnaProfile.directPlayProfiles);
    expect(dlnaProfile.codecProfiles, isNotEmpty);
  });

  test('music has a way to play, as it is and converted', () {
    expect(dlnaProfile.directPlayProfiles!.map((p) => p.type), contains(DlnaProfileType.audio));
    expect(dlnaProfile.transcodingProfiles!.map((p) => p.type), contains(DlnaProfileType.audio));
  });

  test('a conversion stays within what the television and the network take', () {
    expect(dlnaTranscodeBitrate(2500000), 6000000);
    expect(dlnaTranscodeBitrate(60000000), dlnaMaxBitrate);
    expect(dlnaTranscodeBitrate(null), dlnaMaxBitrate);
  });
}
