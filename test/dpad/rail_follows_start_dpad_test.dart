// The show page moves on to the next episode when the one just played stops,
// and on a remote the selected card is where you are: the row's selection has
// to go along, or you are left on the episode you just watched.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/horizontal_list.dart';

import 'dpad_walk.dart';

Widget _row(ValueNotifier<int> start) => ValueListenableBuilder<int>(
  valueListenable: start,
  builder: (context, index, _) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      HorizontalList<int>(
        label: 'Episodes',
        height: 150,
        startIndex: index,
        items: List.generate(12, (index) => index),
        itemBuilder: (context, index) => SizedBox(
          width: 200,
          child: TextButton(onPressed: () {}, child: Text('Card $index')),
        ),
      ),
    ],
  ),
);

/// Whether the card that says [label] holds the selection - the card itself
/// or what is in it.
bool _selected(String label) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  var found = false;
  void visit(Element element) {
    if (found) return;
    final widget = element.widget;
    if (widget is Text && widget.data == label) {
      found = true;
      return;
    }
    element.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
  return found;
}

void main() {
  testWidgets('moved while a page is over it, the selection comes back to the new place', (tester) async {
    final start = ValueNotifier(3);
    await pumpDpad(tester, child: _row(start));
    focusNodeIn(find.widgetWithText(TextButton, 'Card 3')).requestFocus();
    await tester.pumpAndSettle();

    // The player, over the page.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: Center(
            child: TextButton(autofocus: true, onPressed: () {}, child: const Text('Player')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    start.value = 4;
    await tester.pumpAndSettle();
    expect(_selected('Player'), isTrue, reason: 'the page on top keeps the selection while it is there');

    navigator.pop();
    await tester.pumpAndSettle();
    expect(_selected('Card 4'), isTrue);
  });

  testWidgets('moved while the selection is in the row, it goes along', (tester) async {
    final start = ValueNotifier(3);
    await pumpDpad(tester, child: _row(start));
    focusNodeIn(find.widgetWithText(TextButton, 'Card 3')).requestFocus();
    await tester.pumpAndSettle();

    start.value = 4;
    await tester.pumpAndSettle();
    expect(_selected('Card 4'), isTrue);
  });

  testWidgets('moved while the selection is elsewhere on the page, it stays there', (tester) async {
    final start = ValueNotifier(3);
    await pumpDpad(
      tester,
      child: Column(
        children: [
          TextButton(onPressed: () {}, child: const Text('Play')),
          _row(start),
        ],
      ),
    );
    focusNodeIn(find.widgetWithText(TextButton, 'Play')).requestFocus();
    await tester.pumpAndSettle();

    start.value = 4;
    await tester.pumpAndSettle();
    expect(_selected('Play'), isTrue);
  });
}
