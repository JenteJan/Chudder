// The upright player's setting buttons stay on one line while each keeps room
// for its words, and go onto two even lines on a small phone or with large
// text instead of being squeezed.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/video_player/components/cast_remote_layout.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required double width, double textScale = 1}) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: PlayerValueRow(
                spacing: 6,
                children: [for (var i = 0; i < 6; i++) SizedBox(key: Key('b$i'), height: 40)],
              ),
            ),
          ),
        ),
      ),
    );
  }

  double top(WidgetTester tester, int i) => tester.getTopLeft(find.byKey(Key('b$i'))).dy;

  testWidgets('a phone at its usual text size: one line', (tester) async {
    await pump(tester, width: 372);
    expect({for (var i = 0; i < 6; i++) top(tester, i)}, hasLength(1));
  });

  testWidgets('large text: two even lines of three, in columns', (tester) async {
    await pump(tester, width: 372, textScale: 1.4);
    expect(top(tester, 0), top(tester, 2));
    expect(top(tester, 3), greaterThan(top(tester, 0)));
    expect(top(tester, 3), top(tester, 5));
    expect(tester.getTopLeft(find.byKey(const Key('b3'))).dx, tester.getTopLeft(find.byKey(const Key('b0'))).dx);
  });

  testWidgets('a small phone: two lines', (tester) async {
    await pump(tester, width: 300);
    expect(top(tester, 3), greaterThan(top(tester, 0)));
  });

  test('lines for a count, a width and a share', () {
    expect(PlayerValueRow.linesFor(6, 372, 56, 6), 1);
    expect(PlayerValueRow.linesFor(6, 300, 56, 6), 2);
    expect(PlayerValueRow.linesFor(5, 320, 56, 6), 1);
    expect(PlayerValueRow.linesFor(0, 300, 56, 6), 0);
  });
}
