// Signing in: the server address step, the credentials step, and the saved
// accounts to pick from.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/login_screen_model.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/discovery_provider.dart';

import 'harness/screen_app.dart';

class _Discovery extends ServerDiscovery {
  @override
  Stream<List<DiscoveryInfo>> build() => Stream.value(const [
    DiscoveryInfo(id: 'a', name: 'Living room', address: 'http://192.168.1.20:8096', endPointAddress: null),
  ]);
}

void main() {
  final discovery = serverDiscoveryProvider.overrideWith(_Discovery.new);

  renderScreen('login_server', (r) async {
    await r.open('/login', signedIn: false, overrides: [discovery]);
    await r.capture('login_server');
  });

  renderScreen('login_credentials', (r) async {
    await r.open('/login', signedIn: false, overrides: [discovery]);
    final auth = r.container.read(authProvider.notifier);
    auth.state = auth.state.copyWith(
      screen: LoginScreenType.login,
      serverLoginModel: ServerLoginModel(
        tempCredentials: CredentialsModel.internal(url: 'https://media.example.com', serverName: 'Home Media'),
        hasQuickConnect: true,
      ),
    );
    await r.settle();
    await r.capture('login_credentials');
  });

  renderScreen('login_users', (r) async {
    final accounts = [
      screenAccount(),
      screenAccount().copyWith(name: 'Robin', id: 'u2'),
      screenAccount().copyWith(name: 'Kids', id: 'u3'),
    ];
    await r.open(
      '/login',
      signedIn: false,
      overrides: [discovery],
      prefs: {
        'loginCredentialsKey': [for (final a in accounts) jsonEncode(a)],
      },
    );
    expect(find.text('Robin'), findsOneWidget);
    await r.capture('login_users');
  });
}
