// The arrows at the ends of a row, under a mouse: every press counts, however
// quick, and no card is passed over that was not whole on screen.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/picture_arrow_button.dart';

import 'dpad/dpad_walk.dart';

const _size = Size(1280, 720);
const _margin = 80.0;
const _count = 24;

Future<ScrollPosition> _row(
  WidgetTester tester, {
  Size size = _size,
  void Function(int index)? onCard,
  double Function(int index)? width,
  bool addMouse = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: dpadLayout(
          size,
          television: false,
        ).copyWith(inputDevice: InputDevice.pointer),
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                HorizontalList<int>(
                  label: 'Row',
                  height: 150,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: _margin,
                  ),
                  items: List.generate(_count, (index) => index),
                  itemBuilder: (context, index) => SizedBox(
                    width: width?.call(index) ?? 200,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onCard?.call(index),
                      child: SizedBox.expand(
                        key: ValueKey('box $index'),
                        child: Text('Card $index'),
                      ),
                    ),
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
  if (addMouse) {
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    await pointer.moveTo(tester.getCenter(list));
  }
  await tester.pumpAndSettle();
  return tester
      .state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      )
      .position;
}

/// The cards wholly between the row's margins.
Set<int> _whole(WidgetTester tester, {Size size = _size}) => {
  for (var index = 0; index < _count; index++)
    if (find.byKey(ValueKey('box $index')).evaluate().isNotEmpty)
      if (tester.getRect(find.byKey(ValueKey('box $index'))) case final rect
          when rect.left >= _margin - 1 &&
              rect.right <= size.width - _margin + 1)
        index,
};

void main() {
  final on = find.byIcon(IconsaxPlusLinear.arrow_right_3);
  final back = find.byIcon(IconsaxPlusLinear.arrow_left_1);

  testWidgets('three quick presses get as far as three slow ones, both ways', (
    tester,
  ) async {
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

  testWidgets('presses quicker than a frame or two still all count', (
    tester,
  ) async {
    final position = await _row(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    final at = tester.getCenter(back);
    for (var i = 0; i < 6; i++) {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
  });

  testWidgets('cards that changed size are stepped by the size they have now', (
    tester,
  ) async {
    await _row(tester);
    // The same row, still under the mouse.
    final position = await _row(tester, width: (_) => 130, addMouse: false);
    final whole = _whole(tester);
    await tester.tapAt(tester.getCenter(on));
    await tester.pumpAndSettle();
    expect(
      _whole(tester).reduce((a, b) => a < b ? a : b),
      lessThanOrEqualTo(whole.length),
    );
    expect(position.pixels, greaterThan(0));
  });

  for (final (name, width) in <(String, double Function(int)?)>[
    ('one width', null),
    // As the studios' chips: no width is told, the first far from the rest.
    ('mixed widths', (index) => index == 0 ? 70 : 160 + (index % 4) * 50),
    ('a card wider than the row', (index) => index == 5 ? 1400 : 200),
  ]) {
    testWidgets(
      '$name: every card is whole on screen once, and the row ends at its ends',
      (tester) async {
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
          // One wider than the row never is.
          expect(seen, {
            for (var index = 0; index < _count; index++)
              if ((width?.call(index) ?? 200) <= _size.width - 2 * _margin)
                index,
          });
        }
      },
    );
  }

  testWidgets('pressing on past the end opens no card; a press later does', (
    tester,
  ) async {
    final opened = <int>[];
    final position = await _row(tester, onCard: opened.add);
    final at = tester.getCenter(on);
    for (var i = 0; i < 12; i++) {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(position.pixels, position.maxScrollExtent);
    expect(opened, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(opened, [_count - 1]);
  });

  // The step was once counted over the row and its margins together, and at
  // some window widths a press went one card too far.
  testWidgets('no window width passes a card over', (tester) async {
    for (var width = 600.0; width <= 2600; width += 23) {
      final size = Size(width, 720);
      final position = await _row(
        tester,
        size: size,
        addMouse: width == 600,
      );
      position.jumpTo(0);
      await tester.pumpAndSettle();
      final before = _whole(tester, size: size);
      await tester.tapAt(tester.getCenter(on));
      await tester.pumpAndSettle();
      final after = _whole(tester, size: size);
      if (position.pixels < position.maxScrollExtent) {
        expect(
          after.reduce(math.min),
          before.reduce(math.max) + 1,
          reason: 'window $width wide',
        );
      }
    }
  });

  testWidgets('the arrow reads on a white poster in every look', (
    tester,
  ) async {
    for (final look in ButtonLook.values) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(look),
          theme: applyButtonLook(ThemeData.dark(), look),
          home: Center(
            child: PictureArrowButton(
              icon: IconsaxPlusLinear.arrow_right_3,
              onTap: () {},
            ),
          ),
        ),
      );
      final arrow = find.byType(PictureArrowButton);
      final glyph = IconTheme.of(
        tester.element(find.descendant(of: arrow, matching: find.byType(Icon))),
      ).color!;
      final fill = tester
          .widgetList<DecoratedBox>(
            find.descendant(of: arrow, matching: find.byType(DecoratedBox)),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.color)
          .nonNulls
          .first;
      final disc = Color.alphaBlend(fill, Colors.white).computeLuminance();
      final ink = glyph.computeLuminance();
      final contrast =
          (math.max(disc, ink) + 0.05) / (math.min(disc, ink) + 0.05);
      expect(contrast, greaterThan(3), reason: '$look');
    }
  });
}
