// Where a download was left and what was marked watched reach the server, or
// wait on the device until they can: whatever the server says to one of them,
// and whenever the app is closed.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync/background_download_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';

/// The server's user data: what it was sent, by item, in order.
class _Server {
  final List<(String, int)> sent = [];

  /// Status by item, for the ones it refuses.
  final Map<String, int> refused = {};
  bool unreachable = false;

  /// Marked watched.
  final Set<String> played = {};

  /// Requests wait for this once they are noted.
  Completer<void>? held;

  Iterable<String> get asked => sent.map((one) => one.$1);

  Future<http.Response> answer(http.Request request) async {
    final id = request.url.pathSegments[1];
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    sent.add((id, body['PlaybackPositionTicks'] as int));
    await held?.future;
    if (unreachable) throw const SocketException('no route to host');
    final status = refused[id] ?? 200;
    if (status == 200 && body['Played'] == true) played.add(id);
    return http.Response(
      status == 200 ? jsonEncode({'PlaybackPositionTicks': body['PlaybackPositionTicks']}) : 'Not found',
      status,
      headers: {'content-type': 'application/json'},
    );
  }
}

class _Service extends JellyService {
  _Service(Ref ref, this.raw) : super(ref, raw);
  final JellyfinOpenApi raw;
  @override
  JellyfinOpenApi get api => raw;
}

class _Api extends JellyApi {
  _Api(this.server);
  final _Server server;
  @override
  JellyService build() => _Service(
        ref,
        JellyfinOpenApi.create(
          baseUrl: Uri.parse('http://server'),
          httpClient: MockClient(server.answer),
          converter: const FladderJsonConverter(),
        ),
      );
}

class _User extends User {
  @override
  AccountModel? build() => AccountModel(
        name: 'me',
        id: 'me',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel(token: 'token', url: 'http://server'),
      );
}

class _Connection extends ConnectivityStatus {
  _Connection(this.first);
  final ConnectionState first;
  @override
  ConnectionState build() => first;
  void now(ConnectionState next) => state = next;
}

class _Downloads extends BackgroundDownloader {
  @override
  FileDownloader build() => throw UnimplementedError();
  @override
  Future<bool> hasUnfinishedTasks() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _Server server;
  late SharedPreferences preferences;
  final running = <(ProviderContainer, AppDatabase)>[];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline_progress');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    server = _Server();
  });

  /// The app closed: nothing it was still waiting for is heard any more.
  Future<void> close() async {
    for (final (container, db) in running) {
      container.dispose();
      await db.close();
    }
    running.clear();
  }

  tearDown(() async {
    await close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Still open; the system clears its temp folder.
    }
  });

  /// The app on this folder and database: [start] it again and it is the next
  /// launch.
  ({SyncNotifier sync, AppDatabase db, _Connection connection}) start({
    ConnectionState connection = ConnectionState.wifi,
  }) {
    late AppDatabase db;
    final net = _Connection(connection);
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      jellyApiProvider.overrideWith(() => _Api(server)),
      userProvider.overrideWith(_User.new),
      connectivityStatusProvider.overrideWith(() => net),
      backgroundDownloaderProvider.overrideWith(_Downloads.new),
      syncProvider.overrideWith((ref) {
        db = AppDatabase(ref, NativeDatabase(File(p.join(dir.path, 'downloads.sqlite'))));
        return SyncNotifier(ref, dir, database: db);
      }),
    ]);
    final sync = container.read(syncProvider.notifier);
    running.add((container, db));
    return (sync: sync, db: db, connection: net);
  }

  SyncedItem film(String id, {int ticks = 0, bool unsent = false}) => SyncedItem(
        id: id,
        userId: 'me',
        path: p.join(dir.path, id),
        sortName: id,
        videoFileName: '$id.mkv',
        fileSize: 5,
        unSyncedData: unsent,
        userData: UserData(playbackPositionTicks: ticks, lastPlayed: DateTime.utc(2026, 12, 1)),
      );

  Future<void> settled() => Future<void>.delayed(const Duration(milliseconds: 150));

  Future<Set<String>> unsent(AppDatabase db) async => {for (final row in await db.getUnsyncedItems.get()) row.id};

  test('one the server does not have any more does not hold back the rest, and is not lost', () async {
    final app = start();
    await settled();
    server.refused['a'] = 404;
    await app.db.insertMultipleEntries([for (final id in ['a', 'b', 'c']) film(id, ticks: 100, unsent: true)]);
    await settled();

    expect(server.asked, ['a', 'b', 'c']);
    expect(await unsent(app.db), {'a'});

    // Not again for every change to the downloads, but again with the next
    // connection.
    await app.db.insertItem(film('d'));
    await settled();
    expect(server.asked, ['a', 'b', 'c']);
    server.refused.clear();
    app.connection.now(ConnectionState.offline);
    app.connection.now(ConnectionState.wifi);
    await settled();
    expect(server.asked, ['a', 'b', 'c', 'a']);
    expect(await unsent(app.db), isEmpty);
  });

  test('a server that is not reached is asked once, and everything waits', () async {
    server.unreachable = true;
    final app = start();
    await app.db.insertMultipleEntries([for (final id in ['a', 'b', 'c']) film(id, ticks: 100, unsent: true)]);
    await app.sync.updateSyncStates();
    await settled();

    expect(server.asked.toSet(), {'a'});
    expect(await unsent(app.db), {'a', 'b', 'c'});
  });

  test('a place changed while the older one is being sent is still to be sent', () async {
    final app = start();
    await settled();
    final gate = server.held = Completer<void>();
    await app.db.insertItem(film('a', ticks: 100, unsent: true));
    await settled();
    expect(server.sent, [('a', 100)]);

    await app.db.insertItem(film('a', ticks: 900, unsent: true));
    server.held = null;
    gate.complete();
    await settled();

    final row = (await app.db.getItem('a').getSingle());
    expect(row.userData?.playbackPositionTicks, 900);
    await app.sync.updateSyncStates();
    await settled();
    expect(server.sent.last, ('a', 900));
    expect(await unsent(app.db), isEmpty);
  });

  test('a season marked watched offline has all its episodes marked on the server', () async {
    File(p.join(dir.path, 'season', 'data.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'Id': 'season', 'Name': 'Season 1', 'Type': 'Season'}));
    final app = start(connection: ConnectionState.offline);
    await app.db.insertMultipleEntries([
      film('season').copyWith(videoFileName: null, fileSize: null),
      for (final id in ['e1', 'e2']) film(id, ticks: 100).copyWith(parentId: 'season'),
    ]);
    await app.sync.updatePlayedItem('season', played: true);
    await settled();
    expect(await unsent(app.db), {'season', 'e1', 'e2'});

    app.connection.now(ConnectionState.wifi);
    await settled();
    expect(server.asked.toSet(), {'season', 'e1', 'e2'});
    expect(server.played, {'season', 'e1', 'e2'});
    expect(await unsent(app.db), isEmpty);
  });

  test('a favourite the server took does not drop a place it has not', () async {
    final app = start(connection: ConnectionState.offline);
    await app.db.insertItem(film('a', ticks: 700, unsent: true));
    await app.sync.updateFavoriteItem('a', isFavorite: true, responseSuccessful: true);
    await settled();
    expect(await unsent(app.db), {'a'});
  });

  group('a download that is playing', () {
    test('its place is kept when the app closes before the server has answered', () async {
      var app = start();
      await app.db.insertItem(film('a', ticks: 100));
      await settled();
      server.held = Completer<void>();
      unawaited(app.sync.updateItem(film('a', ticks: 900)));
      await settled();
      expect(server.sent, [('a', 900)]);
      await close();

      server.held = null;
      app = start();
      expect((await app.db.getItem('a').getSingle()).userData?.playbackPositionTicks, 900);
      await app.sync.updateSyncStates();
      await settled();
      expect(server.sent, [('a', 900), ('a', 900)]);
      expect(await unsent(app.db), isEmpty);
    });

    test('offline nothing is asked of the server, and it goes with the connection', () async {
      final app = start(connection: ConnectionState.offline);
      await app.db.insertItem(film('a', ticks: 100));
      for (final ticks in [200, 300, 400]) {
        await app.sync.updateItem(film('a', ticks: ticks));
        await settled();
      }
      expect(server.sent, isEmpty);
      expect(await unsent(app.db), {'a'});

      app.connection.now(ConnectionState.wifi);
      await settled();
      expect(server.sent, [('a', 400)]);
      expect(await unsent(app.db), isEmpty);
    });

    test('an answer that comes late does not put an older place back', () async {
      final app = start();
      await app.db.insertItem(film('a', ticks: 100));
      await settled();
      final gate = server.held = Completer<void>();
      final late = app.sync.updateItem(film('a', ticks: 200));
      await settled();
      server.held = null;
      await app.sync.updateItem(film('a', ticks: 300));
      gate.complete();
      await late;
      expect((await app.db.getItem('a').getSingle()).userData?.playbackPositionTicks, 300);
      expect(await unsent(app.db), isEmpty);
    });

    test('its progress is heard of once, and brings back neither a removed row nor what came down since', () async {
      final app = start();
      await app.db.insertItem(film('a', ticks: 100));
      final atStart = await app.db.getItem('a').getSingle();
      await app.db.updateDownload(atStart.copyWith(fChapters: [Chapter(name: 'One', imageUrl: '1.jpg', startPosition: Duration.zero)]));
      await settled();
      final heard = <int?>[];
      final subscription = app.sync.watchItem('a').listen((row) => heard.add(row?.userData?.playbackPositionTicks));
      await settled();
      await app.sync.updateItem(atStart.copyWith(userData: film('a', ticks: 900).userData));
      await settled();
      expect(heard, [100, 900]);
      await subscription.cancel();
      expect((await app.db.getItem('a').getSingle()).fChapters, hasLength(1));

      await app.db.deleteAllItems([atStart]);
      await app.sync.updateItem(atStart);
      expect(await app.db.getItem('a').getSingleOrNull(), isNull);
    });
  });
}
