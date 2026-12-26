// The arrows at the ends of a row, under a mouse: every press counts, however
// quick, and no card is passed over that was not whole on screen.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';

import 'dpad/dpad_walk.dart';

const _size = Size(1280, 720);
const _margin = 80.0;
const _count = 24;

Future<ScrollPosition> _row(WidgetTester tester, {double Function(int index)? width}) async {
  tester.view.physicalSize = _size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: dpadLayout(_size, television: false).copyWith(inputDevice: InputDevice.pointer),
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                HorizontalList<int>(
                  label: 'Row',
                  height: 150,
                  contentPadding: const EdgeInsets.symmetric(horizontal: _margin),
                  items: List.generate(_count, (index) => index),
                  itemWidthBuilder: width,
                  itemBuilder: (context, index) =>
                      SizedBox(
                    width: width?.call(index) ?? 200,
                    child: SizedBox.expand(key: ValueKey('box $index'), child: Text('Card $index')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final list = find.byType(ListView);
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(list));
  await tester.pumpAndSettle();
  return tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable))).position;
}

/// The cards wholly between the row's margins.
Set<int> _whole(WidgetTester tester) => {
  for (var index = 0; index < _count; index++)
    if (find.byKey(ValueKey('box $index')).evaluate().isNotEmpty)
      if (tester.getRect(find.byKey(ValueKey('box $index'))) case final rect
          when rect.left >= _margin - 1 && rect.right <= _size.width - _margin + 1)
        index,
};

void main() {
  final on = find.byIcon(IconsaxPlusLinear.arrow_right_3);
  final back = find.byIcon(IconsaxPlusLinear.arrow_left_1);

  testWidgets('three quick presses get as far as three slow ones, both ways', (tester) async {
    final position = await _row(tester);
    Future<double> press(Finder arrow, {required bool quick}) async {
      final at = tester.getCenter(arrow);
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(at);
        if (!quick) await tester.pumpAndSettle();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
      }
      await tester.pumpAndSettle();
      return position.pixels;
    }

    final slow = await press(on, quick: false);
    expect(slow, greaterThan(2000));
    final slowBack = await press(back, quick: false);
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(await press(on, quick: true), slow);
    expect(await press(back, quick: true), slowBack);
  });

  for (final (name, width) in <(String, double Function(int)?)>[
    ('one width', null),
    ('mixed widths', (index) => index.isEven ? 160 : 290),
  ]) {
    testWidgets('$name: every card is whole on screen once, and the row ends at its ends', (tester) async {
      final position = await _row(tester, width: width);
      for (final forward in [true, false]) {
        final seen = _whole(tester);
        // Until a press no longer moves it: the row's length is an estimate
        // before its last cards are built.
        for (double? before; before != position.pixels;) {
          before = position.pixels;
          await tester.tapAt(tester.getCenter(forward ? on : back));
          await tester.pumpAndSettle();
          seen.addAll(_whole(tester));
        }
        expect(position.pixels, forward ? position.maxScrollExtent : 0);
        expect(seen, {for (var index = 0; index < _count; index++) index});
      }
    });
  }
}
