// The app's own keyboard on a computer: a controller's OK on a field opens
// it, as a remote's does on a television; a keyboard's arrows and Enter put
// the caret in the field, where the keyboard itself types - unless the
// keyboard with the arrow keys was asked for.

// The focus system's own message, as back_keys_test hands it a gamepad's key.
// ignore_for_file: deprecated_member_use

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';

import 'harness/screen_app.dart';

const _desk = [ScreenSize.deskPad];

FocusNode? get _focus => FocusManager.instance.primaryFocus;

/// The caret is in a text: an EditableText's own node has the focus.
bool get _typing =>
    find.byType(EditableText).evaluate().any((element) => (element.widget as EditableText).focusNode.hasPrimaryFocus);

bool get _onFieldBox {
  final context = _focus?.context;
  if (context == null || _typing) return false;
  final fields = find.byType(OutlinedTextField).evaluate().toSet();
  var inside = false;
  context.visitAncestorElements((element) => !(inside = fields.contains(element)));
  return inside;
}

/// A gamepad's A, as Android hands one over (a Chromebook or a tablet in a
/// desk-sized window): on no keyboard, from a gamepad. Windows, macOS and
/// Linux hand Flutter no controller keys; a controller there arrives through
/// a mapper as a keyboard's arrows and Enter, which is what
/// desk_keyboard_arrows_asked covers. The simulator knows no gamepad on any
/// platform's raw keyboard, so the focus system is handed the key the way the
/// engine would. The harness has no InputDetector: the layout here never
/// hears the key, the stale-layout case the field has to handle.
Future<void> _gamepadA(ScreenRender r) async {
  final handle = ServicesBinding.instance.keyEventManager.keyMessageHandler!;
  const physical = PhysicalKeyboardKey.gameButtonA;
  const logical = LogicalKeyboardKey.gameButtonA;
  handle(
    const KeyMessage([
      KeyDownEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: Duration.zero,
        deviceType: ui.KeyEventDeviceType.gamepad,
      ),
    ], null),
  );
  handle(
    const KeyMessage([
      KeyUpEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: Duration.zero,
        deviceType: ui.KeyEventDeviceType.gamepad,
      ),
    ], null),
  );
  await r.settle(rounds: 8);
}

/// Onto the search field's box with the arrows: down out of the text, up
/// back onto the box (the text is not a stop of its own).
Future<void> _toFieldBox(ScreenRender r) async {
  await press(r, LogicalKeyboardKey.arrowDown);
  for (var i = 0; i < 6 && !_onFieldBox; i++) {
    await press(r, LogicalKeyboardKey.arrowUp);
  }
  expect(_onFieldBox, isTrue, reason: 'the arrows reach the field');
}

void main() {
  renderScreen('desk_keyboard_gamepad', sizes: const [ScreenSize.deskPad, ScreenSize.deskPadLarge], (r) async {
    await r.open('/search');
    await _toFieldBox(r);
    await _gamepadA(r);
    expect(isKeyboardOpen.value, isTrue, reason: 'a controller\'s OK opens the app\'s keyboard on a computer');
    final keys = r.tester.getRect(find.byType(AlphaNumericKeyboard));
    final window = Offset.zero & r.size.size;
    expect(window.contains(keys.topLeft) && window.contains(keys.bottomRight - const Offset(1, 1)), isTrue);
    // Clear of the window's buttons along the top.
    expect(keys.top, greaterThan(defaultTitleBarHeight));
    final field = r.tester.getRect(find.byType(TextField).first);
    expect(field.bottom, lessThanOrEqualTo(keys.top), reason: 'the field stays above the keys');
    // A desk's keys keep their 1280 x 720 size on a bigger window.
    expect(KeyboardMetrics.of(r.tester.element(find.byType(AlphaNumericKeyboard))).keyHeight, lessThanOrEqualTo(46));
    await r.capture('desk_keyboard_gamepad');
  });

  renderScreen('desk_keyboard_arrows_type', sizes: _desk, (r) async {
    await r.open('/search');
    await _toFieldBox(r);
    await press(r, LogicalKeyboardKey.enter);
    expect(isKeyboardOpen.value, isFalse, reason: 'a keyboard\'s Enter does not open the app\'s keys');
    expect(_typing, isTrue, reason: 'the caret is in the field, for the keyboard to type');
    final field = r.tester.widget<EditableText>(find.byType(EditableText).first);
    expect(field.readOnly, isFalse);

    // A controller's OK with the caret in the field: the controller cannot
    // type there, so the app's keys.
    await _gamepadA(r);
    expect(isKeyboardOpen.value, isTrue);
  });

  renderScreen('desk_keyboard_arrows_asked', sizes: _desk, (r) async {
    await r.open('/search', settings: (s) => s.copyWith(keyboardWithArrowKeys: true));
    await _toFieldBox(r);
    await press(r, LogicalKeyboardKey.enter);
    expect(isKeyboardOpen.value, isTrue, reason: 'asked for, the arrows and Enter open the app\'s keys too');
  });
}
