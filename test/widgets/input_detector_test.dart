// The app's input detection: the arrow keys make the input a pad, and the
// pointer takes over again the moment it is used - without losing the click
// that brings it back.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/input_detector.dart';

Future<List<InputDevice>> _pump(WidgetTester tester, {required VoidCallback onPressed}) async {
  final seen = <InputDevice>[];
  await tester.pumpWidget(
    InputDetector(
      isDesktop: true,
      htpcMode: false,
      child: (input, _) {
        seen.add(input);
        return MaterialApp(
          home: Scaffold(
            body: Center(
              child: TextButton(onPressed: onPressed, child: const Text('press')),
            ),
          ),
        );
      },
    ),
  );
  return seen;
}

void main() {
  testWidgets('the first click after an arrow key presses the button', (tester) async {
    var presses = 0;
    final seen = await _pump(tester, onPressed: () => presses++);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(seen.last, InputDevice.dPad);

    // A click where the mouse already was: no movement ahead of it.
    await tester.tap(find.text('press'), kind: PointerDeviceKind.mouse, warnIfMissed: false);
    await tester.pump();
    expect(presses, 1, reason: 'the click that ended the pad was swallowed');
    expect(seen.last, InputDevice.pointer);
  });

  testWidgets('the first touch after an arrow key presses the button', (tester) async {
    var presses = 0;
    final seen = await _pump(tester, onPressed: () => presses++);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(seen.last, InputDevice.dPad);

    await tester.tap(find.text('press'), warnIfMissed: false);
    await tester.pump();
    expect(presses, 1, reason: 'the touch that ended the pad was swallowed');
    expect(seen.last, InputDevice.touch);
  });

  testWidgets('moving the mouse hands the app back to the pointer; a resting one does not', (tester) async {
    final seen = await _pump(tester, onPressed: () {});
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 10));
    addTearDown(mouse.removePointer);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(seen.last, InputDevice.dPad);
    // Nothing moves: still the pad.
    await tester.pump(const Duration(seconds: 1));
    expect(seen.last, InputDevice.dPad);

    await mouse.moveTo(const Offset(40, 40));
    await tester.pump();
    expect(seen.last, InputDevice.pointer, reason: 'moving the mouse did not end the pad');
  });

  testWidgets('a press after an arrow key is delivered once, not twice', (tester) async {
    var presses = 0;
    await _pump(tester, onPressed: () => presses++);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.tap(find.text('press'), kind: PointerDeviceKind.mouse, warnIfMissed: false);
    await tester.pump();
    await tester.tap(find.text('press'), kind: PointerDeviceKind.mouse, warnIfMissed: false);
    await tester.pump();
    expect(presses, 2);
  });
}
