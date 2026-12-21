// The remote's keyboard types where its caret is, and the arrows move it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';

import 'dpad/dpad_walk.dart';

Future<void> _press(WidgetTester tester, Finder key) async {
  await tester.tap(key);
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('keys type at the caret, arrows move it, backspace takes the letter before it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = TextEditingController(text: 'jelyfin');
    KeyboardOutcome? outcome;
    await pumpDpad(
      tester,
      overrides: [sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
      child: KeyboardHost(
        child: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async => outcome = await openKeyboard(context, controller, inputType: TextInputType.url),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await _press(tester, find.text('open'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(isKeyboardOpen.value, isTrue);

    final left = find.byIcon(Icons.chevron_left_rounded);
    final right = find.byIcon(Icons.chevron_right_rounded);
    expect(left, findsOneWidget);

    // jel|yfin -> jell|yfin
    for (var i = 0; i < 4; i++) {
      await _press(tester, left);
    }
    await _press(tester, find.text('l').first);
    expect(controller.text, 'jellyfin');
    expect(controller.selection.baseOffset, 4);

    // Past the end stays at the end; backspace there takes the last letter.
    for (var i = 0; i < 10; i++) {
      await _press(tester, right);
    }
    await _press(tester, find.byIcon(Icons.backspace_rounded));
    expect(controller.text, 'jellyfi');

    // An address gets its helpers as pills, typed at the caret.
    await _press(tester, find.text(':8096'));
    expect(controller.text, 'jellyfi:8096');

    // Shift is for one letter.
    await _press(tester, find.byIcon(Icons.keyboard_capslock_rounded));
    await _press(tester, find.text('N'));
    await _press(tester, find.text('n'));
    expect(controller.text, 'jellyfi:8096Nn');

    // The device keyboard closes the app's, for the field to take typing.
    await _press(tester, find.bySemanticsLabel('Use the device keyboard'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(outcome, isA<KeyboardUseDevice>());
    expect(isKeyboardOpen.value, isFalse);
  });

  testWidgets('the device keyboard from the app\'s: the field itself takes typing', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = TextEditingController();
    final field = FocusNode();
    addTearDown(field.dispose);
    await pumpDpad(
      tester,
      overrides: [sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
      child: KeyboardHost(
        child: Center(
          child: SizedBox(
            width: 400,
            child: OutlinedTextField(controller: controller, focusNode: field, autoFocus: true),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 300));
    expect(isKeyboardOpen.value, isTrue);
    await _press(tester, find.bySemanticsLabel('Use the device keyboard'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(isKeyboardOpen.value, isFalse);
    expect(field.hasFocus, isTrue, reason: 'the text itself has the selection');
    expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isFalse);
  });
}
