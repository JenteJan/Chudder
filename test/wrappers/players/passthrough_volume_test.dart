// Surround sound that goes to the receiver as it is has no volume: turned
// down, by a phone controlling the television for one, it is decoded here.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/passthrough_volume.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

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

  test('the original kept: no volume decodes it, until the choice is changed', () {
    var original = true;
    final volume = PassthroughVolume(keepsOriginal: () => original)..set(100);
    expect(volume.set(40), isFalse);
    expect(volume.set(150), isFalse);
    expect(volume.decodes, isFalse);
    original = false;
    expect(volume.decodes, isTrue, reason: 'the volume it stands at counts at once');
    original = true;
    expect(volume.decodes, isFalse);
  });

  test('the volume is out of reach while the output carries the original, and only then', () {
    FakeAsync().run((async) {
      var original = true;
      final volume = PassthroughVolume(keepsOriginal: () => original);
      final seen = [volume.control.value];
      volume.control.addListener(() => seen.add(volume.control.value));

      volume.output('s16');
      expect(seen, [RemoteVolumeControl.adjustable], reason: 'an AAC film, or a format that was decoded after all');
      volume.output('spdif-eac3');
      expect(seen.last, RemoteVolumeControl.fixed);

      original = false;
      volume.refresh();
      expect(seen.last, RemoteVolumeControl.adjustable, reason: 'chosen otherwise in the middle of the film');
      original = true;
      volume.refresh();
      expect(seen, hasLength(4));

      // Between two episodes the output closes for a moment.
      volume.output('');
      async.elapse(const Duration(seconds: 1));
      volume.output('spdif-ac3');
      async.elapse(const Duration(minutes: 1));
      expect(seen, hasLength(4));

      volume.output('');
      async.elapse(const Duration(seconds: 4));
      expect(seen.last, RemoteVolumeControl.adjustable, reason: 'the film is over');
    });
  });
}
