// A field on a page that another page is opened over: it lets go of the
// focus and does not take it back, or bring the keyboard, when its page is on
// top again. A covered page hands its last focus back once it is on top, and
// on a phone a field handed it opened the keyboard on the way back.
//
// The box round the field is not shut out: a remote's selection that was on
// it comes back to it.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import 'dpad/dpad_walk.dart';

Future<NavigatorState> _pumpField(WidgetTester tester, InputDevice input, TextFieldFocusTrigger trigger) async {
  late NavigatorState navigator;
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: dpadLayout(const Size(412, 915)).copyWith(inputDevice: input, television: input == InputDevice.dPad),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              navigator = Navigator.of(context);
              return Scaffold(
                body: OutlinedTextField(placeHolder: 'Search', focusTrigger: trigger),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return navigator;
}

Future<void> _push(NavigatorState navigator, WidgetTester tester) async {
  navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Item'))));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a covered field does not take the focus back', (tester) async {
    final trigger = TextFieldFocusTrigger();
    addTearDown(trigger.dispose);
    final navigator = await _pumpField(tester, InputDevice.touch, trigger);
    final editable = find.byType(EditableText, skipOffstage: false);

    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue, reason: 'typing');

    await _push(navigator, tester);
    tester.testTextInput.log.clear();
    // Asked for while covered, as the Search tab asks: not taken.
    trigger.request();
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isFalse, reason: 'covered, and took the focus');

    navigator.pop();
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isFalse, reason: 'handed the focus back');
    expect(
      tester.testTextInput.log.where((call) => call.method == 'TextInput.show'),
      isEmpty,
      reason: 'the keyboard came up on the way back',
    );

    // On top again, it is asked and takes it.
    trigger.request();
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
  });

  testWidgets('a remote finds the field\'s box again on the way back', (tester) async {
    final trigger = TextFieldFocusTrigger();
    addTearDown(trigger.dispose);
    final navigator = await _pumpField(tester, InputDevice.dPad, trigger);
    trigger.request();
    await tester.pumpAndSettle();
    final box = FocusManager.instance.primaryFocus;
    expect(box?.context?.findAncestorWidgetOfExactType<OutlinedTextField>(), isNotNull, reason: 'on the box');
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isFalse);

    await _push(navigator, tester);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(box), reason: 'the remote lost its place');
  });
}
