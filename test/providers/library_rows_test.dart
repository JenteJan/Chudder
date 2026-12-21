// The rows a library kept whole on the device makes of itself: what was
// played last (a show once, in the order the server keeps), genre rows that
// follow what is watched, rows too short to show left out, the guess at More
// like this - and what building them costs for a library of 10,000 films.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_cache/library_cache_jobs.dart';
import 'package:chudder/providers/library_cache/library_entry.dart';
import 'package:chudder/providers/library_cache/library_rows.dart';

final _now = DateTime.utc(2026, 12, 21, 20);

const _genres = [
  'Drama',
  'Comedy',
  'Thriller',
  'Action',
  'Horror',
  'Science Fiction',
  'Western',
  'Animation',
  'Documentary',
  'Romance',
  'Crime',
  'Fantasy',
  'Mystery',
  'Family',
  'War',
  'History',
  'Music',
  'Adventure',
];

/// A film as the server sends it to a library's sync.
Map<String, dynamic> _film(
  int index, {
  List<String>? genres,
  DateTime? lastPlayed,
  bool played = false,
  bool favourite = false,
  double? rating,
  int? year,
  String type = 'Movie',
  double? percentage,
  int position = 0,
}) {
  final random = math.Random(index);
  return BaseItemDto(
    id: 'item-$index',
    name: 'A Film With A Title Of Ordinary Length $index',
    type: BaseItemKind.values.firstWhere((kind) => kind.value == type),
    productionYear: year ?? 1970 + random.nextInt(56),
    dateCreated: DateTime.utc(2026, 1, 1).add(Duration(hours: index)),
    communityRating: rating ?? (40 + random.nextInt(50)) / 10,
    runTimeTicks: 71000000000,
    genres:
        genres ??
        {
          _genres[random.nextInt(_genres.length)],
          _genres[random.nextInt(_genres.length)],
          if (random.nextBool()) _genres[random.nextInt(_genres.length)],
        }.toList(),
    studios: [NameGuidPair(name: 'Studio ${random.nextInt(60)}', id: 's')],
    tags: [for (var t = 0; t < 6; t++) 'keyword ${random.nextInt(300)}'],
    imageTags: const {'Primary': '8d3e9a1f4c7b2e6d5a0f9c8b7a6e5d4c'},
    userData: UserItemDataDto(
      played: played,
      isFavorite: favourite,
      lastPlayedDate: lastPlayed,
      playedPercentage: percentage,
      playbackPositionTicks: position,
      key: 'item-$index',
    ),
  ).toJson();
}

List<LibraryEntry> _entries(List<Map<String, dynamic>> items) {
  final terms = LibraryTerms();
  return [for (final item in items) LibraryEntry.fromServer(item, terms)];
}

/// [count] films, a tenth of them played over the last year.
List<Map<String, dynamic>> _library(int count) {
  final random = math.Random(7);
  return [
    for (var i = 0; i < count; i++)
      _film(
        i,
        played: i % 10 == 0,
        lastPlayed: i % 10 == 0 ? _now.subtract(Duration(days: random.nextInt(365))) : null,
        favourite: i % 37 == 0,
        position: i % 97 == 0 ? 1200000000 : 0,
      ),
  ];
}

StoreRows _rows(
  List<LibraryEntry> entries, {
  Set<String> kinds = const {'Movie'},
  List<String> playedShows = const [],
  List<LibraryEntry>? shown,
}) => buildStoreRows(entries, kinds: kinds, shown: shown, playedShows: playedShows, seed: 1, now: _now);

void main() {
  test('recently played: the latest first, each once', () {
    final entries = _entries([
      for (var i = 0; i < 6; i++) _film(i, lastPlayed: _now.subtract(Duration(days: [5, 1, 9, 3, 2, 7][i]))),
      _film(6),
      _film(7),
    ]);
    expect(_rows(entries).recentlyPlayed, ['item-1', 'item-4', 'item-3', 'item-0', 'item-5', 'item-2']);
  });

  test('recently played shows: once each, in the order the server keeps, only those started', () {
    final entries = _entries([
      for (var i = 0; i < 6; i++) _film(i, type: 'Series', percentage: i == 5 ? null : 10.0 * (i + 1)),
    ]);
    final rows = _rows(
      entries,
      kinds: const {'Series'},
      // As the server sorts them by an episode's last play: item-5 never.
      playedShows: const ['item-3', 'item-0', 'item-4', 'item-1', 'item-2', 'item-5'],
    );
    expect(rows.recentlyPlayed, ['item-3', 'item-0', 'item-4', 'item-1', 'item-2']);
  });

  test('what is new shows collections in place of their films where the server does', () {
    final entries = _entries([for (var i = 0; i < 8; i++) _film(i)]);
    // The two newest are in a collection added in between.
    final collection = _entries([
      {..._film(100, type: 'BoxSet'), 'DateCreated': _film(5)['DateCreated'], 'Name': 'Z', 'SortName': 'z'},
    ]);
    final rows = _rows(entries, shown: [...entries.take(6), ...collection]);
    expect(rows.latest, ['item-100', 'item-5', 'item-4', 'item-3', 'item-2', 'item-1', 'item-0']);
    expect(_rows(entries, shown: const []).latest, isEmpty, reason: 'not known yet: left to the server');
  });

  test('a row with too few things is not made', () {
    final entries = _entries([
      for (var i = 0; i < 3; i++) _film(i, lastPlayed: _now.subtract(Duration(days: i))),
      for (var i = 3; i < 10; i++) _film(i),
    ]);
    final rows = _rows(entries);
    expect(rows.recentlyPlayed, isEmpty, reason: 'three played is not a row');
    expect(rows.latest, hasLength(10));
    expect(rows.genres.every((row) => row.ids.length >= kStoreRowMinItems), isTrue);
  });

  test('the genre rows follow what is watched, and keep one for something else', () {
    final items = [
      // Westerns watched this week, comedies a year ago.
      for (var i = 0; i < 6; i++)
        _film(
          i,
          genres: const ['Western'],
          played: true,
          lastPlayed: _now.subtract(Duration(days: i)),
        ),
      for (var i = 6; i < 18; i++)
        _film(
          i,
          genres: const ['Comedy'],
          played: true,
          lastPlayed: _now.subtract(Duration(days: 365 + i)),
        ),
      for (var i = 18; i < 30; i++) _film(i, genres: const ['Western']),
      for (var i = 30; i < 60; i++) _film(i, genres: [_genres[i % 6 + 2]]),
    ];
    final rows = buildStoreRows(_entries(items), kinds: const {'Movie'}, seed: 3, now: _now, genreRows: 3);
    final names = [for (final row in rows.genres) row.genre];
    expect(names.first, 'Western', reason: 'watched most recently comes first');
    expect(names[1], 'Comedy', reason: 'watched more, but long ago');
    expect(names, hasLength(3));
    expect(const ['Western', 'Comedy'], isNot(contains(names[2])), reason: 'one row for something else');
    final western = rows.genres.first.ids;
    expect(
      western.take(12).every((id) => int.parse(id.split('-').last) >= 18),
      isTrue,
      reason: 'what has not been watched first',
    );
  });

  test('a thing the server names a genre of twice is in its row once', () {
    final entries = _entries([
      for (var i = 0; i < 6; i++) _film(i, genres: const ['Drama', 'Drama']),
    ]);
    final drama = storeGenreRows(entries, seed: 1, now: _now).single;
    expect(drama.ids, hasLength(6));
    expect(drama.ids.toSet(), hasLength(6));
  });

  test('with nothing watched the genre rows are dealt, the same all day', () {
    final entries = _entries([for (var i = 0; i < 200; i++) _film(i)]);
    final morning = storeGenreRows(entries, seed: storeRowsSeed('lib', DateTime(2026, 12, 21, 8)), now: _now);
    final evening = storeGenreRows(entries, seed: storeRowsSeed('lib', DateTime(2026, 12, 21, 23)), now: _now);
    final tomorrow = storeGenreRows(entries, seed: storeRowsSeed('lib', DateTime(2026, 12, 22, 8)), now: _now);
    expect(morning, hasLength(kStoreGenreRows));
    expect([for (final row in morning) row.ids], [for (final row in evening) row.ids]);
    expect([for (final row in morning) row.ids], isNot([for (final row in tomorrow) row.ids]));
  });

  test('more like this: shared genres first, then studio, keywords and years', () {
    final source = _film(0, genres: const ['Western', 'Drama'], year: 1990);
    final entries = _entries([
      source,
      _film(1, genres: const ['Western', 'Drama'], year: 1991),
      _film(2, genres: const ['Western'], year: 1990),
      _film(3, genres: const ['Horror'], year: 1990),
      _film(4, genres: const ['Western', 'Drama'], year: 2025),
      _film(5, genres: const ['Western', 'Drama'], year: 1990, type: 'Series'),
    ]);
    final ids = similarIds(entries.first, entries);
    expect(ids.first, 'item-1');
    expect(ids.indexOf('item-4'), lessThan(ids.indexOf('item-2')), reason: 'both genres beat one, years apart');
    expect(ids, isNot(contains('item-0')), reason: 'not itself');
    expect(ids, isNot(contains('item-5')), reason: 'its own kind only');
  });

  test('cost for a library of 10,000 films', () async {
    final items = _library(10000);
    final entries = _entries(items);

    int median(void Function() run, {int times = 7}) {
      run();
      final runs = <int>[];
      for (var i = 0; i < times; i++) {
        final watch = Stopwatch()..start();
        run();
        runs.add(watch.elapsedMicroseconds);
      }
      runs.sort();
      return runs[runs.length ~/ 2];
    }

    final build = median(() => _rows(entries));
    final similar = median(() => similarIds(entries[123], entries));

    // The posters of the Library tab's rows made into models, as the tab
    // does once per change of the library.
    final rows = _rows(entries);
    final ids = {
      ...rows.latest,
      ...rows.favourites,
      ...rows.recentlyPlayed,
      ...rows.highlyRated,
      for (final row in rows.genres) ...row.ids,
    };
    final refProvider = Provider<Ref>((ref) => ref);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ref = container.read(refProvider);
    final terms = LibraryTerms();
    final kept = [for (final item in items) LibraryEntry.fromServer(item, terms)];
    final byId = {for (final entry in kept) entry.id: entry};
    final models = median(() {
      for (final id in ids) {
        ItemBaseModel.fromBaseDto(byId[id]!.toDto(terms), ref);
      }
    }, times: 3);

    // The library read off the disk, as opening the tab does once a session.
    final folder = await Directory.systemTemp.createTemp('library_rows_');
    addTearDown(() async {
      try {
        await folder.delete(recursive: true);
      } catch (_) {}
    });
    final db = LibraryCacheDatabase(NativeDatabase(File('${folder.path}/cache.sqlite')));
    addTearDown(db.close);
    for (var start = 0; start < items.length; start += 1500) {
      await writeJob(
        db,
        LibraryWrite(
          owner: 'o',
          library: 'lib',
          body: utf8.encode(jsonEncode({'Items': items.skip(start).take(1500).toList()})),
        ),
      );
    }
    await writeJob(db, const LibraryWrite(owner: 'o', library: 'lib', complete: true));
    final watch = Stopwatch()..start();
    final loaded = await loadLibraryJob(db, 'o', 'lib');
    final load = watch.elapsedMilliseconds;
    expect(loaded?.entries, hasLength(10000));

    // ignore: avoid_print
    print(
      'store rows cost, 10,000 films: rows ${(build / 1000).toStringAsFixed(1)} ms, '
      'more like this ${(similar / 1000).toStringAsFixed(1)} ms, '
      '${ids.length} poster models ${(models / 1000).toStringAsFixed(1)} ms, '
      'library off the disk $load ms (on its own isolate in the app)',
    );
    expect(rows.genres, hasLength(kStoreGenreRows));
  });
}
