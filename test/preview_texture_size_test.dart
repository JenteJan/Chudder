import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/preview_texture_size.dart';

void main() {
  const film = Size(3840, 2160);
  const card = Size(600, 338);

  testWidgets('a 4K film is drawn for the card, and its textures go soon after it stops', (tester) async {
    final calls = <Size?>[];
    final texture = PreviewTextureSize((size) async => calls.add(size));
    texture.open(card);
    texture.setSource(Size.zero);
    expect(calls, isEmpty, reason: 'the film is not known yet');
    texture.setSource(film);
    texture.setSource(film);
    expect(calls, [const Size(1280, 720)]);

    texture.stopped();
    // Said late by the player, as it stops.
    texture.setSource(film);
    expect(calls, hasLength(1));
    await tester.pump(PreviewTextureSize.releaseAfter);
    expect(calls, [const Size(1280, 720), PreviewTextureSize.released]);

    // The next preview has its size again.
    texture.open(const Size(1920, 1080));
    texture.setSource(film);
    expect(calls.last, const Size(1920, 1080));
    texture.dispose();
  });

  testWidgets('the next preview opening in time keeps the textures', (tester) async {
    final calls = <Size?>[];
    final texture = PreviewTextureSize((size) async => calls.add(size));
    texture.open(card);
    texture.setSource(film);
    texture.stopped();
    await tester.pump(PreviewTextureSize.releaseAfter ~/ 2);
    texture.open(card);
    await tester.pump(PreviewTextureSize.releaseAfter * 2);
    texture.setSource(film);
    expect(calls, [const Size(1280, 720)]);
    texture.dispose();
  });

  testWidgets('a film no larger than that keeps its own size', (tester) async {
    final calls = <Size?>[];
    final texture = PreviewTextureSize((size) async => calls.add(size));
    texture.open(card);
    texture.setSource(const Size(1280, 720));
    expect(calls, [null]);
    texture.stopped();
    texture.dispose();
    await tester.pump(PreviewTextureSize.releaseAfter * 2);
    expect(calls, [null]);
  });

  testWidgets('a size that did not get through is asked for again', (tester) async {
    var asked = 0;
    final texture = PreviewTextureSize((size) async {
      asked++;
      if (asked == 1) throw StateError('disposing');
    });
    texture.open(card);
    texture.setSource(film);
    await tester.pump();
    texture.setSource(film);
    expect(asked, 2);
    texture.dispose();
  });
}
