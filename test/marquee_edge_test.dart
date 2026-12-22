import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/marquee_text.dart';

/// A title at rest keeps its faded end as a picture rather than drawing it
/// through a layer in every frame. It has to look as it did.
void main() {
  tearDown(() => marqueeKeepsEdge = true);

  Future<ByteData> render(WidgetTester tester, {required bool keeps, required TextDirection direction, Color color = Colors.white}) async {
    marqueeKeepsEdge = keeps;
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      // The same tree each time: a change has to reach the one on screen.
      key: ValueKey('$keeps $direction'),
      home: Center(
        child: RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: Colors.black,
            child: Directionality(
              textDirection: direction,
              child: SizedBox(
                width: 120,
                child: MarqueeText('A title far too long for its card', style: TextStyle(fontSize: 16, color: color)),
              ),
            ),
          ),
        ),
      ),
    ));
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: tester.view.devicePixelRatio);
      return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    }))!;
  }

  for (final direction in TextDirection.values) {
    testWidgets('a title at rest looks the same without its layer, ${direction.name}', (tester) async {
      final layer = await render(tester, keeps: false, direction: direction);
      final kept = await render(tester, keeps: true, direction: direction);
      expect(kept.lengthInBytes, layer.lengthInBytes);
      var worst = 0, lit = 0;
      for (var i = 0; i < layer.lengthInBytes; i++) {
        final difference = (layer.getUint8(i) - kept.getUint8(i)).abs();
        if (difference > worst) worst = difference;
        if (i % 4 == 0 && layer.getUint8(i) > 100) lit++;
      }
      expect(lit, greaterThan(100), reason: 'nothing was drawn');
      expect(worst, lessThanOrEqualTo(8));
    });
  }

  testWidgets('a new colour reaches the kept edge', (tester) async {
    final white = await render(tester, keeps: true, direction: TextDirection.ltr);
    final red = await render(tester, keeps: true, direction: TextDirection.ltr, color: Colors.red);
    expect(white.buffer.asUint8List(), isNot(red.buffer.asUint8List()));
  });
}
