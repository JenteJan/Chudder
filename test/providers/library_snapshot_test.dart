// The libraries kept to show at once: what a kept thing costs on disk and to
// write, that every account's together stay under the cap with the least
// recently used going first, and that they go with signing out, with moving
// to another server, and with clearing the cache.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/library_snapshot_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/recommended_model.dart';

AccountModel _account(String id, {String server = 'server'}) => AccountModel(
  name: id,
  id: id,
  avatar: '',
  lastUsed: DateTime(2026),
  credentials: CredentialsModel(
    serverId: server,
    url: 'https://media.example.com',
    token: 'secret',
  ),
);

final _alex = _account('alex');
final _sam = _account('sam');
final _alexElsewhere = _account('alex', server: 'other-server');

class _Accounts extends User {
  @override
  AccountModel? build() => _alex;

  void become(AccountModel? account) => state = account;
}

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

/// A film as a library's page gets it from a real server: every picture with
/// its tag and blur, the overview, genres and tags the grid asks for - and,
/// as a row's answer has them, the streams and the cast.
BaseItemDto _film(int index) => BaseItemDto(
  id: 'f3a9c1d2e4b5a6978${index.toString().padLeft(15, '0')}',
  name: 'A Film With A Title Of Ordinary Length $index',
  originalTitle: 'A Film With A Title Of Ordinary Length $index',
  sortName:
      'film with a title of ordinary length ${index.toString().padLeft(4, '0')}',
  serverId: '4e1c2a9b7d8f4a1e9c3b5d7f2a4c6e8b',
  type: BaseItemKind.movie,
  mediaType: MediaType.video,
  isFolder: false,
  parentId: 'c1d2e3f4a5b6c7d8e9f0a1b2c3d4e5f6',
  productionYear: 2000 + index % 25,
  premiereDate: DateTime(2000 + index % 25, 1 + index % 12, 1 + index % 28),
  dateCreated: DateTime(2026, 1 + index % 12, 1 + index % 28),
  officialRating: 'PG-13',
  communityRating: 7.4,
  criticRating: 81,
  runTimeTicks: 71000000000,
  primaryImageAspectRatio: 0.6666666666666666,
  overview:
      'A paragraph of overview, of the length the server sends for a film. ' *
      5,
  genres: const ['Drama', 'Thriller'],
  tags: const ['based on novel', 'heist'],
  imageTags: {
    'Primary': '8d3e9a1f4c7b2e6d5a0f9c8b7a6e5d4c',
    'Logo': '1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d',
  },
  backdropImageTags: const ['9f8e7d6c5b4a39281706f5e4d3c2b1a0'],
  imageBlurHashes: const BaseItemDto$ImageBlurHashes(
    primary: {
      '8d3e9a1f4c7b2e6d5a0f9c8b7a6e5d4c':
          'dQGu*9xu~qxuWBt7j[WBt7WBofj[-;WBofayM{ofayof',
    },
    backdrop: {
      '9f8e7d6c5b4a39281706f5e4d3c2b1a0':
          'WJE{L7~q9F%MM{xu%Mt7WBWBRjt7-;xuIUWBRjofxuWBfQj[',
    },
    logo: {
      '1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d': 'H~I#}{ofWBWBj[ay~qfQfQ00fQfQfQ',
    },
  ),
  userData: UserItemDataDto(
    playbackPositionTicks: index.isEven ? 0 : 1200000000,
    playedPercentage: index.isEven ? null : 18.5,
    played: index % 5 == 0,
    isFavorite: index % 7 == 0,
    playCount: index % 3,
    key: '${100000 + index}',
    itemId: 'f3a9c1d2e4b5a6978${index.toString().padLeft(15, '0')}',
  ),
  mediaSources: [
    MediaSourceInfo(
      id: 'source-$index',
      path: '/media/films/A Film $index/A Film $index (2020).mkv',
      container: 'mkv',
      size: 9500000000,
      bitrate: 12000000,
      mediaStreams: [
        for (final (type, codec) in [
          (MediaStreamType.video, 'hevc'),
          (MediaStreamType.audio, 'truehd'),
          (MediaStreamType.audio, 'ac3'),
          (MediaStreamType.subtitle, 'subrip'),
        ])
          MediaStream(
            type: type,
            codec: codec,
            language: 'eng',
            displayTitle: 'English - ${codec.toUpperCase()} - Default',
            isDefault: true,
            isExternal: false,
            isForced: false,
            isHearingImpaired: false,
            isInterlaced: false,
            isTextSubtitleStream: type == MediaStreamType.subtitle,
            supportsExternalStream: false,
          ),
      ],
    ),
  ],
  people: [
    for (var person = 0; person < 10; person++)
      BaseItemPerson(
        id: 'person-$person',
        name: 'An Actor $person',
        role: 'A Part',
        type: PersonKind.actor,
      ),
  ],
);

/// Makes the models the rows hand over.
final _modelsProvider = Provider<ItemBaseModel Function(BaseItemDto)>(
  (ref) =>
      (dto) => ItemBaseModel.fromBaseDto(dto, ref),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  late ProviderContainer container;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('library_snapshot_');
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        userProvider.overrideWith(_Accounts.new),
        connectivityStatusProvider.overrideWith(_Online.new),
        homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    try {
      await folder.delete(recursive: true);
    } catch (_) {}
  });

  LibrarySnapshotStore store() => container.read(librarySnapshotProvider);

  Directory ownerFolder(AccountModel account) => Directory(
    '${folder.path}/libraries/${snapshotFileName(homeSnapshotOwner(account)!)}',
  );
  File fileOf(AccountModel account, String library) =>
      File('${ownerFolder(account).path}/$library.json');

  Future<void> until(
    bool Function() done, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final end = DateTime.now().add(timeout);
    while (!done() && DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// Keeps [count] films as [library]'s grid, and waits for the file.
  Future<File> keepGrid(
    String library,
    List<BaseItemDto> films, {
    int? total,
  }) async {
    store()
      ..remember(films)
      ..saveGrid(
        library,
        signature: 'default',
        total: total ?? films.length,
        ids: films.map((film) => film.id!),
      );
    final file = fileOf(_alex, library);
    await until(() => file.existsSync());
    // And the cap kept after it.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return file;
  }

  test('a library\'s first page is small and cheap to write', () async {
    // A library of 2000 films: only its first page is kept.
    final films = [for (var i = 0; i < 2000; i++) _film(i)];
    final page = films.take(kLibrarySnapshotGridItems).toList();

    // What a write does per film, timed on a second pass: the first is the
    // test's compiler warming up, which a release build has done ahead.
    var encodeMs = 0.0;
    for (var pass = 0; pass < 2; pass++) {
      final watch = Stopwatch()..start();
      for (final film in page) {
        final fields = cardFieldsOf(film);
        jsonEncode(fields);
        BaseItemDto.fromJson(expandCardFields(fields, film.serverId));
      }
      encodeMs = watch.elapsedMicroseconds / 1000;
    }

    final file = await keepGrid('lib-films', films, total: 2000);
    final bytes = await file.length();
    final serverBytes = utf8
        .encode(jsonEncode([for (final film in page) film.toJson()]))
        .length;
    final root = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    // ignore: avoid_print
    print(
      'library snapshot: ${(bytes / 1024).toStringAsFixed(1)} KB for a 2000-film library '
      '(${(root['grid']['ids'] as List).length} kept, ${(bytes / page.length).round()} B a film; '
      'the server sent ${(serverBytes / page.length).round()} B a film); '
      'encoding the page took ${encodeMs.toStringAsFixed(1)} ms of CPU (warm, debug VM), in batches of 25',
    );
    expect((root['grid']['ids'] as List), hasLength(kLibrarySnapshotGridItems));
    expect(root['grid']['total'], 2000);
    expect(
      bytes,
      lessThan(100 * 1024),
      reason: 'a first page is under a tenth of a megabyte',
    );
    final text = await file.readAsString();
    expect(text, isNot(contains('/media/')), reason: 'no paths');
    expect(text, isNot(contains('MediaStreams')), reason: 'no streams');
    expect(text, isNot(contains('An Actor')), reason: 'no cast');
    expect(text, isNot(contains('secret')), reason: 'no token');
    expect(
      text,
      isNot(contains('paragraph of overview')),
      reason: 'no overview',
    );

    // Read back as the cards draw it.
    container.read(librarySnapshotProvider).reset();
    final watchRead = Stopwatch()..start();
    final read = await store().read('lib-films');
    // ignore: avoid_print
    print('library snapshot: read back in ${watchRead.elapsedMilliseconds} ms');
    expect(read?.grid?.ids, page.map((film) => film.id));
    final film = read!.items[page.first.id]!;
    expect(film.name, page.first.name);
    expect(film.imageTags, page.first.imageTags);
    expect(film.imageBlurHashes?.primary, page.first.imageBlurHashes?.primary);
    expect(film.userData?.played, page.first.userData?.played);
    expect(film.productionYear, page.first.productionYear);
    expect(
      film.serverId,
      page.first.serverId,
      reason: 'said once for the file, and back on every thing',
    );
    expect(film.originalTitle, page.first.originalTitle);
    expect(film.userData?.itemId, page.first.id);
  });

  test('a library with its rows too stays small, at worst', () async {
    // No film in two places: the grid's first page, then every row full of
    // films of its own - Continue, Next up, Latest, six "because you
    // watched", the favourites and the genre rows.
    final films = [for (var i = 0; i < 800; i++) _film(i)];
    var next = kLibrarySnapshotGridItems;
    List<BaseItemDto> take(int count) => films.sublist(next, next += count);
    final models = container.read(_modelsProvider);
    RecommendedModel row(NameSwitch name, int count) =>
        RecommendedModel(name: name, posters: take(count).map(models).toList());
    store()
      ..remember(films)
      ..saveGrid(
        'lib-films',
        signature: 'default',
        total: 2000,
        ids: films.take(kLibrarySnapshotGridItems).map((f) => f.id!),
      )
      ..saveRows(
        'lib-films',
        recommendations: [
          row(const Continue(), 60),
          row(const NextUp(), 60),
          row(const Latest(), 60),
          for (var i = 0; i < 6; i++) row(Other('Because you watched $i'), 20),
        ],
        favourites: take(60).map(models).toList(),
        genres: [for (var i = 0; i < 20; i++) row(Other('Genre $i'), 10)],
      );
    final file = fileOf(_alex, 'lib-films');
    await until(() => file.existsSync());
    final bytes = await file.length();
    final root = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final things = (root['items'] as Map).length;
    // ignore: avoid_print
    print(
      'library snapshot, grid and rows, nothing shared: ${(bytes / 1024).toStringAsFixed(1)} KB, $things films',
    );
    expect(bytes, lessThan(256 * 1024));
  });

  test(
    'past the cap, the libraries used least recently go first, whoever\'s they are',
    () async {
      // Another account's libraries, used a while ago, and filling most of the
      // cap.
      final other = ownerFolder(_sam)..createSync(recursive: true);
      final old = <File>[];
      for (var i = 0; i < 3; i++) {
        final file = File('${other.path}/lib-$i.json')
          ..writeAsStringSync('x' * (900 * 1024));
        file.setLastModifiedSync(DateTime(2026, 1, 1 + i));
        old.add(file);
      }

      await keepGrid('lib-films', [for (var i = 0; i < 100; i++) _film(i)]);

      int total() => Directory('${folder.path}/libraries')
          .listSync(recursive: true)
          .whereType<File>()
          .fold(0, (sum, file) => sum + file.lengthSync());
      expect(total(), lessThanOrEqualTo(kLibrarySnapshotMaxBytes));
      expect(
        fileOf(_alex, 'lib-films').existsSync(),
        isTrue,
        reason: 'the one just written stays',
      );
      expect(old.first.existsSync(), isFalse, reason: 'the oldest went');
      expect(old.last.existsSync(), isTrue, reason: 'the newest of them fits');
    },
  );

  test('signing out deletes the account\'s libraries', () async {
    await keepGrid('lib-films', [_film(0)]);
    await store().forget(_alex);
    expect(ownerFolder(_alex).existsSync(), isFalse);
    expect(
      store().peek('lib-films'),
      isNull,
      reason: 'nor are they kept in memory',
    );
  });

  test(
    'moving to another server deletes the last one\'s libraries; another account on it keeps its own',
    () async {
      await keepGrid('lib-films', [_film(0)]);
      final accounts = container.read(userProvider.notifier) as _Accounts;

      accounts.become(_sam);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        ownerFolder(_alex).existsSync(),
        isTrue,
        reason: 'the same server: alex\'s are kept for alex',
      );
      expect(store().peek('lib-films'), isNull, reason: 'and not shown to sam');

      accounts.become(_alex);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // Switching servers goes through nobody signed in.
      accounts.become(null);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(ownerFolder(_alex).existsSync(), isTrue, reason: 'nobody yet');
      accounts.become(_alexElsewhere);
      await until(
        () => !ownerFolder(_alex).existsSync(),
        timeout: const Duration(seconds: 2),
      );
      expect(
        ownerFolder(_alex).existsSync(),
        isFalse,
        reason: 'another server: the last one\'s are gone',
      );
    },
  );

  test('clearing the cache deletes every account\'s libraries', () async {
    await keepGrid('lib-films', [_film(0)]);
    ownerFolder(_sam).createSync(recursive: true);
    File('${ownerFolder(_sam).path}/lib.json').writeAsStringSync('{}');
    await store().clearAll();
    expect(Directory('${folder.path}/libraries').existsSync(), isFalse);
  });

  test('nothing is kept or read offline', () async {
    await keepGrid('lib-films', [_film(0)]);
    container.read(librarySnapshotProvider).reset();
    container.read(connectivityStatusProvider.notifier).state =
        ConnectionState.offline;
    expect(await store().read('lib-films'), isNull);
  });
}
