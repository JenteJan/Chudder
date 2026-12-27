// Every back key goes back: Escape, a remote's back, a browser key and a
// gamepad's B as well as Backspace. In a text field they step out of the field
// before they leave the page, and a search is emptied first; Backspace keeps
// deleting. A panel under a chip closes before the page goes. On Android the system's own back keys are left to the system,
// which brings them through the router and the app's exit at the root.

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/settings/settings_search.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/anchored_popover.dart';
import 'package:chudder/widgets/shared/back_intent_dpad.dart';

import 'dpad_walk.dart';

final _navigator = GlobalKey<NavigatorState>();

Future<void> _pumpApp(WidgetTester tester, {InputDevice input = InputDevice.pointer}) async {
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: dpadLayout(const Size(1600, 900)).copyWith(inputDevice: input, television: false, isDesktop: true),
        child: MaterialApp(
          navigatorKey: _navigator,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          // Above the navigator, as the app's own.
          builder: (context, child) => BackIntentDpad(onBack: () => _navigator.currentState!.maybePop(), child: child!),
          home: const Scaffold(body: Text('Home')),
        ),
      ),
    ),
  );
}

Future<void> _push(WidgetTester tester, Widget page) async {
  _navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: page)));
  await tester.pumpAndSettle();
}

/// Something on the page to hold the selection, the way a button would.
Widget _button() => TextButton(autofocus: true, onPressed: () {}, child: const Text('Button'));

/// A key down and up, handed to the keyboard as the engine would hand it.
/// The simulator knows a remote's back and a gamepad's B on no platform's
/// raw keyboard, so these skip it.
Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  final physical = key == LogicalKeyboardKey.gameButtonB
      ? PhysicalKeyboardKey.gameButtonB
      : PhysicalKeyboardKey.browserBack;
  // The message the focus system is handed; deprecated only for the raw
  // events it can also carry, which these are not.
  // ignore: deprecated_member_use
  final handle = ServicesBinding.instance.keyEventManager.keyMessageHandler!;
  // ignore: deprecated_member_use
  handle(KeyMessage([KeyDownEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero)], null));
  // ignore: deprecated_member_use
  handle(KeyMessage([KeyUpEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero)], null));
  await tester.pump();
}

/// A click of the mouse's back button, over the field.
Future<void> _mouseBack(WidgetTester tester) async {
  await tester.tap(find.byType(TextField), buttons: kBackMouseButton, kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
}

bool _typing() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context != null &&
      (context.widget is EditableText || context.findAncestorWidgetOfExactType<EditableText>() != null);
}

void main() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

  for (final key in [LogicalKeyboardKey.goBack, LogicalKeyboardKey.browserBack, LogicalKeyboardKey.gameButtonB]) {
    testWidgets('${key.debugName} leaves the page', (tester) async {
      await _pumpApp(tester);
      await _push(tester, _button());
      await _press(tester, key);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    }, variant: desktop);
  }

  for (final key in [LogicalKeyboardKey.escape, LogicalKeyboardKey.backspace]) {
    testWidgets('${key.debugName} leaves the page', (tester) async {
      await _pumpApp(tester);
      await _push(tester, _button());
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
    }, variant: desktop);
  }

  testWidgets('a key that is not back does nothing', (tester) async {
    await _pumpApp(tester);
    await _push(tester, _button());
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsNothing);
  }, variant: desktop);

  testWidgets('in a search: Backspace deletes, Escape empties it, then leaves the field, then the page', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final heard = <String>[];
    await _pumpApp(tester);
    await _push(tester, SettingsSearchField(controller: controller, onChanged: heard.add));
    await tester.enterText(find.byType(TextField), 'dark');
    await tester.pump();
    expect(_typing(), isTrue);
    // The caret at the end: a field on a desktop selects all it holds when
    // it takes the selection, and Backspace would delete the lot.
    controller.selection = const TextSelection.collapsed(offset: 4);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(controller.text, 'dar', reason: 'Backspace in a field deletes');
    expect(find.text('Home'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty, reason: 'back empties a search first');
    expect(heard.last, '', reason: 'the results never heard it was cleared');
    expect(_typing(), isTrue, reason: 'the field keeps the selection while it is emptied');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_typing(), isFalse, reason: 'back from the empty field steps out of it');
    expect(find.text('Home'), findsNothing, reason: 'and not off the page as well');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  }, variant: desktop);

  testWidgets("in a search, the mouse's back button empties it, then leaves the page", (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final heard = <String>[];
    await _pumpApp(tester);
    await _push(tester, SettingsSearchField(controller: controller, onChanged: heard.add));
    await tester.enterText(find.byType(TextField), 'dark');
    await tester.pump();
    expect(_typing(), isTrue);

    await _mouseBack(tester);
    expect(controller.text, isEmpty);
    expect(heard.last, '', reason: 'the results never heard it was cleared');
    expect(find.text('Home'), findsNothing);

    await _mouseBack(tester);
    expect(find.text('Home'), findsOneWidget);
  }, variant: desktop);

  testWidgets("in any other field the mouse's back button keeps the page and what was typed", (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pumpApp(tester);
    await _push(tester, TextField(controller: controller));
    await tester.enterText(find.byType(TextField), 'my server');
    await tester.pump();
    await _mouseBack(tester);
    expect(controller.text, 'my server');
    expect(find.text('Home'), findsNothing);
  }, variant: desktop);

  testWidgets('in any other field Escape steps out and keeps what was typed', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await _pumpApp(tester);
    await _push(tester, TextField(controller: controller));
    await tester.enterText(find.byType(TextField), 'my server');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_typing(), isFalse);
    expect(controller.text, 'my server');
    expect(find.text('Home'), findsNothing);
  }, variant: desktop);

  testWidgets('on a remote, stepping out of a field lands on the field itself', (tester) async {
    final wrapper = FocusNode(debugLabel: 'field');
    addTearDown(wrapper.dispose);
    await _pumpApp(tester, input: InputDevice.dPad);
    // The shape of the app's field on a pad: a stop of its own around the
    // text, which is kept out of the arrows' way.
    await _push(
      tester,
      Focus(
        focusNode: wrapper,
        child: const ExcludeFocusTraversal(child: TextField()),
      ),
    );
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, wrapper, reason: 'the arrows carry on from the field');
  }, variant: desktop);

  testWidgets('a panel the pointer opened closes on Escape, and the page stays', (tester) async {
    await _pumpApp(tester);
    await _push(
      tester,
      Column(
        children: [
          _button(),
          AnchoredPopover(
            anchorBuilder: (context, controller) =>
                TextButton(onPressed: controller.toggle, child: const Text('Sort by')),
            popoverBuilder: (context, controller) => const Text('Ascending'),
          ),
        ],
      ),
    );
    // Clicked open: the selection stays where it was, outside the panel.
    await tester.tap(find.text('Sort by'));
    await tester.pumpAndSettle();
    expect(find.text('Ascending'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Ascending'), findsNothing, reason: 'the panel closes');
    expect(find.text('Home'), findsNothing, reason: 'and the page stays');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  }, variant: desktop);

  testWidgets("on Android the system's back keys are left to the system", (tester) async {
    expect(defaultTargetPlatform, TargetPlatform.android);
    await _pumpApp(tester);
    await _push(tester, _button());
    for (final key in [LogicalKeyboardKey.goBack, LogicalKeyboardKey.gameButtonB]) {
      await _press(tester, key);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsNothing, reason: '${key.debugName} is the system back, through the router');
    }
    // A keyboard's Escape is not, and still goes back.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
