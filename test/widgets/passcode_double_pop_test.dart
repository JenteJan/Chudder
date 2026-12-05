// The passcode dialog takes its fourth digit and goes. Its keyboard handler
// lives until the dialog has animated out, and a fifth digit typed quickly
// made a second code: the dialog popped again, taking the page under it, and
// the code was handed over twice.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/passcode_input.dart';

import '../dpad/dpad_walk.dart';

void main() {
  testWidgets('a fifth digit after the fourth does nothing', (tester) async {
    final codes = <String>[];
    final navigator = GlobalKey<NavigatorState>();
    await pumpDpad(
      tester,
      child: Navigator(
        key: navigator,
        onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => const Text('home')),
      ),
    );
    navigator.currentState!.push(MaterialPageRoute(builder: (_) => const Text('page under the dialog')));
    await tester.pumpAndSettle();
    showPassCodeDialog(tester.element(find.text('page under the dialog')), codes.add);
    await tester.pumpAndSettle();

    for (final digit in [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
    ]) {
      await tester.sendKeyEvent(digit);
    }
    await tester.pumpAndSettle();
    expect(find.text('page under the dialog'), findsOneWidget, reason: 'only the dialog went');
    expect(codes, ['1234']);
  });

  testWidgets('the numpad types a code as well as the row above the letters', (tester) async {
    final codes = <String>[];
    await pumpDpad(tester, child: const Text('page under the dialog'));
    showPassCodeDialog(tester.element(find.text('page under the dialog')), codes.add);
    await tester.pumpAndSettle();

    // Its labels read "Numpad 1" and so on, which the dialog used to parse as
    // no number at all.
    for (final digit in [
      LogicalKeyboardKey.numpad9,
      LogicalKeyboardKey.digit0,
      LogicalKeyboardKey.numpad0,
      LogicalKeyboardKey.numpad7,
    ]) {
      await tester.sendKeyEvent(digit);
    }
    await tester.pumpAndSettle();
    expect(codes, ['9007']);
  });
}
