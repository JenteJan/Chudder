// Surround sound that goes to the receiver as it is has no volume: turned
// down, by a phone controlling the television for one, it is decoded here.
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/passthrough_volume.dart';

void main() {
  setUp(PassthroughVolume.reset);
  tearDownAll(PassthroughVolume.reset);

  test('turned down, the sound is decoded until the volume is back at 100', () {
    final volume = PassthroughVolume()..set(100);
    expect(volume.decodes, isFalse);
    expect(volume.set(95), isTrue);
    expect(volume.decodes, isTrue);
    expect(volume.set(40), isFalse, reason: 'already');
    expect(volume.set(100), isTrue);
    expect(volume.decodes, isFalse);
  });

  test('past 100 is a volume too', () {
    final volume = PassthroughVolume()..set(100);
    volume.set(130);
    expect(volume.decodes, isTrue);
  });

  test('a level kept from another day does not take the surround sound away', () {
    final volume = PassthroughVolume();
    expect(volume.set(60), isFalse);
    expect(volume.set(60), isFalse, reason: 'put back again at the next film');
    expect(volume.decodes, isFalse);
    volume.set(55);
    expect(volume.decodes, isTrue);
  });

  test('turned down stays turned down in a player made after it', () {
    PassthroughVolume()
      ..set(100)
      ..set(30);
    expect((PassthroughVolume()..set(30)).decodes, isTrue);
  });
}
