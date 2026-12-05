// Which of an item's trickplay sizes the scrubber uses: the largest, or on a
// television and while memory is short the smallest - by width, whatever
// order the server lists them in.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/providers/low_memory_provider.dart';

TrickPlayModel _size(int width) => TrickPlayModel(
  width: width,
  height: width * 9 ~/ 16,
  tileWidth: 10,
  tileHeight: 10,
  thumbnailCount: 100,
  interval: const Duration(seconds: 10),
);

void main() {
  final sizes = [_size(640), _size(320), _size(1280)];

  test('the largest by default', () {
    expect(TrickPlayModel.pick(sizes, smallest: false)?.width, 1280);
  });

  test('the smallest when asked', () {
    expect(TrickPlayModel.pick(sizes, smallest: true)?.width, 320);
  });

  test('nothing from nothing', () {
    expect(TrickPlayModel.pick(const [], smallest: true), isNull);
  });

  test('low memory mode includes the small trickplay', () {
    expect(const LowMemoryState(active: true).uses(LowMemoryPart.smallTrickplay), isTrue);
    expect(const LowMemoryState().uses(LowMemoryPart.smallTrickplay), isFalse);
  });
}
