import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/bitrate_helper.dart';

void main() {
  Map<Bitrate, bool> picked(Bitrate? picked) => {
    for (final option in [Bitrate.original, Bitrate.auto, Bitrate.b8Mbps, Bitrate.b420Kbps]) option: option == picked,
  };

  test('A cast is held to the quality picked for the film', () {
    expect(castBitrateOf(picked(Bitrate.original)), castOriginalBitrate);
    expect(castBitrateOf(picked(Bitrate.b8Mbps)), 8000000);
    expect(castBitrateOf(picked(Bitrate.b420Kbps)), 420000);
    expect(castBitrateOf(picked(Bitrate.auto)), isNull);
    expect(castBitrateOf(picked(null)), isNull);
    expect(castBitrateOf(null), isNull);
  });
}
