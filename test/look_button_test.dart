// The one custom button, drawn three ways: the button looks' core. Every
// role builds in every look, the remote reaches it, and focus marks it the
// look's way - a ring, a glow, or lit up.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'helpers/look_capture.dart';

import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

Future<void> _pump(WidgetTester tester, ButtonLook look, Widget child) async {
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  await loadLookCaptureFonts(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Scaffold(body: Center(child: child)),
    ),
  );
  await lookCaptureAfter(tester, 'core');
}

BoxDecoration _fill(WidgetTester tester, Finder button) {
  final containers = tester.widgetList<AnimatedContainer>(
    find.descendant(of: button, matching: find.byType(AnimatedContainer)),
  );
  return containers.map((c) => c.decoration).whereType<BoxDecoration>().firstWhere((d) => d.color != null);
}

void main() {
  for (final look in ButtonLook.values) {
    group(look.name, () {
      testWidgets('every role builds and the remote reaches it', (tester) async {
        var pressed = 0;
        await _pump(
          tester,
          look,
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final role in LookRole.values)
                LookButton(role: role, onTap: () => pressed++, child: Text(role.name)),
            ],
          ),
        );
        expect(tester.takeException(), isNull);
        for (var n = 0; n < LookRole.values.length; n++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump(const Duration(milliseconds: 200));
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(pressed, 1, reason: 'the last role takes Enter');
      });

      testWidgets('focus marks it the look\'s way', (tester) async {
        final node = FocusNode();
        addTearDown(node.dispose);
        await _pump(
          tester,
          look,
          LookButton(role: LookRole.plain, focusNode: node, onTap: () {}, child: const Text('Cancel')),
        );
        final button = find.byType(LookButton);
        final before = _fill(tester, button).color;
        final rectBefore = tester.getRect(find.byType(LookButton));
        node.requestFocus();
        await tester.pump(const Duration(milliseconds: 300));
        final data = ButtonLookData.forLook(
          look,
          FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot).colorScheme,
        );
        // A ring or a glow is painted round it; a lit button lifts instead.
        final painted = tester
            .widgetList<CustomPaint>(find.descendant(of: button, matching: find.byType(CustomPaint)))
            .any((p) => p.foregroundPainter != null);
        final lifted = tester
            .widgetList<DecoratedBox>(find.descendant(of: button, matching: find.byType(DecoratedBox)))
            .map((d) => d.decoration)
            .whereType<BoxDecoration>()
            .any((d) => d.boxShadow?.isNotEmpty ?? false);
        expect(painted || lifted, isTrue, reason: 'a ring, a glow or a lift');
        // Grown in paint only: the box the remote and taps use does not move.
        expect(node.rect, rectBefore, reason: 'focus must not change where the button is');
        if (data.focusMark == FocusMark.light) {
          expect(_fill(tester, button).color, isNot(before), reason: 'lit up');
        }
      });

      testWidgets('focus handed to it on a touch screen marks nothing until a key is pressed', (tester) async {
        final node = FocusNode();
        addTearDown(node.dispose);
        addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
        await _pump(
          tester,
          look,
          LookButton(role: LookRole.plain, focusNode: node, onTap: () {}, child: const Text('More')),
        );
        FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
        await tester.tapAt(Offset.zero);
        final button = find.byType(LookButton);
        final before = _fill(tester, button).color;
        bool marked() =>
            tester
                .widgetList<CustomPaint>(find.descendant(of: button, matching: find.byType(CustomPaint)))
                .any((p) => p.foregroundPainter is LookFocusMarkPainter) ||
            _fill(tester, button).color != before;

        // What a menu does on closing: the selection back on its button.
        node.requestFocus();
        await tester.pump(const Duration(milliseconds: 300));
        expect(node.hasFocus, isTrue);
        expect(marked(), isFalse, reason: 'a tapped button does not stay lit');

        // A phone's own keys switch Flutter to keys, but steer nothing.
        await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
        await tester.pump(const Duration(milliseconds: 300));
        expect(FocusManager.instance.highlightMode, FocusHighlightMode.traditional);
        expect(marked(), isFalse, reason: 'a volume key is no remote');

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump(const Duration(milliseconds: 300));
        if (node.hasFocus) expect(marked(), isTrue, reason: 'the remote sees where it is');
      });
    });
  }
}
