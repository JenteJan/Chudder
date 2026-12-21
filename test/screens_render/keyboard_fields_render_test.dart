// A form typed into on the app's keyboard: the field being typed into is
// never under the keyboard, an address gets its helpers, a password gets no
// suggestions but a key that shows it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/login_screen_model.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'harness/screen_app.dart';

Finder _pill(String label) => find.widgetWithText(LookButton, label);

/// The top of what the keyboard covers: its pills, else its keys.
double _keyboardTop(WidgetTester tester, Finder pill) =>
    tester.getRect(pill.evaluate().isEmpty ? find.byType(AlphaNumericKeyboard) : pill.first).top;

EditableText _editable(WidgetTester tester, int index) =>
    tester.widget<EditableText>(find.byType(EditableText).at(index));

Rect _fieldRect(WidgetTester tester, int index) =>
    tester.getRect(find.ancestor(of: find.byType(EditableText).at(index), matching: find.byType(TextField)).first);

void main() {
  renderScreen('keyboard_server_address', sizes: const [ScreenSize.tvSmall], (r) async {
    await r.open('/login', signedIn: false);
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 8);
    expect(isKeyboardOpen.value, isTrue);
    for (final helper in const ['https://', ':8096', '.local']) {
      expect(find.text(helper), findsOneWidget, reason: 'an address has its helpers');
    }
    await r.tester.tap(_pill('https://'));
    await r.settle(rounds: 4);
    expect(_editable(r.tester, 0).controller.text, 'https://');
    final field = _fieldRect(r.tester, 0);
    expect(
      field.bottom,
      lessThanOrEqualTo(_keyboardTop(r.tester, _pill('https://'))),
      reason: 'the address is above the keyboard',
    );
    await r.capture('keyboard_server_address');
  });

  renderScreen('keyboard_password', sizes: const [ScreenSize.tvSmall], (r) async {
    await r.open('/login', signedIn: false);
    final auth = r.container.read(authProvider.notifier);
    auth.state = auth.state.copyWith(
      screen: LoginScreenType.login,
      serverLoginModel: ServerLoginModel(
        tempCredentials: CredentialsModel(url: 'https://media.example.com', serverName: 'Home Media'),
        // The password form, not the code a television offers first.
        hasQuickConnect: false,
      ),
    );
    await r.settle();
    // Down to the password, by remote.
    final passwordBox = find.ancestor(
      of: find.byWidgetPredicate((w) => w is EditableText && w.obscureText),
      matching: find.byType(OutlinedTextField),
    );
    bool onPassword() {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      final box = passwordBox.evaluate().first;
      var inside = false;
      focused.visitAncestorElements((e) => !(inside = e == box));
      return inside;
    }

    for (var i = 0; i < 6 && !onPassword(); i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    expect(onPassword(), isTrue, reason: 'down reaches the password');
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 8);
    expect(isKeyboardOpen.value, isTrue);
    final password = find.byWidgetPredicate((w) => w is EditableText && w.obscureText);
    expect(password, findsOneWidget, reason: 'the password is hidden');
    expect(_pill('Show'), findsOneWidget, reason: 'a password has a key that shows it');
    expect(_pill('https://'), findsNothing);

    await r.tester.tap(find.text('t').last, warnIfMissed: false);
    await r.tester.tap(find.text('o').last, warnIfMissed: false);
    await r.settle(rounds: 4);
    final field = r.tester.getRect(find.ancestor(of: password, matching: find.byType(TextField)).first);
    expect(
      field.bottom,
      lessThanOrEqualTo(_keyboardTop(r.tester, _pill('Show'))),
      reason: 'the password is above the keyboard',
    );
    await r.capture('keyboard_password');

    await r.tester.tap(_pill('Show'));
    await r.settle(rounds: 4);
    expect(find.byWidgetPredicate((w) => w is EditableText && w.obscureText), findsNothing, reason: 'shown');
    expect(_pill('Hide'), findsOneWidget);
    expect(find.text('to'), findsOneWidget, reason: 'what was typed');
  });
}
