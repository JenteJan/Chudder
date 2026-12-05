// A row of cards on a remote: every press moves the selection one card, and
// the row tells its page which card that is.
//
// Pressed quickly, the selection outruns the row's own scrolling and reaches
// the last card the list has built while the next one is still off screen.
// Left from there used to throw the row back to its start, and right did
// nothing at all; both now bring in the next card and select it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/horizontal_list.dart';

import 'dpad_walk.dart';

const _count = 40;

Widget _row(List<int> told) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    HorizontalList<int>(
      label: 'Row',
      height: 150,
      items: List.generate(_count, (index) => index),
      onFocused: told.add,
      itemBuilder: (context, index) => SizedBox(
        key: ValueKey('card $index'),
        width: 200,
        child: TextButton(onPressed: () {}, child: Text('Card $index')),
      ),
    ),
  ],
);

/// Which card holds the selection, by what it says.
String? _selected() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  String? label;
  void find(Element element) {
    if (label != null) return;
    final widget = element.widget;
    if (widget is Text && (widget.data?.startsWith('Card ') ?? false)) {
      label = widget.data;
      return;
    }
    element.visitChildren(find);
  }

  (context as Element).visitChildren(find);
  return label;
}

void main() {
  testWidgets('every card in the row is reachable', (tester) async {
    await pumpDpad(tester, child: _row([]));
    focusNodeIn(find.widgetWithText(TextButton, 'Card 0')).requestFocus();
    await tester.pumpAndSettle();
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(HorizontalList<int>));
  });

  testWidgets('quickly left from far along the row steps one card at a time', (tester) async {
    final told = <int>[];
    await pumpDpad(tester, child: _row(told));
    focusNodeIn(find.widgetWithText(TextButton, 'Card 0')).requestFocus();
    await tester.pumpAndSettle();

    // Out to card 30 at an easy pace, the row scrolling along.
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(_selected(), 'Card 30');
    told.clear();

    // Back as fast as the keys repeat: a frame between presses, never long
    // enough for the row's glide to get anywhere.
    for (var expected = 29; expected >= 0; expected--) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.pump();
      expect(_selected(), 'Card $expected', reason: 'one press, one card');
    }
    expect(told, List.generate(30, (i) => 29 - i), reason: 'the page is told each card, in order');
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Card 0')).left, greaterThanOrEqualTo(0), reason: 'the row is back at its start');
  });

  testWidgets('quickly right to the end of the row steps one card at a time', (tester) async {
    final told = <int>[];
    await pumpDpad(tester, child: _row(told));
    focusNodeIn(find.widgetWithText(TextButton, 'Card 0')).requestFocus();
    await tester.pumpAndSettle();
    told.clear();

    for (var expected = 1; expected < _count; expected++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump();
      expect(_selected(), 'Card $expected', reason: 'one press, one card');
    }
    expect(told, List.generate(_count - 1, (i) => i + 1));

    // And no further than the last.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_selected(), 'Card ${_count - 1}');
    final screen = tester.view.physicalSize.width;
    expect(tester.getRect(find.text('Card ${_count - 1}')).right, lessThanOrEqualTo(screen), reason: 'in view');
  });
}
