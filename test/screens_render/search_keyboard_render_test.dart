// The Search tab on a television, typed into on the app's own keyboard: the
// results follow the typing, and the remote walks keys -> suggestions ->
// results and back.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/keyboard_layout_style.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';

import 'harness/screen_app.dart';

const _tv = [ScreenSize.tvSmall];

FocusNode? get _focus => FocusManager.instance.primaryFocus;

bool _focusInside(Finder within) {
  final context = _focus?.context;
  if (context == null) return false;
  final targets = within.evaluate().toSet();
  if (targets.contains(context)) return true;
  var inside = false;
  context.visitAncestorElements((element) {
    if (targets.contains(element)) inside = true;
    return !inside;
  });
  return inside;
}

bool get _onKeys => _focusInside(find.byType(AlphaNumericKeyboard));
bool get _onPill => _focus?.debugLabel?.startsWith('Keyboard pill') ?? false;
bool get _onField => _focusInside(find.byType(OutlinedTextField));

Future<void> _openKeyboard(ScreenRender r) async {
  await r.open('/search');
  await press(r, LogicalKeyboardKey.select);
  await r.settle(rounds: 8);
  expect(isKeyboardOpen.value, isTrue, reason: 'OK on the field opens the keyboard');
  expect(_onKeys, isTrue, reason: 'the selection starts on the keys');
}

Future<void> _type(ScreenRender r, String text) async {
  for (final key in text.split('')) {
    await r.tester.tap(
      find.descendant(of: find.byType(AlphaNumericKeyboard), matching: find.text(key)).first,
      warnIfMissed: false,
    );
    await r.tester.pump(const Duration(milliseconds: 60));
  }
  // The live search's wait, then its answer.
  await r.settle(rounds: 16);
}

void main() {
  // The results follow the typing without done, and the pills over the keys
  // are what the search matches.
  renderScreen('search_keyboard', sizes: _tv, (r) async {
    await _openKeyboard(r);
    await r.capture('search_keyboard_open');
    await _type(r, 'the');
    expect(find.text('Deep Field'), findsNothing, reason: 'the grid is the search so far, without pressing done');
    expect(find.text('The Night Ferry'), findsWidgets);
    final keyboard = r.tester.getRect(find.byType(AlphaNumericKeyboard));
    final field = r.tester.getRect(find.byType(TextField).first);
    expect(field.bottom, lessThanOrEqualTo(keyboard.top), reason: 'the field stays above the keyboard');
    await r.capture('search_keyboard_typed');

    // Up from the top row: the suggestions. Up again: the results, the keys
    // step aside and the suggestions stay.
    await press(r, LogicalKeyboardKey.arrowUp);
    expect(_onPill, isTrue, reason: 'up from the top key row is the suggestions');
    await press(r, LogicalKeyboardKey.arrowUp);
    await r.settle(rounds: 6);
    expect(_onPill || _onKeys || _onField, isFalse, reason: 'up from the suggestions is the results');
    expect(find.byType(AlphaNumericKeyboard), findsNothing, reason: 'the keys step aside');
    expect(isKeyboardOpen.value, isTrue, reason: 'the suggestions stay');
    await r.capture('search_keyboard_results');

    // Down past the results' bottom row: back on the suggestions and keys.
    for (var i = 0; i < 12 && !_onPill; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    expect(_onPill, isTrue, reason: 'down from the bottom row is the suggestions');
    expect(find.byType(AlphaNumericKeyboard), findsOneWidget, reason: 'the keys are back');
    await press(r, LogicalKeyboardKey.arrowDown);
    expect(_onKeys, isTrue);

    // Back closes the keyboard and keeps the search; the selection goes to
    // the results.
    await r.tester.binding.handlePopRoute();
    await r.settle(rounds: 8);
    expect(isKeyboardOpen.value, isFalse, reason: 'back closes the keyboard');
    expect(find.text('The Night Ferry'), findsWidgets, reason: 'back kept the search');
    expect(r.router.currentUrl, contains('search'), reason: 'the first back stays on the page');
    expect(_onField || _onKeys, isFalse, reason: 'the selection is on the results');

    // Back again is the page's own back, as without the keyboard: the
    // search empties first.
    await r.tester.binding.handlePopRoute();
    await r.settle(rounds: 8);
    expect(r.tester.widget<TextField>(find.byType(TextField).first).controller!.text, isEmpty);
  });

  // Up from the results to the field while the keys are stepped aside: OK on
  // the field brings them back, with what was typed.
  renderScreen('search_keyboard_field_again', sizes: _tv, (r) async {
    await _openKeyboard(r);
    await _type(r, 'the');
    await press(r, LogicalKeyboardKey.arrowUp, 2);
    expect(find.byType(AlphaNumericKeyboard), findsNothing);
    for (var i = 0; i < 6 && !_onField; i++) {
      await press(r, LogicalKeyboardKey.arrowUp);
    }
    expect(_onField, isTrue, reason: 'up reaches the field');
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 6);
    expect(find.byType(AlphaNumericKeyboard), findsOneWidget, reason: 'OK on the field brings the keys back');
    expect(_onKeys, isTrue);
    expect(r.tester.widget<TextField>(find.byType(TextField).first).controller!.text, 'the');
  });

  // The search key closes the keyboard; the selection goes to the results.
  renderScreen('search_keyboard_done', sizes: _tv, (r) async {
    await _openKeyboard(r);
    await _type(r, 'the');
    await r.tester.tap(
      find.descendant(of: find.byType(AlphaNumericKeyboard), matching: find.byIcon(IconsaxPlusLinear.search_normal_1)),
      warnIfMissed: false,
    );
    await r.settle(rounds: 12);
    expect(isKeyboardOpen.value, isFalse, reason: 'search closes the keyboard');
    expect(find.text('The Night Ferry'), findsWidgets);
    expect(_onField, isFalse, reason: 'the selection is on the results');
  });

  // Up from the keys onto a suggestion, OK: the thing itself opens.
  renderScreen('search_keyboard_pick', sizes: _tv, (r) async {
    await _openKeyboard(r);
    await _type(r, 'the');
    await press(r, LogicalKeyboardKey.arrowUp);
    expect(_onPill, isTrue);
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 12);
    expect(isKeyboardOpen.value, isFalse);
    expect(r.router.currentUrl, contains('details'));
  });

  // The QWERTY setting: the same grid, the letters a typewriter's way.
  renderScreen('search_keyboard_qwerty', sizes: _tv, (r) async {
    await r.open('/search', settings: (s) => s.copyWith(keyboardLayout: KeyboardLayoutStyle.qwerty));
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 8);
    final q = r.tester.getRect(find.text('q'));
    final w = r.tester.getRect(find.text('w'));
    final a = r.tester.getRect(find.text('a'));
    expect(w.left, greaterThan(q.left));
    expect(a.top, greaterThan(q.top), reason: 'a is on the row under q');
    await r.capture('search_keyboard_qwerty');
  });
}
