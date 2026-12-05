// The Search tab on a television, typed into on the app's own keyboard.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/widgets/keyboard/slide_in_keyboard.dart';

import 'harness/screen_app.dart';

Future<void> _typeThe(ScreenRender r) async {
  await r.open('/search');
  await press(r, LogicalKeyboardKey.select);
  await r.settle(rounds: 8);
  expect(isKeyboardOpen.value, isTrue, reason: 'OK on the field opens the keyboard');
  for (final key in ['t', 'h', 'e']) {
    await r.tester.tap(find.text(key).last, warnIfMissed: false);
    await r.tester.pump(const Duration(milliseconds: 120));
  }
  await r.settle(rounds: 16);
}

void main() {
  // The results beside the keyboard follow the typing, and the lines over
  // the keys are things to open, with their pictures.
  renderScreen('search_keyboard', sizes: const [ScreenSize.tv], (r) async {
    await _typeThe(r);
    expect(find.text('Deep Field'), findsNothing, reason: 'the grid is the search so far, without pressing done');
    expect(find.text('The Night Ferry'), findsWidgets);
    expect(find.text('Series · 2019'), findsWidgets, reason: 'a suggestion says what it is');
    await r.capture('search_keyboard_typed');

    // Right along the top row and off its end: on to the first result.
    await press(r, LogicalKeyboardKey.arrowRight, 6);
    await r.settle(rounds: 8);
    expect(isKeyboardOpen.value, isFalse, reason: 'right off the keys leaves the keyboard');
    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);
    expect(focused!.rect.width, lessThan(400), reason: 'a poster, not the field');
    // Below the field, by its own place: the focused poster is brought up to
    // rest under the bar, so a fixed line would only hold before it moves.
    final field = r.tester.getRect(find.byType(EditableText).first);
    expect(focused.rect.top, greaterThan(field.bottom), reason: 'the selection is in the results, not on the field');
    await r.capture('search_keyboard_to_results');
  });

  // Up from the keys onto a suggestion, OK: the thing itself opens.
  renderScreen('search_keyboard_pick', sizes: const [ScreenSize.tv], (r) async {
    await _typeThe(r);
    await press(r, LogicalKeyboardKey.arrowUp);
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 12);
    expect(isKeyboardOpen.value, isFalse);
    expect(r.router.currentUrl, contains('details'));
  });
}
