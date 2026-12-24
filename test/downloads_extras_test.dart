// What comes with a download besides the video - subtitles, trick play,
// pictures - follows behind it: the video starts first, and nothing is left
// out when the app closes, the server fails or the Wi-Fi rule holds it back.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/transcode_download_model.dart';
import 'package:chudder/models/syncing/transcode_music_download_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync/background_download_provider.dart';
import 'package:chudder/providers/sync/sync_provider_media.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/recyclable_http_client.dart';

const _server = 'http://server';

/// An id as the server writes them, from something short.
String _id(String name) => name.codeUnits.map((unit) => unit.toRadixString(16)).join().padRight(32, '0');

/// The server: its answers by path, and what it was asked, in order. Files and
/// API requests are told apart by the client they come in on.
class _Server {
  final Map<String, Map<String, dynamic>> items = {};
  final Map<String, List<Map<String, dynamic>>> streams = {};
  final List<String> log = [];

  /// Requests whose log line contains one of these wait until it is let go.
  final Map<String, Completer<void>> held = {};

  /// Status by a part of the path, for files that fail.
  final Map<String, int> failing = {};
  bool unreachable = false;

  void add(String name, String type, {Map<String, dynamic> more = const {}}) {
    items[_id(name)] = {'Id': _id(name), 'Name': name, 'Type': type, 'SortName': name, ...more};
  }

  Iterable<String> asked(String part) => log.where((line) => line.contains(part));

  Future<void> _arrive(String line, Future<void>? cut) async {
    log.add(line);
    for (final MapEntry(key: part, value: gate) in held.entries) {
      if (!line.contains(part)) continue;
      var aborted = false;
      await Future.any([gate.future, if (cut != null) cut.then((_) => aborted = true)]);
      if (aborted) throw http.RequestAbortedException();
    }
    if (unreachable) throw http.ClientException('no route to host');
  }

  Future<http.Response> api(http.Request request) async {
    final segments = request.url.pathSegments;
    await _arrive('${request.method} ${request.url.path}', null);
    http.Response json(Object body) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
    http.Response list(Iterable<Map<String, dynamic>> found) =>
        json({'Items': found.toList(), 'TotalRecordCount': found.length, 'StartIndex': 0});

    switch (segments) {
      case ['Items', final id, 'PlaybackInfo']:
        return json({
          'MediaSources': [
            {'Id': id, 'SupportsDirectStream': true, 'MediaStreams': streams[id] ?? []},
          ],
          'PlaySessionId': 's',
        });
      case ['Items', final id]:
        return items[id] == null ? http.Response('', 404) : json(items[id]!);
      case ['Shows', final id, 'Seasons']:
        return list(items.values.where((item) => item['Type'] == 'Season' && item['SeriesId'] == id));
      case ['Shows', _, 'Episodes']:
        return list(items.values.where((item) => item['SeasonId'] == request.url.queryParameters['seasonId']));
      case ['Playlists', _, 'Items']:
        return list(items.values.where((item) => item['Type'] == 'Audio'));
      case ['Users', _, 'Items']:
        final ids = request.url.queryParametersAll['ids'];
        if (ids != null) return list(ids.map((id) => items[id]).nonNulls);
        final parent = request.url.queryParameters['parentId'];
        return list(items.values.where((item) => item['ParentId'] == parent));
      case ['MediaSegments', _]:
        return list(const []);
      default:
        return http.Response('', 404);
    }
  }

  Future<http.StreamedResponse> file(http.BaseRequest request) async {
    await _arrive('FILE ${request.url.path}', request is http.Abortable ? request.abortTrigger : null);
    final status =
        failing.entries.where((entry) => request.url.path.contains(entry.key)).map((entry) => entry.value).firstOrNull ??
            200;
    final body = status == 200 ? utf8.encode(request.url.path) : const <int>[];
    return http.StreamedResponse(Stream.value(body), status);
  }
}

class _Files extends http.BaseClient {
  _Files(this.server);
  final _Server server;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => server.file(request);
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
          baseUrl: Uri.parse(_server),
          httpClient: MockClient(server.api),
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
        credentials: CredentialsModel(token: 'new-token', url: _server),
      );
}

class _Connection extends ConnectivityStatus {
  _Connection(this.first);
  final ConnectionState first;
  @override
  ConnectionState build() => first;
  void now(ConnectionState next) => state = next;
}

class _FakeDownloader extends Fake implements FileDownloader {
  _FakeDownloader(this.server);
  final _Server server;
  @override
  Future<bool> enqueue(Task task) async {
    server.log.add('VIDEO ${task.taskId}');
    return true;
  }

  @override
  Future<bool> cancelTaskWithId(String taskId) async => true;
}

class _Downloads extends BackgroundDownloader {
  _Downloads(this.server);
  final _Server server;
  @override
  FileDownloader build() => _FakeDownloader(server);
  @override
  Future<void> forget(String taskId) async {}
  @override
  Future<bool> hasUnfinishedTasks() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late _Server server;
  late SharedPreferences preferences;

  final video = TranscodeDownloadModel.fromDefaults().copyWith(enabled: true);
  const music = TranscodeMusicDownloadModel(enabled: true);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('downloads_extras');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    server = _Server();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // A file the last run still had open; the system clears its temp folder.
    }
  });

  /// The app on this folder and database: [start] it again and it is the next
  /// launch.
  final running = <(ProviderContainer, AppDatabase)>[];
  Future<void> close() async {
    // The settings are saved a second after they change, and the clean-up
    // after a delete is not waited for: both still use what is closed here.
    if (running.isNotEmpty) await Future<void>.delayed(const Duration(milliseconds: 1100));
    for (final (container, db) in running) {
      container.dispose();
      await db.close();
    }
    running.clear();
  }

  tearDown(close);

  ({SyncNotifier sync, ProviderContainer container, _Connection connection}) start({
    ConnectionState connection = ConnectionState.wifi,
  }) {
    late AppDatabase db;
    final net = _Connection(connection);
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      jellyApiProvider.overrideWith(() => _Api(server)),
      userProvider.overrideWith(_User.new),
      connectivityStatusProvider.overrideWith(() => net),
      backgroundDownloaderProvider.overrideWith(() => _Downloads(server)),
      syncProvider.overrideWith((ref) {
        db = AppDatabase(ref, NativeDatabase(File(p.join(dir.path, 'downloads.sqlite'))));
        return SyncNotifier(
          ref,
          dir,
          database: db,
          filesClient: RecyclableHttpClient(() => _Files(server)),
        );
      }),
    ]);
    container.read(clientSettingsProvider.notifier).update((value) => value.copyWith(syncPath: dir.path));
    final sync = container.read(syncProvider.notifier);
    running.add((container, db));
    return (sync: sync, container: container, connection: net);
  }

  Future<void> until(FutureOr<bool> Function() done, String what) async {
    for (var i = 0; i < 400; i++) {
      if (await done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail('Not within eight seconds: $what\n${server.log.join('\n')}');
  }

  Map<String, dynamic> subtitle(int index, String codec, {String film = 'film', String title = 'English'}) => {
        'Type': 'Subtitle',
        'Codec': codec,
        'Language': 'eng',
        'DisplayTitle': title,
        'Index': index,
        'IsExternal': false,
        'SupportsExternalStream': true,
        'DeliveryUrl': '/Videos/${_id(film)}/${_id(film)}/Subtitles/$index/0/Stream.$codec?ApiKey=old-token',
      };

  void addFilm() {
    server.add('film', 'Movie', more: {
      'Path': '/films/film.mkv',
      'MediaSources': [
        {'Id': _id('film'), 'Size': 1000, 'MediaStreams': []},
      ],
      'ImageTags': {'Primary': 'tag'},
      'Chapters': [
        {'Name': 'Chapter', 'StartPositionTicks': 0},
        {'Name': 'Chapter', 'StartPositionTicks': 6000000000},
      ],
    });
    server.streams[_id('film')] = [subtitle(2, 'srt'), subtitle(3, 'pgssub'), subtitle(4, 'srt')];
  }

  MovieModel film(ProviderContainer container) => container
      .read(Provider((ref) => MovieModel.fromBaseDto(BaseItemDto.fromJson(server.items[_id('film')]!), ref)));

  bool allIn(SyncedItem? row) =>
      row != null &&
      !row.extrasFile.existsSync() &&
      row.subtitles.length == 3 &&
      row.subtitles.every((sub) => File(sub.url!).existsSync()) &&
      row.fChapters.every((chapter) => !chapter.imageUrl.startsWith('http'));

  Future<bool> filmIsIn(SyncNotifier sync) async => allIn(await sync.getSyncedItem(_id('film')));

  test('the video starts before its subtitles are in, and all of them follow', () async {
    addFilm();
    final gate = server.held['/Subtitles/'] = Completer<void>();
    final app = start();

    expect(await app.sync.syncMovie(film(app.container), transcodeModel: video), isNotNull);
    expect(server.asked('VIDEO'), hasLength(1));
    final waiting = (await app.sync.getSyncedItem(_id('film')))!;
    expect(waiting.extrasFile.existsSync(), isTrue);

    gate.complete();
    await until(() => filmIsIn(app.sync), 'everything that comes with the film');
    final row = (await app.sync.getSyncedItem(_id('film')))!;
    // Two English tracks and two chapters of the same name are four files.
    expect(row.subtitles.map((sub) => sub.url).toSet(), hasLength(3));
    expect(row.fChapters.map((chapter) => chapter.imageUrl).toSet(), hasLength(2));
    expect(row.subtitles[1].url, endsWith('.sup'));
    for (final sub in row.subtitles) {
      expect(File(sub.url!).readAsStringSync(), contains('/Subtitles/${sub.index}/'));
    }
    expect(row.directory.listSync(recursive: true).where((file) => file.path.endsWith('.part')), isEmpty);
  });

  test('closed half way, the rest comes at the next launch', () async {
    addFilm();
    server.held['/Subtitles/3/'] = Completer<void>();
    final app = start();
    await app.sync.syncMovie(film(app.container), transcodeModel: video);
    await until(() => server.asked('/Subtitles/3/').isNotEmpty, 'the picture track asked for');
    await close();
    server.held.clear();
    server.log.clear();

    final next = start();
    await until(() => filmIsIn(next.sync), 'the rest');
    // What was in is not fetched again.
    expect(server.asked('/Subtitles/2/'), isEmpty);
    expect(server.asked('/Subtitles/3/'), hasLength(1));
  });

  test('a server away for a moment is asked again when the connection is back', () async {
    addFilm();
    final gate = server.held['FILE'] = Completer<void>();
    final app = start();
    await app.sync.syncMovie(film(app.container), transcodeModel: video);
    server.unreachable = true;
    gate.complete();
    await until(() => server.asked('/Subtitles/4/').isNotEmpty, 'all of it tried');
    expect((await app.sync.getSyncedItem(_id('film')))!.extrasFile.existsSync(), isTrue);

    app.connection.now(ConnectionState.offline);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    server.unreachable = false;
    app.connection.now(ConnectionState.wifi);
    await until(() => filmIsIn(app.sync), 'everything after all');
  });

  test('on mobile data only the video is queued, and Wi-Fi brings the rest', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addFilm();
    final app = start(connection: ConnectionState.mobile);
    await app.sync.syncMovie(film(app.container), transcodeModel: video);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(server.asked('VIDEO'), hasLength(1));
    expect(server.asked('FILE'), isEmpty);

    app.connection.now(ConnectionState.wifi);
    await until(() => filmIsIn(app.sync), 'the extras on Wi-Fi');
    await until(
      () async => (await app.sync.getSyncedItem(_id('film')))!.fImages?.primary?.path == 'primary.jpg',
      'the poster on Wi-Fi',
    );
  });

  test('turning the Wi-Fi setting off lets them come over mobile data', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addFilm();
    final app = start(connection: ConnectionState.mobile);
    await app.sync.syncMovie(film(app.container), transcodeModel: video);
    expect(server.asked('FILE'), isEmpty);
    app.container.read(clientSettingsProvider.notifier).setRequireWifi(false);
    await until(() => filmIsIn(app.sync), 'the extras');
  });

  test('a cancelled download fetches nothing more', () async {
    addFilm();
    server.held['/Subtitles/'] = Completer<void>();
    final app = start();
    await app.sync.syncMovie(film(app.container), transcodeModel: video);
    await until(() => server.asked('/Subtitles/2/').isNotEmpty, 'the first track asked for');
    await app.sync.cancelDownload(_id('film'));
    final row = (await app.sync.getSyncedItem(_id('film')))!;
    expect(row.extrasFile.existsSync(), isFalse);
    server.held.clear();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.asked('/Subtitles/3/'), isEmpty);
  });

  test('watched meanwhile, the extras do not write the old state back', () async {
    addFilm();
    server.items[_id('film')]!['UserData'] = {'Key': 'k', 'ItemId': _id('film'), 'Played': false};
    final gate = server.held['/Subtitles/'] = Completer<void>();
    final app = start();
    await app.sync.syncMovie(film(app.container), transcodeModel: video);
    final row = (await app.sync.getSyncedItem(_id('film')))!;
    await app.sync.debugDatabase.insertItem(row.copyWith(userData: const UserData(played: true)));
    gate.complete();
    await until(() => filmIsIn(app.sync), 'the extras');
    expect((await app.sync.getSyncedItem(_id('film')))!.userData?.played, isTrue);
  });

  test('a stored address gets the sign-in of now', () {
    final app = start();
    final film = _id('film');
    final url = app.sync.currentServerUrl('http://old:8096/jellyfin/Videos/$film/$film/Subtitles/2/0/Stream.srt?ApiKey=x');
    expect(url.toString(), startsWith('$_server/Videos/$film/$film/Subtitles/2/0/Stream.srt?'));
    expect(url.queryParameters['ApiKey'], 'new-token');
  });

  group('a show', () {
    void addShow({int seasons = 3, int episodes = 4}) {
      server.add('show', 'Series', more: {
        'ImageTags': {'Primary': 'tag'},
      });
      for (var season = 1; season <= seasons; season++) {
        server.add('s$season', 'Season', more: {'SeriesId': _id('show'), 'IndexNumber': season});
        for (var number = 1; number <= episodes; number++) {
          server.add('s${season}e$number', 'Episode', more: {
            'SeriesId': _id('show'),
            'SeasonId': _id('s$season'),
            'ParentIndexNumber': season,
            'IndexNumber': number,
            'Path': '/shows/s${season}e$number.mkv',
            'ImageTags': {'Primary': 'tag'},
            'MediaSources': [
              {'Id': _id('s${season}e$number'), 'Size': 1000, 'MediaStreams': []},
            ],
          });
        }
      }
    }

    EpisodeModel episode(ProviderContainer container, String name) => container
        .read(Provider((ref) => EpisodeModel.fromBaseDto(BaseItemDto.fromJson(server.items[_id(name)]!), ref)));

    Future<int> listed(SyncNotifier sync) async =>
        (await sync.getNestedChildren(await sync.getSyncedItem(_id('show')))).length;

    test('the episode asked for starts before the other seasons are listed', () async {
      addShow();
      final app = start();
      final wanted = episode(app.container, 's3e2');
      await app.sync.syncSeries(wanted.parentBaseModel, episode: wanted, transcodeModel: video);
      await until(() => server.asked('VIDEO').isNotEmpty, 'the episode started');
      final before = server.log.takeWhile((line) => !line.startsWith('VIDEO')).toList();
      // The show, its seasons, the one season, and the address of the file -
      // with at most the next season on its way.
      expect(before.where((line) => line.contains('/Episodes')).length, lessThanOrEqualTo(2));

      await until(() async => await listed(app.sync) == 3 + 12, 'every episode listed');
      expect(server.asked('VIDEO'), ['VIDEO ${_id('s3e2')}']);
      await until(
        () async => (await app.sync.getSyncedItem(_id('s1e1')))!.fImages?.primary?.path == 'primary.jpg',
        'the stills of the rest',
      );
    });

    test('closed while the rest was being listed, the next launch lists it', () async {
      addShow();
      final app = start();
      final wanted = episode(app.container, 's1e1');
      // The second season does not answer.
      await app.sync.syncSeries(wanted.parentBaseModel, episode: wanted, transcodeModel: video);
      server.held['/Episodes'] = Completer<void>();
      await until(() => server.asked('VIDEO').isNotEmpty, 'the episode started');
      await until(() => server.asked('/Episodes').length > 1, 'the next season asked for');
      final gate = server.held.remove('/Episodes')!;
      await close();
      gate.complete();

      final next = start();
      await until(() async => await listed(next.sync) == 3 + 12, 'every episode listed');
      await until(
        () async => !(await next.sync.getSyncedItem(_id('show')))!.listingFile.existsSync(),
        'the list marked complete',
      );
    });

    test('a second download of the show leaves the first one\'s extras alone', () async {
      addShow(seasons: 1);
      server.streams[_id('s1e1')] = [subtitle(2, 'srt', film: 's1e1')];
      final app = start();
      final first = episode(app.container, 's1e1');
      await app.sync.syncSeries(first.parentBaseModel, episode: first, transcodeModel: video);
      final second = episode(app.container, 's1e2');
      await app.sync.syncSeries(second.parentBaseModel, episode: second, transcodeModel: video);
      await until(() => server.asked('VIDEO').length == 2, 'both started');
      await until(() async {
        final row = await app.sync.getSyncedItem(_id('s1e1'));
        return row!.subtitles.isNotEmpty && row.subtitles.every((sub) => File(sub.url!).existsSync());
      }, 'the first one\'s subtitle');
    });

    test('a whole show downloads all of it', () async {
      addShow(seasons: 2, episodes: 3);
      final app = start();
      final SeriesModel show = episode(app.container, 's1e1').parentBaseModel;
      await app.sync.syncSeries(show, transcodeModel: video);
      await until(() => server.asked('VIDEO').length == 6, 'six episodes');
    });

    test('files are deleted without waiting for a server that does not answer', () async {
      addShow(seasons: 1, episodes: 3);
      final app = start();
      final show = episode(app.container, 's1e1').parentBaseModel;
      await app.sync.syncSeries(show, skipDownload: true);
      final root = (await app.sync.getSyncedItem(_id('show')))!;
      for (final row in await app.sync.getNestedChildren(root)) {
        if (row.itemModel is! EpisodeModel) continue;
        row.videoFile.writeAsStringSync('video');
        await app.sync.debugDatabase.insertItem(row.copyWith(userData: const UserData(played: true)));
      }
      server.held['UserData'] = Completer<void>();
      final removed = await app.sync.deleteWatched(root).timeout(const Duration(seconds: 5));
      expect(removed, 3);
      expect(server.asked('UserData'), isEmpty);
      final left = (await app.sync.getSyncedItem(_id('s1e1')))!;
      expect(left.videoFile.existsSync(), isFalse);
      expect(left.userData?.played, isTrue);
    });
  });

  group('music', () {
    void addArtist() {
      server.add('artist', 'MusicArtist');
      for (final album in ['a', 'b']) {
        server.add('album$album', 'MusicAlbum', more: {
          'ParentId': _id('artist'),
          'AlbumArtists': [
            {'Id': _id('artist'), 'Name': 'artist'},
          ],
          'ImageTags': {'Primary': 'tag'},
        });
        for (var number = 1; number <= 5; number++) {
          server.add('$album$number', 'Audio', more: {
            'ParentId': _id('album$album'),
            'AlbumId': _id('album$album'),
            'Overview': 'Only in full',
            'Path': '/music/$album$number.flac',
            'MediaSources': [
              {'Id': _id('$album$number'), 'Size': 100, 'MediaStreams': []},
            ],
          });
        }
      }
    }

    BaseItemDto dto(String name) => BaseItemDto.fromJson(server.items[_id(name)]!);

    test('an artist takes a request per album, not one per track', () async {
      addArtist();
      final app = start();
      final artist = app.container.read(Provider((ref) => ArtistModel.fromBaseDto(dto('artist'), ref)));
      await app.sync.syncArtist(artist, musicTranscodeModel: music);
      await until(() => server.asked('VIDEO').length == 10, 'ten songs');
      expect(server.log.where((line) => RegExp(r'^GET /Items/').hasMatch(line)), hasLength(3));
      expect(server.asked('/Users/me/Items'), hasLength(5));

      final track = (await app.sync.getSyncedItem(_id('a1')))!;
      expect(track.parentId, _id('albuma'));
      expect(jsonDecode(track.dataFile.readAsStringSync())['Overview'], 'Only in full');
      await until(() async {
        final cover = (await app.sync.getSyncedItem(_id('a1')))!.images?.primary;
        return cover != null && !cover.path.startsWith('http') && File(cover.path).existsSync();
      }, 'the album cover on its track');
    });

    test('a list still being made is not taken for one cut short', () async {
      addArtist();
      final gate = server.held['/Users/me/Items'] = Completer<void>();
      final app = start();
      final artist = app.container.read(Provider((ref) => ArtistModel.fromBaseDto(dto('artist'), ref)));
      final listed = app.sync.syncArtist(artist, musicTranscodeModel: music);
      // Past the look for unfinished lists, three seconds after the start.
      await Future<void>.delayed(const Duration(milliseconds: 3600));
      expect(server.asked('/Users/me/Items'), hasLength(1));
      gate.complete();
      await listed;
      await until(() => server.asked('VIDEO').length == 10, 'ten songs');
      expect(server.asked('/Users/me/Items'), hasLength(5));
    });

    test('a playlist asks for each album and artist once', () async {
      addArtist();
      server.add('list', 'Playlist');
      final app = start();
      final list = app.container.read(Provider((ref) => PlaylistModel.fromBaseDto(dto('list'), ref)));
      await app.sync.syncPlaylist(list, musicTranscodeModel: music);
      await until(() => server.asked('VIDEO').length == 10, 'ten songs');
      expect(server.log.where((line) => RegExp(r'^GET /Items/').hasMatch(line)), hasLength(4));
      final row = (await app.sync.getSyncedItem(_id('list')))!;
      expect(await app.sync.getNestedChildren(row), hasLength(10));
    });
  });
}
