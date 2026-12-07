// A passing notice goes away by itself, whenever it was put up - a settings
// sync from another device stayed at the top of the phone for good when its
// time ran out while the app was in the background - and by a tap or a swipe;
// the same news again says the latest once; it keeps clear of the status bar
// and never takes a remote's selection.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import '../dpad/dpad_walk.dart';

const _phone = Size(412, 915);
const _statusBar = 48.0;

Future<BuildContext> _pumpApp(WidgetTester tester, {Size size = _phone, FocusNode? button}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  tester.view.padding = FakeViewPadding(top: _statusBar * tester.view.devicePixelRatio);
  addTearDown(tester.view.reset);
  late BuildContext home;
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: dpadLayout(size),
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              home = context;
              return Scaffold(
                body: Center(
                  child: TextButton(focusNode: button, autofocus: true, onPressed: () {}, child: const Text('Play')),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
  return home;
}

Finder _notice(String text) => find.text(text);

void main() {
  tearDown(() => FladderSnack().clearAll());

  testWidgets('goes away after its time', (tester) async {
    final context = await _pumpApp(tester);
    FladderSnack.show('Settings updated from Windows: Player', context: context);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(_notice('Settings updated from Windows: Player'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(_notice('Settings updated from Windows: Player'), findsNothing);
    expect(FladderSnack.openCount, 0);
  });

  testWidgets('put up while no frames are drawn, it is seen when they are, then goes', (tester) async {
    final context = await _pumpApp(tester);
    FladderSnack.show('Settings updated from Windows: Player', context: context);
    // The app in the background: time passes, nothing is built.
    await tester.binding.delayed(const Duration(seconds: 30));

    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(_notice('Settings updated from Windows: Player'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(_notice('Settings updated from Windows: Player'), findsNothing);
    expect(FladderSnack.openCount, 0);
  });

  testWidgets('the same news again says the latest once, and goes', (tester) async {
    final context = await _pumpApp(tester);
    for (var i = 1; i <= 5; i++) {
      FladderSnack.show('Settings updated ($i)', context: context, tag: #sync);
      await tester.pump(const Duration(seconds: 2));
    }
    expect(find.textContaining('Settings updated'), findsOneWidget);
    expect(_notice('Settings updated (5)'), findsOneWidget);
    expect(FladderSnack.openCount, 1);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Settings updated'), findsNothing);
    expect(FladderSnack.openCount, 0);
  });

  testWidgets('a tap takes it down', (tester) async {
    final context = await _pumpApp(tester);
    FladderSnack.show('Settings updated', context: context);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(_notice('Settings updated'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(_notice('Settings updated'), findsNothing);
    expect(FladderSnack.openCount, 0);
  });

  testWidgets('a swipe up takes it down', (tester) async {
    final context = await _pumpApp(tester);
    FladderSnack.show('Settings updated', context: context);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.fling(_notice('Settings updated'), const Offset(0, -300), 2000);
    await tester.pumpAndSettle();
    expect(find.byType(Dismissible), findsNothing);
    expect(FladderSnack.openCount, 0);
  });

  testWidgets('sits below the status bar, even where the app took the top padding off', (tester) async {
    tester.view.physicalSize = _phone * tester.view.devicePixelRatio;
    tester.view.padding = FakeViewPadding(top: _statusBar * tester.view.devicePixelRatio);
    addTearDown(tester.view.reset);
    late BuildContext home;
    await tester.pumpWidget(
      ProviderScope(
        child: AdaptiveLayout(
          data: dpadLayout(_phone),
          child: Builder(
            builder: (context) => MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: MaterialApp(
                home: Builder(
                  builder: (context) {
                    home = context;
                    return const Scaffold();
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    FladderSnack.show('Settings updated', context: home);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getRect(find.byType(Dismissible)).top, greaterThanOrEqualTo(_statusBar));
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a remote keeps its selection and never lands on it', (tester) async {
    final button = FocusNode();
    addTearDown(button.dispose);
    final context = await _pumpApp(tester, size: tvSize, button: button);
    await tester.pump();
    expect(button.hasPrimaryFocus, isTrue);

    FladderSnack.show('Settings updated', context: context);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(button.hasPrimaryFocus, isTrue);
    for (final key in [LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.tab]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      final inNotice =
          focused != null &&
          find.ancestor(of: find.byWidget(focused.widget), matching: find.byType(Dismissible)).evaluate().isNotEmpty;
      expect(inNotice, isFalse, reason: '$key moved the selection onto the notice');
    }

    await tester.pump(const Duration(seconds: 6));
    expect(_notice('Settings updated'), findsNothing);
  });
}
