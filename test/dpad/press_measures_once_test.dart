// What one press of an arrow asks of the page. A television takes these walks
// through the tree at every step, also with the key held down.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/shared/focus_row.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';

import 'dpad_walk.dart';

/// Counts how often it is measured, and how often it is asked whether it is a
/// group.
class _Counting extends FocusNode {
  int measured = 0;
  int asked = 0;

  @override
  Rect get rect {
    measured++;
    return super.rect;
  }

  @override
  Iterable<FocusNode> get traversalDescendants {
    asked++;
    return super.traversalDescendants;
  }
}

List<_Counting> _nodes(int count) {
  final nodes = List.generate(count, (_) => _Counting());
  addTearDown(() {
    for (final node in nodes) {
      node.dispose();
    }
  });
  return nodes;
}

void main() {
  testWidgets('a step along a row of cards measures each card once', (tester) async {
    final nodes = _nodes(6);
    await pumpDpad(
      tester,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          HorizontalList<int>(
            label: 'Row',
            height: 150,
            items: List.generate(nodes.length, (index) => index),
            itemBuilder: (context, index) => SizedBox(
              width: 100,
              child: TextButton(focusNode: nodes[index], onPressed: () {}, child: Text('Card $index')),
            ),
          ),
        ],
      ),
    );
    nodes[2].requestFocus();
    await tester.pumpAndSettle();
    for (final node in nodes) {
      node.measured = 0;
    }
    final policy = FocusTraversalGroup.of(nodes[2].context!);
    expect(policy.inDirection(nodes[2], TraversalDirection.right), isTrue);
    expect(nodes[4].measured, 1);
    await tester.pumpAndSettle();
    expect(nodes[3].hasPrimaryFocus, isTrue);
  });

  testWidgets('a step along a row of buttons measures each button once', (tester) async {
    final nodes = _nodes(6);
    await pumpDpad(
      tester,
      child: FocusRow(
        child: Row(
          children: [
            for (final (index, node) in nodes.indexed)
              TextButton(focusNode: node, onPressed: () {}, child: Text('Button $index')),
          ],
        ),
      ),
    );
    nodes[2].requestFocus();
    await tester.pumpAndSettle();
    for (final node in nodes) {
      node.measured = 0;
    }
    final policy = FocusTraversalGroup.of(nodes[2].context!);
    expect(policy.inDirection(nodes[2], TraversalDirection.right), isTrue);
    expect(nodes[4].measured, 1);
    await tester.pumpAndSettle();
    expect(nodes[3].hasPrimaryFocus, isTrue);
  });

  testWidgets('down looks closely only at what is below', (tester) async {
    final nodes = _nodes(9);
    await pumpDpad(
      tester,
      child: Column(
        children: [
          for (final (index, node) in nodes.indexed)
            TextButton(focusNode: node, onPressed: () {}, child: Text('Line $index')),
        ],
      ),
    );
    nodes[6].requestFocus();
    await tester.pumpAndSettle();
    for (final node in nodes) {
      node.asked = 0;
    }
    expect(verticalNeighbour(nodes[6], TraversalDirection.down), same(nodes[7]));
    expect(nodes.take(6).map((node) => node.asked), everyElement(0));
    expect(nodes[8].asked, greaterThan(0));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(nodes[5].hasPrimaryFocus, isTrue);
  });
}
