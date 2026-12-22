import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/shared/horizontal_list.dart';

import 'dpad/dpad_walk.dart';

/// Measuring how much of a card is picture, which only the arrows need, built
/// every new row a second time right after the first.
void main() {
  testWidgets('a new row builds each of its cards once', (tester) async {
    final built = <int, int>{};
    await pumpDpad(
      tester,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          HorizontalList<int>(
            label: 'Row',
            height: 200,
            items: List.generate(20, (index) => index),
            itemBuilder: (context, index) {
              built[index] = (built[index] ?? 0) + 1;
              // A picture over a title, as a poster is.
              return SizedBox(
                width: 100,
                child: Column(
                  children: [
                    const Expanded(child: ColoredBox(color: Colors.red, child: SizedBox.expand())),
                    TextButton(onPressed: () {}, child: Text('$index')),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(built, isNotEmpty);
    expect(built.values.toSet(), {1});
  });
}
