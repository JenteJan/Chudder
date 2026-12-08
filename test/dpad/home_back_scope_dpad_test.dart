// The back that closes the app from Home's first page asks twice on a
// television: the first puts up "Press Back again to close Chudder" - large,
// with a back arrow and a bar that empties as the time runs out - and leaves
// the remote's selection where it was; a second within four seconds closes.
// After four seconds, or after any other key, a back is a first one again. A
// phone still closes on the first, and a later tab still goes to the first tab.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/widgets/navigation_scaffold/components/home_back_scope.dart';
import 'package:chudder/widgets/shared/back_again_to_close.dart';

import 'dpad_walk.dart';

const _notice = 'Press Back again to close Chudder';

final _first = FocusNode(debugLabel: 'first');
final _second = FocusNode(debugLabel: 'second');

/// Home's first page at its root, with two things to select.
Future<int Function()> _pumpHome(
  WidgetTester tester, {
  required bool television,
  bool onFirstTab = true,
  Object? pageKey,
  VoidCallback? toFirstTab,
}) async {
  var closes = 0;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemNavigator.pop') closes++;
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  await pumpDpad(
    tester,
    overrides: [
      argumentsStateProvider.overrideWith((ref) => ArgumentsModel(htpcMode: television, leanBackMode: television)),
    ],
    child: HomeBackScope(
      onFirstTab: onFirstTab,
      atTabRoot: true,
      pageKey: pageKey,
      toFirstTab: toFirstTab ?? () {},
      child: Column(
        children: [
          TextButton(focusNode: _first, autofocus: true, onPressed: () {}, child: const Text('First')),
          TextButton(focusNode: _second, onPressed: () {}, child: const Text('Second')),
        ],
      ),
    ),
  );
  return () => closes;
}

/// A key as the engine hands it to the keyboard, where every listener hears
/// it. The simulator knows a remote's back on no platform's raw keyboard.
void _key(KeyEvent event) => HardwareKeyboard.instance.handleKeyEvent(event);

/// A remote's back as Android hands it over: the key first, which nothing
/// takes, and then the system's own back through the navigator.
Future<void> _back(WidgetTester tester) async {
  const physical = PhysicalKeyboardKey.browserBack;
  const logical = LogicalKeyboardKey.goBack;
  _key(const KeyDownEvent(physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero));
  _key(const KeyUpEvent(physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero));
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

/// How much of the time is left, as the notice's bar shows it.
double _left(WidgetTester tester) => tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value!;

/// Lets every notice run out, so no timer is left behind.
Future<void> _finish(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  test('the second back has four seconds', () {
    expect(BackAgainToClose.defaultWindow, const Duration(seconds: 4));
  });

  testWidgets('a television\'s first back says so, keeps the selection and does not close', (tester) async {
    final closes = await _pumpHome(tester, television: true);
    expect(_first.hasPrimaryFocus, isTrue);

    await _back(tester);

    expect(closes(), 0);
    expect(find.text(_notice), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back), findsOneWidget, reason: 'a back arrow beside the words');
    expect(_left(tester), greaterThan(0.85), reason: 'the bar starts full');
    expect(
      tester.getCenter(find.text(_notice)).dy,
      greaterThan(tvSize.height / 2),
      reason: 'at the bottom, over the home screen',
    );
    expect(_first.hasPrimaryFocus, isTrue, reason: 'the notice must not take the selection');

    await tester.pump(const Duration(seconds: 2));
    expect(_left(tester), closeTo(0.5, 0.15), reason: 'the bar empties with the time');
    await tester.pump(const Duration(milliseconds: 1500));
    expect(_left(tester), lessThan(0.2));
    expect(_first.hasPrimaryFocus, isTrue);
    await _finish(tester);
  }, variant: android);

  testWidgets('a second back within four seconds closes, and the notice goes with it', (tester) async {
    final closes = await _pumpHome(tester, television: true);

    await _back(tester);
    await tester.pump(const Duration(milliseconds: 3200));
    expect(find.text(_notice), findsOneWidget, reason: 'still up late in the window');
    await _back(tester);

    expect(closes(), 1);
    expect(find.text(_notice), findsNothing);
    await _finish(tester);
  }, variant: android);

  testWidgets('after four seconds a back is a first one again', (tester) async {
    final closes = await _pumpHome(tester, television: true);

    await _back(tester);
    await tester.pump(const Duration(milliseconds: 4100));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_notice), findsNothing, reason: 'the notice goes when the offer does');

    await _back(tester);
    expect(closes(), 0);
    expect(find.text(_notice), findsOneWidget);
    expect(_left(tester), greaterThan(0.85), reason: 'a new offer starts the bar full again');

    await _back(tester);
    expect(closes(), 1);
    await _finish(tester);
  }, variant: android);

  testWidgets('any other key takes the offer back', (tester) async {
    final closes = await _pumpHome(tester, television: true);

    await _back(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_second.hasPrimaryFocus, isTrue, reason: 'the key still does what it does');
    expect(find.text(_notice), findsNothing);

    await _back(tester);
    expect(closes(), 0);
    expect(find.text(_notice), findsOneWidget);
    await _finish(tester);
  }, variant: android);

  testWidgets('another page takes the offer back, with its notice', (tester) async {
    await _pumpHome(tester, television: true, pageKey: 'home');

    await _back(tester);
    expect(find.text(_notice), findsOneWidget);

    final closes = await _pumpHome(tester, television: true, pageKey: 'library');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(_notice), findsNothing);

    await _back(tester);
    expect(closes(), 0, reason: 'a back on the new page is a first one');
    expect(find.text(_notice), findsOneWidget);
    await _finish(tester);
  }, variant: android);

  testWidgets('a phone closes on the first back', (tester) async {
    final closes = await _pumpHome(tester, television: false);

    await _back(tester);

    expect(closes(), 1);
    expect(find.text(_notice), findsNothing);
    await _finish(tester);
  }, variant: android);

  testWidgets('on a later tab a television\'s back goes to the first tab', (tester) async {
    var toFirst = 0;
    final closes = await _pumpHome(tester, television: true, onFirstTab: false, toFirstTab: () => toFirst++);

    await _back(tester);

    expect(toFirst, 1);
    expect(closes(), 0);
    expect(find.text(_notice), findsNothing);
    await _finish(tester);
  }, variant: android);
}
