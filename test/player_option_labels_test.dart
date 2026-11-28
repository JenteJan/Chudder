import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/video_player/components/player_option_labels.dart';

void main() {
  test('speeds read as the player buttons say them', () {
    expect(speedLabel(1), '1×');
    expect(speedLabel(1.25), '1.25×');
    expect(speedLabel(0.5), '0.5×');
    expect(speedLabel(2), '2×');
    expect(speedLabel(1.3500000001), '1.35×');
  });

  test('codecs by the names people know', () {
    expect(codecName('eac3'), 'Dolby Digital+');
    expect(codecName('subrip'), 'SubRip');
    expect(codecName('PGSSUB'), 'PGS');
    expect(codecName('weird'), 'WEIRD');
    expect(codecName(''), '');
  });
}
