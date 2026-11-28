// Adding an account by remote: the server step, the code and the password.

import 'package:flutter/material.dart';

import 'package:chopper/chopper.dart' as chopper;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/login_screen_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/discovery_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/login/login_screen_credentials.dart';
import 'package:chudder/screens/login/login_user_grid.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import '../helpers/look_capture.dart';
import 'dpad_walk.dart';

class _QuickConnectApi extends FakeJellyfinOpenApi {
  @override
  Future<chopper.Response<QuickConnectResult>> quickConnectInitiatePost() async =>
      chopper.Response(http.Response('', 200), const QuickConnectResult(code: '482913', secret: 's'));

  @override
  Future<chopper.Response<QuickConnectResult>> quickConnectConnectGet({required String? secret}) async =>
      chopper.Response(http.Response('', 200), const QuickConnectResult(authenticated: false, secret: 's'));
}

class _Service extends JellyService {
  _Service(Ref ref) : super(ref, _QuickConnectApi());

  @override
  JellyfinOpenApi get api => _QuickConnectApi();
}

class _Api extends JellyApi {
  @override
  JellyService build() => _Service(ref);
}

class _Auth extends AuthNotifier {
  _Auth(super.ref, LoginScreenModel preset) {
    state = preset;
  }
}

class _Discovery extends ServerDiscovery {
  @override
  Stream<List<DiscoveryInfo>> build() => Stream.value(const [
    DiscoveryInfo(id: 'a', name: 'Living room', address: 'http://192.168.1.20:8096', endPointAddress: null),
  ]);
}

final _server = ServerLoginModel(
  tempCredentials: CredentialsModel.internal(url: 'https://media.example.com', serverName: 'Home Media'),
  hasQuickConnect: true,
);

Future<void> _open(WidgetTester tester, LoginScreenModel state) async {
  await loadLookCaptureFonts(tester);
  SharedPreferences.setMockInitialValues({});
  await pumpDpad(
    tester,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
      authProvider.overrideWith((ref) => _Auth(ref, state)),
      jellyApiProvider.overrideWith(_Api.new),
      serverDiscoveryProvider.overrideWith(_Discovery.new),
    ],
    child: const SingleChildScrollView(child: LoginScreenCredentials()),
  );
}

Future<void> _close(WidgetTester tester) async {
  // Lets the code panel's poll timer go.
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  testWidgets('server step: address, connect, found servers and auth link', (tester) async {
    await _open(tester, LoginScreenModel(screen: LoginScreenType.login));
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(LoginScreenCredentials));
    walk.expectAllReachable(within: find.byType(LoginScreenCredentials));
    await _close(tester);
  });

  testWidgets('code step: the code, a new one, the password route and change server', (tester) async {
    await _open(tester, LoginScreenModel(screen: LoginScreenType.code, serverLoginModel: _server));
    expect(find.text('482913'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(LoginScreenCredentials));
    // The remote starts on the first thing there is to press, not on the
    // code, which is only to read and is no stop at all.
    walk.expectStartsInside(find.ancestor(of: find.text('Use a password instead'), matching: find.byType(LookButton)));
    final codeStops = walk.reached.where((node) {
      final context = node.context;
      if (context == null || !context.mounted) return false;
      return find
          .descendant(of: find.byElementPredicate((e) => identical(e, context)), matching: find.text('482913'))
          .evaluate()
          .isNotEmpty;
    });
    expect(codeStops, isEmpty, reason: 'the code is not a stop for the remote');
    walk.expectAllReachable(within: find.byType(LoginScreenCredentials));
    await _close(tester);
  });

  testWidgets('password step: fields, sign in, advanced and back to the code', (tester) async {
    await _open(tester, LoginScreenModel(screen: LoginScreenType.code, serverLoginModel: _server));
    await tester.tap(find.text('Use a password instead'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.text('Use a code instead'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(LoginScreenCredentials));
    await _close(tester);
  });

  testWidgets('saved accounts: every profile by remote, starting on the last one used', (tester) async {
    await loadLookCaptureFonts(tester);
    SharedPreferences.setMockInitialValues({});
    AccountModel account(String id, String name, int day) => AccountModel(
      name: name,
      id: id,
      avatar: '',
      lastUsed: DateTime(2026, 11, day),
      credentials: CredentialsModel.internal(url: 'https://media.example.com', serverName: 'Home Media', token: 't'),
    );
    final opened = <String>[];
    await pumpDpad(
      tester,
      overrides: [sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
      child: Center(
        child: LoginUserGrid(
          users: [account('a', 'Jamie', 1), account('b', 'Robin', 3), account('c', 'Kids', 2)],
          onPressed: (user) => opened.add(user.name),
        ),
      ),
    );
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.ancestor(of: find.text('Robin'), matching: find.byType(LookButton)));
    walk.expectAllReachable(within: find.byType(LoginUserGrid));
    for (final name in ['Jamie', 'Robin', 'Kids']) {
      expect(
        walk.reached.any((node) =>
            node.context?.mounted == true &&
            find
                .descendant(of: find.byElementPredicate((e) => identical(e, node.context)), matching: find.text(name))
                .evaluate()
                .isNotEmpty),
        isTrue,
        reason: '$name is a stop',
      );
    }
    // One server among them: no server line under each name.
    expect(find.text('Home Media'), findsNothing);
  });
}
