// The skip lengths save as they are typed, without Enter. The account takes
// each change at once and writes to the server once typing stops: one round
// trip for the last value rather than one per digit.

import 'package:flutter/material.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/input_fields.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import 'dpad/dpad_walk.dart';

class _Service implements JellyService {
  final written = <UserSettings>[];

  @override
  Future<Response<dynamic>> setCustomConfig(UserSettings currentSettings) async {
    written.add(currentSettings);
    return Response<dynamic>(http.Response('', 204), null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _Me extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'me',
    id: 'me',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel.internal(),
    userSettings: UserSettings(),
  );
}

void main() {
  testWidgets('the skip lengths reach the server once, a second after the last change', (tester) async {
    final service = _Service();
    final container = ProviderContainer(
      overrides: [jellyApiProvider.overrideWith(() => _Api(service)), userProvider.overrideWith(_Me.new)],
    );
    addTearDown(container.dispose);
    final user = container.read(userProvider.notifier);

    // "2", "25": a digit at a time.
    user.setBackwardSpeed(2);
    expect(container.read(userProvider)?.userSettings?.skipBackDuration, const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    user.setBackwardSpeed(25);
    user.setForwardSpeed(45);
    await tester.pump(const Duration(milliseconds: 900));
    expect(service.written, isEmpty, reason: 'still typing');

    await tester.pump(const Duration(milliseconds: 200));
    expect(service.written, hasLength(1));
    expect(service.written.single.skipBackDuration, const Duration(seconds: 25));
    expect(service.written.single.skipForwardDuration, const Duration(seconds: 45));
  });

  testWidgets('a number field reports each change as it is typed', (tester) async {
    final heard = <int?>[];
    // With a keyboard to type on; a remote types through the app's own
    // keyboard, which reports each key the same way.
    await tester.pumpWidget(
      ProviderScope(
        child: AdaptiveLayout(
          data: dpadLayout(const Size(1600, 900)).copyWith(inputDevice: InputDevice.pointer, television: false, isDesktop: true),
          child: MaterialApp(
            home: Scaffold(
              body: Center(child: IntInputField(value: 10, onChanged: heard.add)),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '15');
    await tester.enterText(find.byType(TextField), '');
    expect(heard, [15, null]);
  });
}
