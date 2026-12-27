// The libraries kept on the device: what a kept thing costs on disk and to
// write, that the in-memory filters agree with the server's rules, that each
// account's libraries stay under the cap with the least recently used going
// first, that they go with signing out, moving to another server and
// clearing the cache, and that a file of another version starts again.

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/labels/labels_storage.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_cache/library_cache_jobs.dart';
import 'package:chudder/providers/library_cache/library_entry.dart';
import 'package:chudder/providers/library_cache/library_query.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';

AccountModel _account(String id, {String server = 'server'}) => AccountModel(
  name: id,
  id: id,
  avatar: '',
  lastUsed: DateTime(2026),
  credentials: CredentialsModel(serverId: server, url: 'https://media.example.com', token: 'secret'),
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

class _NoSocket extends JellyfinWebSocketController {
  @override
  WebSocketConnectionState build() => WebSocketConnectionState.disconnected;
}

/// A film as a library's sync gets it from a real server: the fields it asks
/// for, a primary, logo and backdrop with their blurs, the account's data.
Map<String, dynamic> _film(int index) {
  final id = 'f3a9c1d2e4b5a6978${index.toString().padLeft(15, '0')}';
  return BaseItemDto(
    id: id,
    name: 'A Film With A Title Of Ordinary Length $index',
    originalTitle: 'A Film With A Title Of Ordinary Length $index',
    sortName: 'film with title of ordinary length ${index.toString().padLeft(10, '0')}',
    serverId: '4e1c2a9b7d8f4a1e9c3b5d7f2a4c6e8b',
    type: BaseItemKind.movie,
    mediaType: MediaType.video,
    isFolder: false,
    parentId: 'c1d2e3f4a5b6c7d8e9f0a1b2c3d4e5f6',
    productionYear: 2000 + index % 25,
    premiereDate: DateTime.utc(2000 + index % 25, 1 + index % 12, 1 + index % 28),
    dateCreated: DateTime.utc(2026, 1 + index % 12, 1 + index % 28),
    officialRating: 'PG-13',
    communityRating: 7.4,
    criticRating: 81,
    runTimeTicks: 71000000000,
    primaryImageAspectRatio: 0.6666666666666666,
    genres: [
      const ['Drama', 'Thriller', 'Comedy', 'Action', 'Horror'][index % 5],
      'Adventure',
    ],
    studios: [NameGuidPair(name: 'Studio ${index % 40}', id: 'studio-${index % 40}')],
    tags: const ['based on novel', 'heist'],
    imageTags: {'Primary': '8d3e9a1f4c7b2e6d5a0f9c8b7a6e5d4c', 'Logo': '1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d'},
    backdropImageTags: const ['9f8e7d6c5b4a39281706f5e4d3c2b1a0'],
    imageBlurHashes: const BaseItemDto$ImageBlurHashes(
      primary: {'8d3e9a1f4c7b2e6d5a0f9c8b7a6e5d4c': 'dQGu*9xu~qxuWBt7j[WBt7WBofj[-;WBofayM{ofayof'},
      backdrop: {'9f8e7d6c5b4a39281706f5e4d3c2b1a0': 'WJE{L7~q9F%MM{xu%Mt7WBWBRjt7-;xuIUWBRjofxuWBfQj['},
      logo: {'1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d': 'H~I#}{ofWBWBj[ay~qfQfQ00fQfQfQ'},
    ),
    userData: UserItemDataDto(
      playbackPositionTicks: index.isEven ? 0 : 1200000000,
      playedPercentage: index.isEven ? null : 18.5,
      played: index % 5 == 0,
      isFavorite: index % 7 == 0,
      playCount: index % 3,
      key: '${100000 + index}',
      itemId: id,
    ),
  ).toJson();
}

/// A server with [films] in one library, in the order they were added.
class _FilmServer {
  _FilmServer(this.films);

  final List<Map<String, dynamic>> films;

  /// Where each page of the whole library that was asked for starts.
  final List<int> pages = [];

  /// After so many pages it is not reached any more.
  int? goneAfter;

  Future<http.Response> answer(http.Request request) async {
    final query = request.url.queryParametersAll;
    final start = int.parse(query['startIndex']?.single ?? '0');
    final limit = int.tryParse(query['limit']?.single ?? '');
    final ids = query['ids']?.expand((id) => id.split(',')).toSet();
    var found = films;
    if (ids != null) {
      found = [for (final film in films) if (ids.contains(film['Id'])) film];
    } else if (query.containsKey('minDateLastSaved')) {
      found = const [];
    } else if (limit == kLibrarySyncPageSize) {
      pages.add(start);
      if (pages.length > (goneAfter ?? pages.length)) throw http.ClientException('no route to host');
    }
    return http.Response.bytes(
      utf8.encode(jsonEncode({
        'Items': found.skip(start).take(limit ?? found.length).toList(),
        'TotalRecordCount': found.length,
        'StartIndex': start,
      })),
      200,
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
  final _FilmServer server;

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

/// An `/Items` answer of [items] as the server sends it, in bytes.
Uint8List _body(List<Map<String, dynamic>> items) =>
    utf8.encode(jsonEncode({'Items': items, 'TotalRecordCount': items.length, 'StartIndex': 0}));

ViewModel _view(String id) => ViewModel(
  name: id,
  id: id,
  serverId: 'server',
  dateCreated: DateTime(2020),
  canDelete: false,
  canDownload: false,
  parentId: '',
  collectionType: CollectionType.movies,
  playAccess: PlayAccess.full,
  recentlyAdded: const [],
  childCount: 0,
  imageData: null,
  path: null,
);

class _NoLabels implements LabelsRemote, LabelsStorage {
  @override
  Future<Map<String, Object?>?> read([String? owner]) async => null;
  @override
  Future<bool> write(Object stored, [Object? more]) async => false;
  @override
  Future<void> delete(String owner) async {}
  @override
  Future<void> setAside(String owner) async {}
}

LibraryCacheDatabase _database(File file) => LibraryCacheDatabase(NativeDatabase(file));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  setUp(() async => folder = await Directory.systemTemp.createTemp('library_cache_'));
  tearDown(() async {
    try {
      await folder.delete(recursive: true);
    } catch (_) {}
  });

  File fileNamed(String name) => File('${folder.path}/$name.sqlite');

  /// Keeps [count] films as [library] of [owner], the way a whole fetch does:
  /// pages of [kLibrarySyncPageSize], then the library marked complete.
  Future<Duration> keep(LibraryCacheDatabase db, String owner, String library, int count, {int from = 0}) async {
    final clock = Stopwatch()..start();
    for (var start = 0; start < count; start += kLibrarySyncPageSize) {
      final page = [for (var i = start; i < count && i < start + kLibrarySyncPageSize; i++) _film(from + i)];
      await db.computeWithDatabase(
        computation: writeTask(LibraryWrite(owner: owner, library: library, body: _body(page))),
        connect: LibraryCacheDatabase.new,
      );
    }
    await writeJob(db, LibraryWrite(owner: owner, library: library, complete: true, types: const {'Movie'}));
    return clock.elapsed;
  }

  test('a kept film costs a few hundred bytes, and the measures', () async {
    for (final count in [2000, 10000]) {
      final file = fileNamed('size_$count');
      final db = _database(file);
      final full = await keep(db, 'o', 'films', count);
      // A delta: twenty changed films.
      final clock = Stopwatch()..start();
      await db.computeWithDatabase(
        computation: writeTask(
          LibraryWrite(owner: 'o', library: 'films', body: _body([for (var i = 0; i < 20; i++) _film(i)])),
        ),
        connect: LibraryCacheDatabase.new,
      );
      final delta = clock.elapsed;

      clock.reset();
      final loaded = (await loadLibraryJob(db, 'o', 'films'))!;
      final load = clock.elapsed;
      expect(loaded.entries, hasLength(count));

      // One filter pass and a typed title over the whole library.
      final filter = LocalLibraryQuery(
        const LibraryFilterModel(
          recursive: true,
          types: {FladderItemType.movie: true},
          genres: {'Drama': true},
          sortingOption: SortingOptions.communityRating,
        ),
      );
      filter.run(loaded.entries);
      clock.reset();
      final dramas = filter.run(loaded.entries);
      final filterTime = clock.elapsed;
      expect(dramas, hasLength(count ~/ 5));
      final search = LocalLibraryQuery(
        const LibraryFilterModel(recursive: true, types: {FladderItemType.movie: true}, searchQuery: 'length 12'),
      );
      clock.reset();
      search.run(loaded.entries);
      final searchTime = clock.elapsed;

      final stored = await db.customSelect('SELECT AVG(length(data) + length(id)) AS a FROM library_item').getSingle();
      await db.customStatement('VACUUM');
      await db.close();
      final bytes = file.lengthSync();
      // ignore: avoid_print
      print(
        'library cache, $count films: ${bytes ~/ count} bytes each on disk ($bytes in all), '
        '${stored.read<double>('a').round()} of id and data; '
        'whole fetch written in ${full.inMilliseconds} ms, a delta of 20 in ${delta.inMilliseconds} ms, '
        'read back in ${load.inMilliseconds} ms; a genre filter sorted by rating in ${filterTime.inMicroseconds} µs, '
        'a typed title in ${searchTime.inMicroseconds} µs',
      );
      expect(bytes / count, lessThan(520), reason: 'a few hundred bytes a film');
    }
  });

  test('what is kept reads back as the server sent it, for a card, the filters and the sorts', () {
    final terms = LibraryTerms();
    final server = _film(3);
    final entry = LibraryEntry.fromServer(server, terms, libraryId: 'films');
    final dto = entry.toDto(terms, serverId: 'server', libraryId: 'films');
    expect(dto.name, server['Name']);
    expect(dto.sortName, server['SortName']);
    expect(dto.genres, server['Genres']);
    expect(dto.studios?.single.name, 'Studio 3');
    expect(dto.imageTags?['Primary'], '8d3e9a1f4c7b2e6d5a0f9c8b7a6e5d4c');
    expect(dto.backdropImageTags, ['9f8e7d6c5b4a39281706f5e4d3c2b1a0']);
    expect(dto.imageBlurHashes?.primary?.values.single, 'dQGu*9xu~qxuWBt7j[WBt7WBofj[-;WBofayM{ofayof');
    expect(dto.userData?.playedPercentage, 18.5);
    expect(dto.userData?.isFavorite, false);
    expect(dto.runTimeTicks, 71000000000);
    expect(dto.premiereDate, DateTime.utc(2003, 4, 4));
    expect(entry.genres, ['Action', 'Adventure']);
    expect(entry.userData.positionTicks, 1200000000);
  });

  group('the device answers as the server does', () {
    LibraryEntry film(String name, {String? sortName, String? originalTitle, int year = 2020}) =>
        LibraryEntry.fromServer({
          'Id': name,
          'Name': name,
          'SortName': ?sortName,
          'OriginalTitle': ?originalTitle,
          'Type': 'Movie',
          'ProductionYear': year,
        }, LibraryTerms());

    LocalLibraryQuery query({String search = '', String? letter, SortingOptions sort = SortingOptions.sortName}) =>
        LocalLibraryQuery(
          LibraryFilterModel(
            recursive: true,
            types: const {FladderItemType.movie: true},
            searchQuery: search,
            nameStartsWith: letter,
            sortingOption: sort,
          ),
        );

    final films = [
      film('The Lantern Keeper', sortName: 'lantern keeper'),
      film('Amélie', sortName: 'amelie'),
      film('2001: A Space Odyssey', sortName: '0000002001 space odyssey'),
      film('Les Misérables', sortName: 'les miserables', originalTitle: 'Les Misérables (Original)'),
      film('Spider-Man', sortName: 'spiderman'),
    ];

    List<String> names(List<LibraryEntry> entries) => [for (final entry in entries) entry.name];

    test('titles match without accents, case or punctuation, and the original title too', () {
      expect(names(query(search: 'amelie').run(films)), ['Amélie']);
      expect(names(query(search: 'spider man').run(films)), ['Spider-Man'], reason: 'a hyphen is a space');
      expect(names(query(search: 'Spider-Man').run(films)), ['Spider-Man']);
      expect(names(query(search: 'spiderman').run(films)), isEmpty, reason: 'and is not left out');
      final foreign = [film('千と千尋の神隠し', sortName: '千と千尋の神隠し'), film('Ёлки', sortName: 'елки')];
      expect(names(query(search: '千尋').run(foreign)), ['千と千尋の神隠し']);
      expect(names(query(search: 'ёлки').run(foreign)), ['Ёлки']);
      expect(names(query(search: 'original').run(films)), ['Les Misérables']);
    });

    test('a letter goes by the sort name, a number without its padding, # ahead of A', () {
      expect(names(query(letter: 'L').run(films)), ['The Lantern Keeper', 'Les Misérables']);
      expect(names(query(letter: 'T').run(films)), isEmpty, reason: 'sorted under L, as on the server');
      expect(names(query(letter: '2').run(films)), ['2001: A Space Odyssey']);
      expect(names(query(letter: '#').run(films)), ['2001: A Space Odyssey']);
    });

    test('sorted by sort name', () {
      expect(names(query().run([...films]..sort(LibraryEntry.compareNames))), [
        '2001: A Space Odyssey',
        'Amélie',
        'The Lantern Keeper',
        'Les Misérables',
        'Spider-Man',
      ]);
    });

    test('the letters are counted under the other filters', () {
      final letters = ['#', 'A', 'L', 'S', 'T'];
      expect(query(letter: 'S').letterCounts(films, letters), {'#': 1, 'A': 1, 'L': 2, 'S': 1, 'T': 0});
      expect(query(search: 'original').letterCounts(films, letters), {'#': 0, 'A': 0, 'L': 1, 'S': 0, 'T': 0});
      for (final letter in letters) {
        expect(
          query().letterCounts(films, letters)[letter],
          query(letter: letter).run(films).length,
          reason: 'as many as $letter shows',
        );
      }
    });

    test('what it cannot answer exactly it leaves to the server', () {
      bool answerable(LibraryFilterModel filters, {bool? folds = false}) =>
          LocalLibraryQuery(filters).answerable(keptTypes: const {'Movie', 'Series'}, folds: folds);
      const films = LibraryFilterModel(recursive: true, types: {FladderItemType.movie: true});
      expect(answerable(films), isTrue);
      expect(answerable(films.copyWith(sortingOption: SortingOptions.random)), isFalse);
      expect(answerable(films.copyWith(recursive: false)), isFalse);
      expect(answerable(films.copyWith(audioLanguages: const {'eng': true})), isFalse);
      expect(answerable(films.copyWith(types: const {FladderItemType.episode: true})), isFalse, reason: 'not kept');
      expect(answerable(films.copyWith(types: const {})), isFalse);
      // Collections that may stand in for their films: only where the server
      // is known not to.
      const withCollections = LibraryFilterModel(
        recursive: true,
        types: {FladderItemType.movie: true, FladderItemType.boxset: true},
      );
      expect(answerable(withCollections), isTrue);
      expect(answerable(withCollections, folds: true), isFalse);
      expect(answerable(withCollections, folds: null), isFalse);
      // Which films stand behind which is kept, and every kind asked for.
      bool folded(LibraryFilterModel filters, Set<String> kept) =>
          LocalLibraryQuery(filters).answerable(keptTypes: kept, folds: true, foldedKept: true);
      expect(folded(withCollections, const {'Movie'}), isTrue);
      expect(folded(withCollections, const {'Movie', 'Series'}), isFalse, reason: 'some kinds of the library only');
      expect(LocalLibraryQuery(withCollections.copyWith(searchQuery: 'a')).mayFoldCollections, isFalse);
      expect(
        answerable(withCollections.copyWith(genres: const {'Drama': true}), folds: true),
        isTrue,
        reason: 'a genre stops the server folding',
      );
      // Watched, in progress or rated: a show's comes from its episodes.
      const shows = LibraryFilterModel(recursive: true, types: {FladderItemType.series: true});
      expect(answerable(shows), isTrue);
      expect(answerable(shows.copyWith(itemFilters: const {ItemFilter.isplayed: true})), isFalse);
      expect(answerable(films.copyWith(itemFilters: const {ItemFilter.isplayed: true})), isTrue);
      expect(
        answerable(films.copyWith(itemFilters: const {ItemFilter.isplayed: true, ItemFilter.isunplayed: true})),
        isFalse,
        reason: 'the server goes by one of the two',
      );
    });
  });

  test('past the cap the libraries used least recently go, never the one in use', () async {
    final db = _database(fileNamed('cap'));
    await keep(db, 'o', 'a', 300);
    await keep(db, 'o', 'b', 300);
    await keep(db, 'o', 'c', 300);
    await keep(db, 'other', 'd', 300);
    // a and then b synced, as they were opened; c only read since.
    await writeJob(db, LibraryWrite(owner: 'o', library: 'a', checked: DateTime.now().toUtc()));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await writeJob(db, LibraryWrite(owner: 'o', library: 'b', checked: DateTime.now().toUtc()));
    final one = (await loadLibraryJob(db, 'o', 'c'))!.meta.bytes;
    expect(one, greaterThan(0));

    // Room for two: the oldest goes, unless it is the one in use.
    expect(await evictJob(db, 'o', one * 2 + one ~/ 2, 'c'), ['a']);
    expect(await loadLibraryJob(db, 'o', 'a'), isNull);
    expect(await evictJob(db, 'o', one, 'b'), ['c']);
    expect(await loadLibraryJob(db, 'o', 'b'), isNotNull);
    expect(await loadLibraryJob(db, 'other', 'd'), isNotNull, reason: 'another account\'s cap is its own');
    await db.close();
  });

  test('a library too large to keep is dropped, its rows kept, and left to the server', () async {
    final db = _database(fileNamed('too_big'));
    await keep(db, 'o', 'big', 50);
    await writeJob(
      db,
      LibraryWrite(
        owner: 'o',
        library: 'big',
        member: LibraryMember.row,
        items: [_film(9000)],
        rows: jsonEncode({
          'recommendations': [
            {
              'name': '',
              'kind': 'latest',
              'ids': [_film(9000)['Id']],
            },
          ],
        }),
      ),
    );
    await dropTooBigJob(db, 'o', 'big', DateTime.utc(2026, 12, 1));
    final loaded = (await loadLibraryJob(db, 'o', 'big'))!;
    expect(loaded.entries, isEmpty);
    expect(loaded.meta.complete, isFalse);
    expect(loaded.meta.tooBig, DateTime.utc(2026, 12, 1));
    expect((await loadRowsJob(db, 'o', 'big'))!.entries, hasLength(1));
    await db.close();
  });

  test('a listing takes away what is gone and takes in what other apps marked', () async {
    final db = _database(fileNamed('listing'));
    await keep(db, 'o', 'films', 5);
    final listing = [
      for (var i = 0; i < 5; i++)
        if (i != 2)
          {
            'Id': _film(i)['Id'],
            'UserData': {'Played': i == 1, 'IsFavorite': false, 'PlayCount': 0, 'PlaybackPositionTicks': 0},
          },
      {
        'Id': 'brand-new',
        'UserData': {'Played': false},
      },
    ];
    final result = await writeJob(db, LibraryWrite(owner: 'o', library: 'films', listing: _body(listing)));
    expect(result.removed, [_film(2)['Id']]);
    expect(result.missing, ['brand-new'], reason: 'fetched after it');
    final loaded = (await loadLibraryJob(db, 'o', 'films'))!;
    expect(loaded.entries, hasLength(4));
    final one = loaded.entries.firstWhere((entry) => entry.id == _film(1)['Id']);
    expect(one.userData.played, isTrue);
    expect(one.userData.positionTicks, 0);
    await db.close();
  });

  test('the same account data is the same whichever way it came', () {
    final terms = LibraryTerms();
    const data = UserItemDataDto(playedPercentage: 50, playbackPositionTicks: 600, playCount: 2, key: 'k');
    final item = {..._film(1), 'UserData': data.toJson()};
    final entry = LibraryEntry.fromServer(item, terms);
    // A whole percentage is 50 in the server's JSON, 50.0 in the app's own.
    item['UserData'] = {...data.toJson(), 'PlayedPercentage': 50};
    expect(LibraryEntry.fromServer(item, terms).data, entry.data);
    expect(entry.withUserData(data, terms).data, entry.data);

    // Seen in the text itself, for the hundred of a page.
    expect(entry.saysOfUser(data), isTrue);
    expect(entry.saysOfUser(const UserItemDataDto(playedPercentage: 50, playCount: 2, key: 'k')), isFalse);
    expect(entry.saysOfUser(const UserItemDataDto(key: 'k')), isFalse);
    final untouched = entry.withUserData(const UserItemDataDto(key: 'k'), terms);
    expect(untouched.saysOfUser(const UserItemDataDto(key: 'k', played: false)), isTrue);
    expect(untouched.saysOfUser(data), isFalse);
  });

  test('a write says what it wrote, not what was kept before', () async {
    final db = _database(fileNamed('written'));
    // An earlier fetch cut short: its page is still there.
    await writeJob(db, LibraryWrite(owner: 'o', library: 'films', items: [for (var i = 0; i < 200; i++) _film(i)]));
    final result = await writeJob(
      db,
      LibraryWrite(owner: 'o', library: 'films', items: [for (var i = 200; i < 220; i++) _film(i)]),
    );
    expect(result.writtenBytes, lessThan(result.meta.bytes ~/ 5));
    await db.close();
  });

  test('a folded library keeps its collections and which films they hold', () async {
    final db = _database(fileNamed('folded'));
    await keep(db, 'o', 'films', 6);
    String id(int index) => _film(index)['Id'] as String;
    Map<String, dynamic> collection(String id) => {'Id': id, 'Type': 'BoxSet', 'Name': id, 'SortName': id};

    // The server shows films 0-3 and a collection of the other two.
    final fold = (await readFoldJob(
      db,
      'o',
      'films',
      listingItems: [for (var i = 0; i < 4; i++) _film(i), collection('set')],
    ))!;
    expect(fold.collections, ['set']);
    expect(fold.behind.toSet(), {id(4), id(5)});
    await writeJob(
      db,
      LibraryWrite(
        owner: 'o',
        library: 'films',
        items: [collection('set'), collection('old')],
        member: LibraryMember.collection,
      ),
    );
    final result = await writeJob(db, LibraryWrite(owner: 'o', library: 'films', fold: fold));
    expect(result.removed, ['old'], reason: 'a collection the server shows no more');

    var loaded = (await loadLibraryJob(db, 'o', 'films'))!;
    expect(loaded.entries, hasLength(6), reason: 'the films are all still there');
    expect(loaded.collections.map((entry) => entry.id), ['set']);
    expect(loaded.meta.folds, isTrue);
    expect(loaded.meta.behind, {id(4), id(5)});

    // A listing of the films leaves the collections be.
    await writeJob(
      db,
      LibraryWrite(owner: 'o', library: 'films', listingItems: [for (var i = 0; i < 6; i++) _film(i)]),
    );
    loaded = (await loadLibraryJob(db, 'o', 'films'))!;
    expect(loaded.collections, hasLength(1));

    // Told only that it folds: which films is asked again.
    await writeJob(db, const LibraryWrite(owner: 'o', library: 'films', folds: true));
    expect((await loadLibraryJob(db, 'o', 'films'))!.meta.behind, isNull);
    await db.close();
  });

  test('a listing of nothing empties the library, an answer that is no listing changes nothing', () async {
    final db = _database(fileNamed('emptied'));
    await keep(db, 'o', 'films', 5);
    final broken = utf8.encode('{"error": "busy"}');
    await expectLater(
      writeJob(db, LibraryWrite(owner: 'o', library: 'films', listing: broken)),
      throwsFormatException,
    );
    expect((await loadLibraryJob(db, 'o', 'films'))!.entries, hasLength(5));
    final result = await writeJob(db, LibraryWrite(owner: 'o', library: 'films', listing: _body(const [])));
    expect(result.removed, hasLength(5));
    expect((await loadLibraryJob(db, 'o', 'films'))!.entries, isEmpty);
    await db.close();
  });

  test('a sync is only noted once its last page is in', () async {
    final db = _database(fileNamed('synced'));
    await keep(db, 'o', 'films', 3);
    final before = DateTime.utc(2026, 12, 1), now = DateTime.utc(2026, 12, 2);
    await writeJob(db, LibraryWrite(owner: 'o', library: 'films', synced: before));
    Future<DateTime?> page(int count) async => (await writeJob(
      db,
      LibraryWrite(
        owner: 'o',
        library: 'films',
        body: _body([for (var i = 0; i < count; i++) _film(i)]),
        synced: now,
        syncedBelow: 2,
      ),
    )).meta.synced;
    expect(await page(2), before, reason: 'a full page has more behind it');
    expect(await page(1), now);
    await db.close();
  });

  test('a file of another version starts again', () async {
    final file = fileNamed('migration');
    var db = _database(file);
    await keep(db, 'o', 'films', 3);
    await db.customStatement('PRAGMA user_version = ${LibraryCacheDatabase.version + 4}');
    await db.close();

    db = _database(file);
    expect(await loadLibraryJob(db, 'o', 'films'), isNull, reason: 'emptied, not misread');
    await keep(db, 'o', 'films', 3);
    expect((await loadLibraryJob(db, 'o', 'films'))!.entries, hasLength(3));
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.read<int>('user_version'), LibraryCacheDatabase.version);
    await db.close();
  });

  group('the account', () {
    late LibraryCacheDatabase db;
    const megabyte = 1024 * 1024;
    late ProviderContainer container;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      db = _database(fileNamed('accounts'));
      container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          userProvider.overrideWith(_Accounts.new),
          connectivityStatusProvider.overrideWith(_Online.new),
          jellyfinWebSocketControllerProvider.overrideWith(_NoSocket.new),
          libraryCacheDatabaseProvider.overrideWithValue(db),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    test('libraries that fit one by one stay on the device together, and only so many of them in memory', () async {
      final owner = homeSnapshotOwner(_alex)!;
      for (final library in ['films', 'shows', 'music']) {
        await keep(db, owner, library, 3);
      }
      await db.customStatement('UPDATE library SET bytes = ${5 * megabyte}');
      final cache = container.read(libraryCacheProvider);
      expect(await cache.loadListOf('films', CollectionType.movies), isNotNull);
      expect(await cache.loadListOf('shows', CollectionType.tvshows), isNotNull);
      expect(cache.peekList('shows'), isNotNull);
      expect(cache.peekList('films'), isNull, reason: 'both would take more than one library may');

      // A write of the rows clears up after itself.
      cache.saveRows('films', recommendations: const [], favourites: const [], genres: const []);
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      await cache.readRows('films');
      for (final library in ['films', 'shows', 'music']) {
        expect(await loadLibraryJob(db, owner, library), isNotNull, reason: library);
      }
      expect((await cache.loadListOf('films', CollectionType.movies))?.length, 3, reason: 'read from the disk again');
    });

    LibraryCache cache() => container.read(libraryCacheProvider);
    Future<bool> kept(AccountModel account) async =>
        await loadLibraryJob(db, homeSnapshotOwner(account)!, 'films') != null;

    Future<void> keepFor(AccountModel account) => keep(db, homeSnapshotOwner(account)!, 'films', 3);

    test('signing out deletes the account\'s libraries, and only its', () async {
      cache();
      await keepFor(_alex);
      await keepFor(_sam);
      await cache().forget(_alex);
      expect(await kept(_alex), isFalse);
      expect(await kept(_sam), isTrue);
    });

    test('signing out before the deletion had its turn does not call it off', () async {
      cache();
      await keepFor(_alex);
      final forgotten = cache().forget(_alex);
      (container.read(userProvider.notifier) as _Accounts).become(null);
      await forgotten;
      expect(await kept(_alex), isFalse);
    });

    test('what is deleted is not left in the file', () async {
      cache();
      await keepFor(_alex);
      await keepFor(_sam);
      final file = fileNamed('accounts');
      final title = _film(1)['Name'] as String;
      expect(latin1.decode(file.readAsBytesSync()), contains(title));
      await cache().clearAll();
      expect(latin1.decode(file.readAsBytesSync()), isNot(contains(title)));
    });

    test('while an account signs out nothing of it is read or written', () async {
      await keepFor(_alex);
      await cache().loadListOf('films', CollectionType.movies);
      expect(cache().peekList('films'), isNotNull);
      // Still the one signed in until that is done.
      final forgotten = cache().forget(_alex);
      expect(await cache().loadListOf('films', CollectionType.movies), isNull);
      cache().saveRows('films', recommendations: const [], favourites: const [], genres: const []);
      await forgotten;
      await cache().idle;
      expect(await kept(_alex), isFalse);
      // Signed in again, it is kept again.
      final accounts = container.read(userProvider.notifier) as _Accounts;
      accounts.become(null);
      accounts.become(_alex);
      await cache().idle;
      await keepFor(_alex);
      expect(await cache().loadListOf('films', CollectionType.movies), isNotNull);
    });

    test('the first sign-in since the app started, on another server, deletes the others\'', () async {
      final accounts = container.read(userProvider.notifier) as _Accounts;
      accounts.become(null);
      cache();
      await keepFor(_alex);
      accounts.become(_alexElsewhere);
      await cache().idle;
      expect(await kept(_alex), isFalse);
    });

    test('marked while the library was read off the disk, the mark is in it', () async {
      await keepFor(_alex);
      final loading = cache().loadListOf('films', CollectionType.movies);
      final id = _film(1)['Id'] as String;
      container.read(userDataUpdatesProvider.notifier).note(id, const UserData(isFavourite: true));
      await Future<void>.delayed(Duration.zero);
      final list = (await loading)!;
      expect(list[id]!.userData.favourite, isTrue);
      await cache().idle;
      final stored = (await loadLibraryJob(db, homeSnapshotOwner(_alex)!, 'films'))!;
      expect(stored.entries.firstWhere((entry) => entry.id == id).userData.favourite, isTrue);
    });

    test('an answer asked for before a mark does not take it back', () async {
      await keepFor(_alex);
      final list = (await cache().loadListOf('films', CollectionType.movies))!;
      final id = _film(1)['Id'] as String;
      final before = BaseItemDto(id: id, userData: const UserItemDataDto(isFavorite: false, key: 'k'));
      final asked = cache().heard;
      container.read(userDataUpdatesProvider.notifier).note(id, const UserData(isFavourite: true));
      await Future<void>.delayed(Duration.zero);
      cache().confirm('films', [before], asked: asked);
      expect(list[id]!.userData.favourite, isTrue);
      cache().confirm('films', [before], asked: cache().heard);
      expect(list[id]!.userData.favourite, isFalse, reason: 'one asked for after it is newer');
      await cache().idle;
    });

    test('moving to another server deletes the last server\'s', () async {
      cache();
      await keepFor(_alex);
      await keepFor(_sam);
      final accounts = container.read(userProvider.notifier) as _Accounts;
      // Through nobody signed in, as switching goes.
      accounts.become(null);
      accounts.become(_sam);
      await cache().idle;
      expect(await kept(_alex), isTrue, reason: 'another account on the same server');
      accounts.become(_alexElsewhere);
      await cache().idle;
      expect(await kept(_sam), isFalse, reason: 'the last server\'s went');
      expect(await kept(_alex), isFalse, reason: 'every account of it');
    });

    test('Clear cache deletes every account\'s', () async {
      await keepFor(_alex);
      await keepFor(_sam);
      await cache().clearAll();
      expect(await kept(_alex), isFalse);
      expect(await kept(_sam), isFalse);
    });

    test('a first fetch cut short goes on where it was, and what moved meanwhile is put right', () async {
      final server = _FilmServer([for (var i = 0; i < 3100; i++) _film(i)]);
      final films = ViewModel(
        name: 'Films',
        id: 'films',
        serverId: 'server',
        dateCreated: DateTime(2026),
        canDelete: false,
        canDownload: false,
        parentId: '',
        collectionType: CollectionType.movies,
        playAccess: PlayAccess.full,
        recentlyAdded: const [],
        imageData: null,
        childCount: 0,
        path: null,
      );
      Future<LoadedLibrary> openApp() async {
        final app = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            userProvider.overrideWith(_Accounts.new),
            connectivityStatusProvider.overrideWith(_Online.new),
            jellyfinWebSocketControllerProvider.overrideWith(_NoSocket.new),
            libraryCacheDatabaseProvider.overrideWithValue(db),
            jellyApiProvider.overrideWith(() => _Api(server)),
          ],
        );
        final cache = app.read(libraryCacheProvider)..opened(films);
        for (var i = 0; i < 200 && cache.busy; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        app.dispose();
        return (await loadLibraryJob(db, homeSnapshotOwner(_alex)!, 'films'))!;
      }

      server.goneAfter = 1;
      final cut = await openApp();
      expect(server.pages, [0, 1500]);
      expect((cut.meta.complete, cut.entries.length), (false, 1500));

      // Away, one of the first films goes, one is watched, and an old one
      // comes in among them.
      server
        ..goneAfter = null
        ..pages.clear();
      server.films.removeAt(10);
      server.films[20] = {
        ...server.films[20],
        'UserData': {'Played': true, 'PlayCount': 4},
      };
      server.films.insert(5, _film(9000));

      final whole = await openApp();
      expect(server.pages, [1500, 3000], reason: 'not from the start');
      expect(whole.meta.complete, isTrue);
      expect(whole.entries.map((entry) => entry.id).toSet(), {for (final film in server.films) film['Id']});
      expect(whole.entries.firstWhere((entry) => entry.id == server.films[21]['Id']).userData.played, isTrue);

      // Once it is whole it is not fetched again.
      server.pages.clear();
      await openApp();
      expect(server.pages, isEmpty);
    });

    test('a label with filters reads the libraries on the device, and hears a mark in one of them', () async {
      final owner = homeSnapshotOwner(_alex)!;
      await keep(db, owner, 'films', 1500);
      final server = _FilmServer([for (var i = 0; i < 1500; i++) _film(i)]);
      final labelled = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          sharedPreferencesProvider.overrideWithValue(container.read(sharedPreferencesProvider)),
          userProvider.overrideWith(_Accounts.new),
          connectivityStatusProvider.overrideWith(_Online.new),
          jellyfinWebSocketControllerProvider.overrideWith(_NoSocket.new),
          libraryCacheDatabaseProvider.overrideWithValue(db),
          jellyApiProvider.overrideWith(() => _Api(server)),
          labelLibrariesProvider.overrideWithValue([_view('films')]),
          labelsRemoteProvider.overrideWithValue(_NoLabels()),
          labelsStorageProvider.overrideWithValue(_NoLabels()),
        ],
      );
      addTearDown(labelled.dispose);
      final query = labelMatchesProvider((
        rule: LabelRule().withGenres(['Drama']).withWatched(LabelRuleWatched.unwatched).withCritics(80),
        sort: LabelSort.added,
        row: false,
      ));
      labelled.listen(query, (_, _) {});
      final found = await labelled.read(query.notifier).whole();
      // Every fifth is a drama, and all of those are watched.
      expect(found.titles, isEmpty);
      expect(found.failed, isFalse);

      final id = _film(5)['Id'] as String;
      labelled.read(userDataUpdatesProvider.notifier).note(id, const UserData(played: false));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect([for (final title in labelled.read(query).titles) title.id], [id]);
      expect(labelled.read(query).titles.single.model().name, contains('Length 5'));
      expect(server.pages, isEmpty, reason: 'the server is not asked for the titles');

      // The label a title is in by its filters.
      final label = labelled.read(labelsProvider.notifier).create('Drama', rule: LabelRule().withGenres(['Drama']));
      labelled.listen(labelsByRuleProvider(id), (_, _) {});
      expect(await labelled.read(labelsByRuleProvider(id).future), {label});
      labelled.listen(labelsByRuleProvider(_film(6)['Id'] as String), (_, _) {});
      expect(await labelled.read(labelsByRuleProvider(_film(6)['Id'] as String).future), isEmpty);
      await labelled.read(libraryCacheProvider).idle;
    });

    test('offline nothing is read', () async {
      await keepFor(_alex);
      container.read(connectivityStatusProvider.notifier).state = ConnectionState.offline;
      expect(cache().peekList('films'), isNull);
      expect(await cache().readRows('films'), isNull);
    });
  });
}
