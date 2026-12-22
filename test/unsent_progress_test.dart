// A playback position the server could not be told is kept on the device and
// sent when it can be reached again, unless something newer is there by then.

import 'package:chopper/chopper.dart' as chopper;
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/unsent_progress_provider.dart';
import 'package:chudder/providers/user_provider.dart';

int _ticks(Duration position) => position.inMicroseconds * 10;

class _Server extends FakeJellyfinOpenApi {
  /// Null is a server that cannot be reached.
  int? status = 200;
  DateTime? lastPlayed;
  final List<String> told = [];

  Future<chopper.Response<T>> _answer<T>(T? body, [String? what]) async {
    final status = this.status;
    if (status == null) throw http.ClientException('no route to host');
    if (status < 300 && what != null) told.add(what);
    return chopper.Response(http.Response('', status), status < 300 ? body : null);
  }

  @override
  Future<chopper.Response<BaseItemDto>> itemsItemIdGet({String? userId, required String? itemId}) => _answer(
    BaseItemDto(
      id: itemId,
      runTimeTicks: _ticks(const Duration(hours: 2)),
      userData: UserItemDataDto(itemId: itemId, key: 'k', lastPlayedDate: lastPlayed),
    ),
  );

  @override
  Future<chopper.Response> sessionsPlayingStoppedPost({required PlaybackStopInfo? body}) =>
      _answer<dynamic>(null, 'stop ${body?.itemId}');

  @override
  Future<chopper.Response> sessionsPlayingProgressPost({required PlaybackProgressInfo? body}) =>
      _answer<dynamic>(null, 'progress ${body?.itemId}');

  @override
  Future<chopper.Response<UserItemDataDto>> userItemsItemIdUserDataPost({
    String? userId,
    required String? itemId,
    required UpdateUserItemDataDto? body,
  }) => _answer(
    UserItemDataDto(itemId: itemId, key: 'k', playbackPositionTicks: body?.playbackPositionTicks),
    'saved $itemId ${Duration(microseconds: body!.playbackPositionTicks! ~/ 10).inMinutes}',
  );

  @override
  Future<chopper.Response<UserItemDataDto>> userPlayedItemsItemIdPost({
    String? userId,
    required String? itemId,
    DateTime? datePlayed,
  }) => _answer(UserItemDataDto(itemId: itemId, key: 'k', played: true), 'played $itemId');
}

class _Service extends JellyService {
  _Service(Ref ref, this.server) : super(ref, server);
  final _Server server;
  @override
  JellyfinOpenApi get api => server;
}

class _Api extends JellyApi {
  _Api(this.server);
  final _Server server;
  @override
  JellyService build() => _Service(ref, server);
}

class _User extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'me',
    id: 'me',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel.createNewCredentials(),
    incognitoMode: false,
  );
}

class _Connection extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.offline;
  void now(ConnectionState next) => state = next;
}

class _NoDownloads extends StateNotifier<SyncSettingsModel> with Fake implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel(items: []));
  @override
  Future<void> updatePlaybackPosition({String? itemId, required Duration position}) async {}
}

void main() {
  late _Server server;
  late SharedPreferences preferences;
  final evening = DateTime.utc(2026, 12, 22, 20);

  ProviderContainer app() {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        jellyApiProvider.overrideWith(() => _Api(server)),
        userProvider.overrideWith(_User.new),
      syncProvider.overrideWith((ref) => _NoDownloads()),
        connectivityStatusProvider.overrideWith(_Connection.new),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    server = _Server();
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

  Future<void> stop(ProviderContainer container, String item, Duration at) => container
      .read(jellyApiProvider)
      .sessionsPlayingStoppedPost(
        body: PlaybackStopInfo(itemId: item, positionTicks: _ticks(at)),
      )
      .then((_) {}, onError: (Object e) => printOnFailure('$e'));

  Future<void> progress(ProviderContainer container, String item, Duration at) => container
      .read(jellyApiProvider)
      .sessionsPlayingProgressPost(
        body: PlaybackProgressInfo(itemId: item, positionTicks: _ticks(at)),
      )
      .then((_) {}, onError: (Object e) => printOnFailure('$e'));

  test('a stop that did not arrive is sent when the connection is back', () async {
    final container = app();
    container.read(unsentProgressProvider).start();
    server.status = null;
    await stop(container, 'film', const Duration(minutes: 50));
    await settle();
    expect(server.told, isEmpty);

    server.status = 200;
    (container.read(connectivityStatusProvider.notifier) as _Connection).now(ConnectionState.wifi);
    await settle();
    expect(server.told, ['saved film 50']);
    expect(container.read(unsentProgressProvider).keptFor('film'), isNull);
  });

  test('the place survives the app crashing without a connection', () async {
    server.status = 503;
    await progress(app(), 'film', const Duration(minutes: 40));
    await progress(app(), 'film', const Duration(minutes: 41));

    server.status = 200;
    app().read(unsentProgressProvider).start();
    await settle();
    expect(server.told, ['saved film 41']);
  });

  test('a report that arrives replaces what was kept, and lets the others go', () async {
    final container = app();
    server.status = null;
    await progress(container, 'film', const Duration(minutes: 40));
    await stop(container, 'episode', const Duration(minutes: 119));
    server.status = 200;
    await progress(container, 'film', const Duration(minutes: 45));
    await settle();
    expect(server.told, ['progress film', 'played episode']);
  });

  test('what was watched since on another device stays', () async {
    final container = app();
    server.status = null;
    await withClock(Clock.fixed(evening), () => stop(container, 'film', const Duration(minutes: 50)));
    server
      ..status = 200
      ..lastPlayed = evening.add(const Duration(hours: 1));
    await container.read(unsentProgressProvider).send();
    expect(server.told, isEmpty);
    expect(container.read(unsentProgressProvider).keptFor('film'), isNull);
  });

  test('a report the server refuses for good is not kept', () async {
    final container = app();
    server.status = 401;
    await stop(container, 'film', const Duration(minutes: 50));
    expect(container.read(unsentProgressProvider).keptFor('film'), isNull);
  });

  test('still no server: it stays kept', () async {
    final container = app();
    server.status = null;
    await stop(container, 'film', const Duration(minutes: 50));
    await container.read(unsentProgressProvider).send();
    expect(container.read(unsentProgressProvider).keptFor('film')?.ticks, _ticks(const Duration(minutes: 50)));
  });

  test('what is worth telling', () {
    UnsentVerdict judge(Duration at, Duration? runtime) => judgeUnsent(
      (userId: 'me', itemId: 'i', ticks: _ticks(at), at: evening),
      lastPlayed: evening.subtract(const Duration(hours: 1)),
      runtimeTicks: runtime == null ? null : _ticks(runtime),
    );
    const film = Duration(hours: 2);
    expect(judge(const Duration(minutes: 50), film), UnsentVerdict.save);
    expect(judge(const Duration(minutes: 115), film), UnsentVerdict.markPlayed);
    expect(judge(const Duration(minutes: 1), film), UnsentVerdict.drop, reason: 'barely begun');
    expect(judge(const Duration(minutes: 2), const Duration(minutes: 4)), UnsentVerdict.drop, reason: 'a song');
    expect(judge(const Duration(minutes: 50), null), UnsentVerdict.drop, reason: 'a live channel');
  });
}
