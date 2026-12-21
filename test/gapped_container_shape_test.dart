import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/gapped_container_shape.dart';

final _boundaryKey = GlobalKey();

Future<ui.Image> _render(WidgetTester tester, double position) async {
  final key = _boundaryKey;
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 200,
            height: 8,
            child: GappedContainerShape(
              activeColor: const Color(0xFFFFFFFF),
              inActiveColor: const Color(0xFF808080),
              thumbPosition: position,
            ),
          ),
        ),
      ),
    ),
  );
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return tester.runAsync(() => boundary.toImage()).then((image) => image!);
}

Future<List<int>> _row(WidgetTester tester, ui.Image image) async {
  final data = await tester.runAsync(() => image.toByteData());
  final bytes = data!.buffer.asUint8List();
  final y = image.height ~/ 2;
  return [for (var x = 0; x < image.width; x++) bytes[(y * image.width + x) * 4]];
}

void main() {
  testWidgets('the track has no gap around the thumb', (tester) async {
    final row = await _row(tester, await _render(tester, 0.5));
    // Inside the rounded ends every pixel is either the played or the unplayed colour.
    final inner = row.sublist(8, row.length - 8);
    expect(inner.where((v) => v < 0x70), isEmpty, reason: 'no dark gap pixels');
    expect(inner.first, 0xFF);
    expect(inner.last, 0x80);
  });

  testWidgets('the split follows the thumb as it moves', (tester) async {
    final first = await _row(tester, await _render(tester, 0.25));
    final later = await _row(tester, await _render(tester, 0.75));
    expect(first[100], 0x80, reason: 'past the thumb at 25%');
    expect(later[100], 0xFF, reason: 'played at 75%');
  });
}
