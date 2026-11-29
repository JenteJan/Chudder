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
}
