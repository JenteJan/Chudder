// A second window goes by a device id of its own (`<id>-2`). The server ties
// the WebSocket to a session by the Authorization header's DeviceId and
// ignores the `deviceId` query parameter, falling back to the device the
// token was issued to (measured on Jellyfin 12, chudder-lab
// tools/syncplay_probe/slot_device_id.py). On 674198ea the socket sent no
// header, so a second window's SyncPlay group lived in session `<id>-2`, its
// socket in session `<id>`, and nothing the group said ever reached it.
//
// The fake server below applies that rule; the app's own socket controller
// connects to it, and the session it lands in must be the one the app's
// requests name.

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/util/instance_slot.dart';

const _loginDeviceId = 'login-device';
const _token = 'token-1';

/// The DeviceId in a MediaBrowser Authorization header, or null.
String? _headerDeviceId(String? header) => header == null ? null : RegExp(r'DeviceId="([^"]*)"').firstMatch(header)?[1];

/// A Jellyfin that only knows how it picks a socket's session.
class _FakeJellyfin {
  late final HttpServer _server;
  final sessions = <String>[];

  Future<String> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      if (request.uri.path != '/socket' || !WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final token = request.uri.queryParameters['ApiKey'];
      if (token != _token) {
        request.response.statusCode = HttpStatus.unauthorized;
        await request.response.close();
        return;
      }
      // The header decides; without one, the token's own device.
      sessions.add(_headerDeviceId(request.headers.value('authorization')) ?? _loginDeviceId);
      await WebSocketTransformer.upgrade(request);
    });
    return 'http://${_server.address.address}:${_server.port}';
  }

  Future<void> close() => _server.close(force: true);
}

class _User extends User {
  _User(this.account);
  final AccountModel account;
  @override
  AccountModel? build() => account;
}

/// The Authorization header the app's REST requests carry.
final _restHeaderProvider = Provider<String>(
  (ref) => ref.read(userProvider)!.credentials.header(ref)['authorization']!,
);

void main() {
  // The controller looks at the app's lifecycle; the test binding would
  // answer every real connection with a 400, so its HTTP stand-in goes.
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late _FakeJellyfin server;

  setUp(() async => server = _FakeJellyfin());
  tearDown(() async {
    instanceSlot = 0;
    await server.close();
  });

  Future<({String rest, String socket})> connectAs(int slot) async {
    instanceSlot = slot;
    final url = await server.start();
    final account = AccountModel(
      name: 'me',
      id: 'user-me',
      avatar: '',
      lastUsed: DateTime(2026),
      credentials: CredentialsModel.internal(token: _token, url: url, deviceId: _loginDeviceId),
      policy: const UserPolicy(authenticationProviderId: '', passwordResetProviderId: ''),
    );
    final container = ProviderContainer(
      overrides: [userProvider.overrideWith(() => _User(account)), serverUrlProvider.overrideWith((ref) => url)],
    );
    addTearDown(container.dispose);
    final connected = Completer<void>();
    container.listen(jellyfinWebSocketControllerProvider, (_, state) {
      if (state == WebSocketConnectionState.connected && !connected.isCompleted) connected.complete();
    }, fireImmediately: true);
    await connected.future.timeout(const Duration(seconds: 5));
    return (rest: _headerDeviceId(container.read(_restHeaderProvider))!, socket: server.sessions.single);
  }

  test('the first window: socket and requests are one session', () async {
    final ids = await connectAs(0);
    expect(ids.rest, _loginDeviceId);
    expect(ids.socket, ids.rest);
  });

  test('a second window: the socket joins the session its requests name, not the login one', () async {
    final ids = await connectAs(1);
    expect(ids.rest, '$_loginDeviceId-2');
    expect(ids.socket, ids.rest);
  });
}
