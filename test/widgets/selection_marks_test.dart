// Settings rows take the side bar's marks: one wash under the mouse (the
// row's own; the ink well under it washed it again), the side bar's mark for
// the open page, and a picker row that reacts as a whole row to a mouse.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/shared/custom_tooltip.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'settings_row_layout_test.dart' show fillOf, pumpRow;

Future<TestGesture> hover(WidgetTester tester, Finder finder) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  addTearDown(mouse.removePointer);
  await mouse.addPointer(location: Offset.zero);
  await mouse.moveTo(tester.getCenter(finder));
  await tester.pumpAndSettle();
  return mouse;
}

/// Two colours alike to a rounding: a blend over transparent differs in the
/// last bits.
void expectColor(Color actual, Color expected, {String? reason}) {
  for (final (a, b) in [
    (actual.a, expected.a),
    (actual.r, expected.r),
    (actual.g, expected.g),
    (actual.b, expected.b),
  ]) {
    expect(a, closeTo(b, 0.004), reason: reason);
  }
}

void main() {
  for (final look in ButtonLook.values) {
    testWidgets('${look.name}: a row under the mouse takes the look\'s wash once', (tester) async {
      await pumpRow(
        tester,
        SettingsListTile(label: const Text('Password'), onTap: () {}),
        width: 900,
        look: look,
        input: InputDevice.pointer,
      );
      await hover(tester, find.text('Password'));
      final data = ButtonLookData.of(tester.element(find.text('Password')));
      expectColor(fillOf(tester, find.byType(LookButton)), data.hoverWash);
      for (final ink in tester.widgetList<InkWell>(find.byType(InkWell))) {
        expect(ink.hoverColor, Colors.transparent, reason: 'the ink well washes it a second time');
      }
    });

    testWidgets('${look.name}: the open settings page is marked as the side bar marks its page', (tester) async {
      await pumpRow(
        tester,
        Column(
          children: [
            NavigationButton(
              label: 'Dashboard',
              icon: const Icon(Icons.home_outlined),
              selectedIcon: const Icon(Icons.home),
              horizontal: true,
              expanded: true,
              selected: true,
              onPressed: () {},
            ),
            SettingsListTile(
              label: const Text('Player'),
              subLabel: const Text('Aspect-ratio, Advanced'),
              icon: Icons.play_arrow,
              selected: true,
              onTap: () {},
            ),
          ],
        ),
        width: 500,
        look: look,
        input: InputDevice.pointer,
      );
      final bar = tester
          .widgetList<AnimatedContainer>(
            find.descendant(of: find.byType(NavigationButton), matching: find.byType(AnimatedContainer)),
          )
          .first;
      final barDecoration = bar.decoration! as BoxDecoration;
      final row = tester.widget<AnimatedContainer>(
        find.descendant(of: find.byType(LookButton), matching: find.byType(AnimatedContainer)).first,
      );
      final rowDecoration = row.decoration! as BoxDecoration;
      expect(rowDecoration.color, barDecoration.color, reason: 'the same ground as the side bar');
      Color? inkOf(String text) => tester.renderObject<RenderParagraph>(find.text(text)).text.style!.color;
      expect(inkOf('Player'), inkOf('Dashboard'), reason: 'the same words as the side bar');
      // And the design's values, apart from the code that picks them.
      final scheme = Theme.of(tester.element(find.text('Player'))).colorScheme;
      final (fill, ink, edge) = switch (look) {
        ButtonLook.classic => (scheme.primary.withValues(alpha: 0.14), scheme.primary, null),
        ButtonLook.glass => (Colors.white.withValues(alpha: 0.26), scheme.onSurface, Colors.white),
        ButtonLook.spotlight => (scheme.primary.withValues(alpha: 0.16), scheme.primary, null),
      };
      expectColor(rowDecoration.color!, fill, reason: 'the chosen ground');
      expectColor(inkOf('Player')!, ink, reason: 'the chosen words');
      // Rows keep their corners; only the side bar is a pill.
      expect(rowDecoration.borderRadius, BorderRadius.circular(look == ButtonLook.classic ? 12 : 14));
      final rowEdge = ((row.foregroundDecoration! as BoxDecoration).border! as Border).top.color;
      if (edge == null) {
        expect(rowEdge.a, 0, reason: 'no edge');
      } else {
        expect(rowEdge.a, greaterThan(0.3), reason: "glass's chosen pane has its light edge");
        expect(rowEdge.r, closeTo(1, 0.01));
      }
    });
  }

  testWidgets('a picker row reacts to the mouse as a whole row and opens its choices', (tester) async {
    String? picked;
    await pumpRow(
      tester,
      SettingsListTileEnum(
        label: const Text('Subtitle mode'),
        current: 'None',
        itemBuilder: (context) => [
          for (final name in ['None', 'Always'])
            ItemActionButton(selected: name == 'None', label: Text(name), action: () => picked = name),
        ],
      ),
      width: 900,
      input: InputDevice.pointer,
    );
    final rowButton = find.byType(LookButton).first;
    await hover(tester, find.text('Subtitle mode'));
    final data = ButtonLookData.of(tester.element(find.text('Subtitle mode')));
    expectColor(fillOf(tester, rowButton), data.hoverWash, reason: 'the row washes under the mouse');
    await tester.tap(find.text('Subtitle mode'));
    await tester.pumpAndSettle();
    expect(find.text('Always'), findsOneWidget, reason: 'the row opened the choices');
    await tester.tap(find.text('Always'));
    await tester.pumpAndSettle();
    expect(picked, 'Always');
  });

  testWidgets('a picker row with a finger opens its choices from anywhere on it', (tester) async {
    await pumpRow(
      tester,
      SettingsListTileEnum(
        label: const Text('Subtitle mode'),
        current: 'None',
        itemBuilder: (context) => [
          for (final name in ['None', 'Always']) ItemActionButton(label: Text(name), action: () {}),
        ],
      ),
    );
    await tester.tap(find.text('Subtitle mode'));
    await tester.pumpAndSettle();
    expect(find.text('Always'), findsOneWidget);
  });

  testWidgets('a tooltip on screen takes new content without marking the overlay mid-build', (tester) async {
    final label = ValueNotifier('Dashboard');
    addTearDown(label.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ValueListenableBuilder(
            valueListenable: label,
            builder: (context, value, _) =>
                CustomTooltip(tooltipContent: Text('tip $value'), child: const SizedBox(width: 48, height: 48)),
          ),
        ),
      ),
    );
    await hover(tester, find.byType(SizedBox).last);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('tip Dashboard'), findsOneWidget);
    label.value = 'Search';
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('tip Search'), findsOneWidget);
  });

  testWidgets('glass: a focused settings row takes the focus pane and grows; a tinted row keeps its tint', (
    tester,
  ) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    const tint = Color(0x5500FF00);
    await pumpRow(
      tester,
      Column(
        children: [
          SettingsListTile(label: const Text('Password'), autoFocus: true, onTap: () {}),
          LookButton(role: LookRole.row, fill: tint, onTap: () {}, child: const Text('Moving')),
        ],
      ),
      width: 900,
      input: InputDevice.dPad,
    );
    final look = ButtonLookData.of(tester.element(find.text('Password')));
    final settingsRow = find.byType(LookButton).first;
    expect(FocusManager.instance.primaryFocus?.context, isNotNull);
    expectColor(fillOf(tester, settingsRow), look.focusFill, reason: 'the focus pane');
    expect(
      find.descendant(
        of: settingsRow,
        matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_PaintScale'),
      ),
      findsWidgets,
    );
    final rowWidget = tester.widget<LookButton>(settingsRow);
    expect(rowWidget.focusScale, look.focusScale, reason: 'a settings row grows under the glow');
    // Over to the tinted row.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expectColor(fillOf(tester, find.byType(LookButton).last), tint, reason: 'its own tint, not the focus pane');
  });

  testWidgets('a picker row with one choice is still a stop for the remote', (tester) async {
    await pumpRow(
      tester,
      Column(
        children: [
          SettingsListTile(label: const Text('Above'), autoFocus: true, onTap: () {}),
          SettingsListTileEnum(
            label: const Text('Only one'),
            current: 'Single',
            itemBuilder: (context) => [ItemActionButton(label: const Text('Single'), action: () {})],
          ),
        ],
      ),
      width: 900,
      input: InputDevice.dPad,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final focused = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.ancestor(of: find.byElementPredicate((e) => e == focused), matching: find.byType(SettingsListTileEnum)),
      findsOneWidget,
    );
  });
}
