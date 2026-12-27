import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:chopper/chopper.dart' as chopper;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_cache/library_cache_jobs.dart';
import 'package:chudder/providers/library_cache/library_entry.dart';
import 'package:chudder/providers/library_cache/library_query.dart';
import 'package:chudder/providers/library_cache/library_rows.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/cache_database.dart';
import 'package:chudder/util/recent_cache.dart';

/// What one library may take on the device: a larger one is never kept, and
/// stays the server's to answer. And what those held in memory may take
/// together, past which the ones used least recently are read again when
/// next opened.
const kLibraryCacheMaxBytes = 8 * 1024 * 1024;

/// What one account's libraries may take on the disk together. Past it the
/// libraries opened least recently go. Room for a few near the limit: films,
/// shows and music that did not fit together were downloaded whole again at
/// every switch between them.
const kLibraryCacheTotalBytes = 3 * kLibraryCacheMaxBytes;

/// How many things one request of a library's whole fetch asks for: a few
/// large pages, not a hundred small ones.
const kLibrarySyncPageSize = 1500;

/// How long after a library's last sync opening it asks what has changed.
const _deltaAfter = Duration(minutes: 2);

/// How long after a library was last listed whole it is listed again, to find
/// what has gone and what other apps marked watched or favourite.
const _checkAfter = Duration(minutes: 15);

/// How long after a library never kept is opened its whole fetch begins.
const _wholeFetchDelay = Duration(seconds: 1);

/// How long a library found too large to keep is left to the server.
const _tooBigRetry = Duration(days: 7);

/// How far before the server's clock at the start of a sync the next one
/// asks from: whatever was being saved as it began is asked for again.
const _syncMargin = Duration(minutes: 1);

/// How many libraries' things are held in memory at once.
const _keptLists = 3;

/// How many libraries' rows are held in memory.
const _keptRows = 8;

/// How long after the last fresh answer for the Library tab's rows they are
/// written: the rows arrive one after another, and are written once.
const _rowsWriteDelay = Duration(seconds: 2);

/// The Library tab's rows kept for a library: how many of each.
const kLibraryRowsRowItems = 12;
const kLibraryRowsGenreRows = kStoreGenreRows;
const kLibraryRowsGenreRowItems = 10;

/// The library cache's database, or null where nothing is kept: on the web,
/// and under the tests, which hand one in.
final libraryCacheDatabaseProvider = Provider<LibraryCacheDatabase?>((ref) {
  if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return null;
  final db = LibraryCacheDatabase(
    openCacheDatabase(
      'library_cache',
      () async => File(p.join((await getApplicationCacheDirectory()).path, 'library_cache.sqlite')),
    ),
  );
  ref.onDispose(db.close);
  return db;
});

final libraryCacheProvider = Provider<LibraryCache>((ref) {
  final cache = LibraryCache(ref, ref.watch(libraryCacheDatabaseProvider));
  cache._lastOwner = homeSnapshotOwner(ref.read(userProvider));
  ref.listen(userProvider.select(homeSnapshotOwner), (previous, next) => cache._ownerChanged(previous, next));
  if (cache._db != null) {
    ref.listen(userDataUpdatesProvider, (_, next) {
      if (next != null) cache._userDataChanged(next.byId);
    });
    ref.listen(libraryChangesProvider, (_, next) {
      if (next != null) cache._libraryChanged(next);
    });
  }
  ref.onDispose(cache.dispose);
  return cache;
});

/// The server's kinds of thing a library of [type] is kept with: what it
/// opens on, but collections, which the server lists with their films only by
/// folding the films away. Null for the kinds of library that are not kept.
Set<String>? keptTypesFor(CollectionType type) => switch (type) {
  CollectionType.movies || CollectionType.tvshows || CollectionType.music => {
    for (final kind in type.defaultTypes)
      if (kind != FladderItemType.boxset)
        for (final dto in kind.dtoKind) ?dto.value,
  },
  _ => null,
};

/// One library's things, held in memory to be filtered and sorted there.
class LibraryList {
  LibraryList._(this.libraryId, LoadedLibrary loaded, this._changed)
    : serverId = loaded.meta.serverId,
      terms = loaded.terms,
      meta = loaded.meta,
      _byId = {for (final entry in loaded.entries) entry.id: entry},
      _collections = {for (final entry in loaded.collections) entry.id: entry},
      _entries = loaded.entries;

  final String libraryId;

  /// Told of every change: see [LibraryCache.changes].
  final void Function(String libraryId) _changed;
  String? serverId;
  LibraryTerms terms;
  LibraryMeta meta;
  final Map<String, LibraryEntry> _byId;

  /// The collections the server shows in place of their films.
  final Map<String, LibraryEntry> _collections;
  List<LibraryEntry>? _entries;
  List<LibraryEntry>? _folded;

  /// Moved on by every change, so an answer worked out from an older list
  /// can tell.
  int version = 0;

  /// Whether every thing of the library is here: only then can it answer.
  bool get complete => meta.complete;
  bool? get folds => meta.folds;
  Set<String> get types => meta.types;

  /// The library's own things, by name (see [LibraryEntry.compareNames]).
  List<LibraryEntry> get entries => _entries ??= _byId.values.toList(growable: false)..sort(LibraryEntry.compareNames);

  /// The library as the server shows it where it [folds]: its collections in
  /// place of the films they hold, by name. Null until that is known.
  List<LibraryEntry>? get foldedEntries {
    final behind = meta.behind;
    if (behind == null) return null;
    return _folded ??= [
      for (final entry in entries)
        if (!behind.contains(entry.id)) entry,
      ..._collections.values,
    ]..sort(LibraryEntry.compareNames);
  }

  /// What the server would choose [query]'s answer from, or null where it
  /// would not be exact: see [LocalLibraryQuery.answerable].
  List<LibraryEntry>? answering(LocalLibraryQuery query) {
    if (!complete || !query.answerable(keptTypes: types, folds: folds, foldedKept: meta.behind != null)) return null;
    return query.mayFoldCollections && folds == true ? foldedEntries : entries;
  }

  int get length => _byId.length;
  LibraryEntry? operator [](String id) => _byId[id] ?? _collections[id];

  final Expando<ItemBaseModel> _models = Expando();

  /// [entry]'s model, as the server's answer would make it, made once.
  ItemBaseModel modelOf(LibraryEntry entry, Ref ref) =>
      _models[entry] ??= ItemBaseModel.fromBaseDto(entry.toDto(terms, serverId: serverId, libraryId: libraryId), ref);

  /// The models of [ids] that are kept, in their order.
  List<ItemBaseModel> modelsOf(Iterable<String> ids, Ref ref) => [
    for (final id in ids)
      if (this[id] case final entry?) modelOf(entry, ref),
  ];

  /// The server's form of [ids] that are kept, as far as a card goes.
  List<BaseItemDto> dtosOf(Iterable<String> ids) => [
    for (final id in ids)
      if (this[id] case final entry?) entry.toDto(terms, serverId: serverId, libraryId: libraryId),
  ];

  /// A library of shows: its shows played most recently first. See
  /// [LibraryMeta.played].
  List<String> get playedShows => meta.played;

  StoreRows? _storeRows;
  (int, int, bool)? _storeRowsFor;

  /// The rows the library makes of itself (see [buildStoreRows]), worked out
  /// once for each change of it and each day. Only for a library kept whole.
  StoreRows storeRows(CollectionType type, {DateTime? now, int genreRows = kStoreGenreRows}) {
    final at = now ?? DateTime.now();
    final seed = storeRowsSeed(libraryId, at);
    // Films have the server's own suggestions; shows have none, so they get
    // the device's row of things like the one finished last.
    final withSimilar = type == CollectionType.tvshows;
    final key = (version, seed ^ genreRows, withSimilar);
    final kept = _storeRows;
    if (kept != null && _storeRowsFor == key) return kept;
    final rows = buildStoreRows(
      entries,
      // Latest is one of the lists the server folds.
      shown: folds == true ? foldedEntries ?? const [] : null,
      kinds: {
        for (final kind in type.itemKinds)
          for (final dto in kind.dtoKind) ?dto.value,
      },
      playedShows: playedShows,
      seed: seed,
      now: at,
      genreRows: genreRows,
      withSimilar: withSimilar,
    );
    _storeRows = rows;
    _storeRowsFor = key;
    return rows;
  }

  void _apply(LibraryWriteResult result) {
    final before = meta;
    meta = result.meta;
    terms = result.terms;
    serverId = result.meta.serverId ?? serverId;
    var differs = !setEquals(before.behind, meta.behind) || before.folds != meta.folds;
    // The same thing again - a sync asks from a little before the last one,
    // and for every collection - is no change: its model is kept with it.
    void put(Map<String, LibraryEntry> kept, List<LibraryEntry> written) {
      for (final entry in written) {
        if (kept[entry.id]?.data == entry.data) continue;
        kept[entry.id] = entry;
        differs = true;
      }
    }

    put(_byId, result.changed);
    put(_collections, result.collections);
    for (final id in result.removed) {
      final own = _byId.remove(id);
      final collection = _collections.remove(id);
      if (own != null || collection != null) differs = true;
    }
    if (differs) {
      _entries = null;
      _folded = null;
      version++;
    }
    // Whole now, which it was not: it can answer from here on.
    if (differs || before.complete != meta.complete) _changed(libraryId);
  }

  /// [entry] in place of the same thing with other account data: its place in
  /// the order by name is the one it had.
  void _replace(LibraryEntry entry) {
    final before = this[entry.id];
    if (before == null) return;
    (_byId.containsKey(entry.id) ? _byId : _collections)[entry.id] = entry;
    for (final list in [_entries, _folded]) {
      final index = list?.indexOf(before) ?? -1;
      if (index >= 0) list![index] = entry;
    }
    version++;
    _changed(libraryId);
  }

  void _setPlayed(List<String> played) {
    meta = meta.copyWith(played: played);
    version++;
  }
}

/// The Library tab's rows of a library: their layout and their things.
class LibraryRowsSnapshot {
  LibraryRowsSnapshot._(this.rows, this._items, this._terms, this._serverId);

  final LibraryRowsLayout rows;
  final Map<String, LibraryEntry> _items;
  final LibraryTerms _terms;
  final String? _serverId;

  /// What the account did with [id] since the rows were written.
  void _take(String id, UserItemDataDto data) {
    final entry = _items[id];
    if (entry != null) _items[id] = entry.withUserData(data, _terms);
  }

  /// The rows as the Library tab shows them, each thing made once however
  /// many rows it is in.
  ({
    List<RecommendedModel> recommendations,
    List<ItemBaseModel> favourites,
    List<RecommendedModel> genres,
    List<RecommendedModel> store,
  })
  rowModels(Ref ref) {
    final made = <String, ItemBaseModel>{};
    List<ItemBaseModel> models(Iterable<String> ids) => [
      for (final id in ids)
        if (_items[id] case final entry?)
          made[id] ??= ItemBaseModel.fromBaseDto(entry.toDto(_terms, serverId: _serverId), ref),
    ];
    return (
      recommendations: rows.recommendations.map((row) => row.toModel(models)).nonNulls.toList(),
      favourites: models(rows.favourites),
      genres: rows.genres.map((row) => row.toModel(models)).nonNulls.toList(),
      store: rows.store.map((row) => row.toModel(models)).nonNulls.toList(),
    );
  }
}

/// The Library tab's rows of one library, as kept: the top rows, the
/// favourites, the genre rows and the rows the device makes of a library
/// kept whole.
class LibraryRowsLayout {
  const LibraryRowsLayout({
    required this.recommendations,
    required this.favourites,
    required this.genres,
    this.store = const [],
  });

  final List<HomeSnapshotRow> recommendations;
  final List<String> favourites;
  final List<HomeSnapshotRow> genres;
  final List<HomeSnapshotRow> store;

  Iterable<String> get ids => [
    for (final row in recommendations) ...row.ids,
    ...favourites,
    for (final row in genres) ...row.ids,
    for (final row in store) ...row.ids,
  ];

  /// The rows with only the things [keep] says yes to, and no row left empty.
  LibraryRowsLayout narrowedTo(bool Function(String id) keep) {
    List<HomeSnapshotRow> narrow(List<HomeSnapshotRow> rows) => [
      for (final row in rows)
        if (row.ids.where(keep).toList() case final ids when ids.isNotEmpty)
          HomeSnapshotRow(name: row.name, type: row.type, kind: row.kind, ids: ids),
    ];
    return LibraryRowsLayout(
      recommendations: narrow(recommendations),
      favourites: favourites.where(keep).toList(),
      genres: narrow(genres),
      store: narrow(store),
    );
  }

  String encode() => jsonEncode({
    'recommendations': [for (final row in recommendations) row.toJson()],
    'favourites': favourites,
    'genres': [for (final row in genres) row.toJson()],
    'store': [for (final row in store) row.toJson()],
  });

  static LibraryRowsLayout? decode(String text) {
    try {
      final value = jsonDecode(text);
      if (value is! Map<String, dynamic>) return null;
      final favourites = value['favourites'];
      return LibraryRowsLayout(
        recommendations: HomeSnapshotRow.decodeAll(value['recommendations']),
        favourites: favourites is List ? favourites.whereType<String>().toList() : const [],
        genres: HomeSnapshotRow.decodeAll(value['genres']),
        store: HomeSnapshotRow.decodeAll(value['store']),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Each library's things kept on the device - per account, in drift (see
/// [LibraryCacheDatabase]) - so its grid filters, sorts, jumps to a letter
/// and searches its titles in memory, at once, while the server is asked the
/// same and its answer replaces what was shown.
///
/// A library opened for the first time is fetched whole in the background,
/// in a few large pages, once its first page is on screen. After that each
/// opening asks only for what changed since the last sync - the server's
/// MinDateLastSaved, on its own clock - and every so often for a listing of
/// every id with what the account has done with it, nothing else: what is
/// not in it is gone, and what other apps marked watched comes with it.
/// Changes this app makes, and those the server pushes, are taken in as they
/// happen.
///
/// Where the server shows collections in place of the films they hold, the
/// collections are kept too, with which films each listing leaves out for
/// them: the films stay the library's own, as a genre or a search shows them.
///
/// The Library tab's rows are kept here too, the things in them in the same
/// form as the library's own.
///
/// Up to [kLibraryCacheTotalBytes] per account, the libraries opened least
/// recently going first; deleted on signing out, on moving to another server
/// and by the settings' Clear cache; nothing read or written offline.
class LibraryCache {
  LibraryCache(this.ref, this._db);

  final Ref ref;
  final LibraryCacheDatabase? _db;

  final RecentCache<String, LibraryList> _lists = RecentCache(_keptLists);
  final Map<String, Future<LibraryList?>> _loading = {};
  final Map<String, Future<LibraryList?>> _passing = {};
  final RecentCache<String, LibraryRowsSnapshot> _rows = RecentCache(_keptRows);
  final Map<String, Future<LibraryRowsSnapshot?>> _readingRows = {};

  final StreamController<String> _changes = StreamController.broadcast();

  /// The library, by id, each time what is kept of it in memory changed: a
  /// sync brought something, or something in it was watched.
  Stream<String> get changes => _changes.stream;

  void _tellOf(String libraryId) {
    if (!_disposed && _changes.hasListener) _changes.add(libraryId);
  }

  /// One write at a time, in order.
  Future<void> _queue = Future.value();

  /// The libraries a sync is under way or waiting for.
  final Set<String> _syncing = {};

  /// What the server said of things that may be in the rows, by id, since
  /// the last write of them.
  final Map<String, BaseItemDto> _fresh = {};
  final Map<String, LibraryRowsLayout> _pendingRows = {};
  Timer? _rowsDebounce;

  /// Moved on by [reset]: what is under way for another account stops.
  int _epoch = 0;
  bool _disposed = false;

  String? get _owner => homeSnapshotOwner(ref.read(userProvider));
  bool get _offline => ref.read(offlineStateProvider);
  bool get _nowhere => _db == null || _disposed || (_leaving != null && _leaving == _owner);

  /// The account being signed out: still the one signed in until that is
  /// done, and nothing of it is read or written again.
  String? _leaving;

  /// The pauses under way: see [_pause].
  final Set<Timer> _pauses = {};

  /// Runs [job] on an isolate of its own with the database, after every job
  /// before it. Null when it failed or the account changed meanwhile.
  ///
  /// [here]: on this isolate instead, the database still answering on its
  /// own - for a job too small to be worth starting an isolate for.
  ///
  /// [always]: whoever is signed in by the time its turn comes - for what is
  /// deleted, which signing out must not call off.
  Future<T?> _run<T>(LibraryCacheTask<T> job, {int? epoch, bool here = false, bool always = false}) {
    final db = _db;
    if (db == null) return Future.value(null);
    final started = epoch ?? _epoch;
    final result = _queue.then((_) async {
      if (_disposed || (!always && started != _epoch)) return null;
      try {
        if (here) return await job(db);
        return await db.computeWithDatabase(computation: job, connect: LibraryCacheDatabase.new);
      } catch (e) {
        debugPrint('Library cache: $e');
        return null;
      }
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  // ---------------------------------------------------------------- lists

  /// [libraryId]'s things if they are in memory, and could answer for it.
  LibraryList? peekList(String libraryId) {
    if (_nowhere || _offline) return null;
    return _lists.peek(libraryId);
  }

  /// [view]'s things, from memory or the disk; null for a library not kept.
  /// Never fails.
  Future<LibraryList?> loadList(ViewModel view) => loadListOf(view.id, view.collectionType);

  /// [loadList] for the library [libraryId] of [type].
  Future<LibraryList?> loadListOf(String libraryId, CollectionType type) {
    if (_nowhere || _offline || keptTypesFor(type) == null) return Future.value(null);
    final kept = _lists.get(libraryId);
    if (kept != null) return Future.value(kept);
    // A block, not an arrow: the future [remove] hands back is this one, and
    // whenComplete would wait on it.
    final epoch = _epoch;
    return _loading[libraryId] ??= _load(libraryId).whenComplete(() {
      if (epoch == _epoch) _loading.remove(libraryId);
    });
  }

  /// [loadList] for who goes through it once: a library that is not in memory
  /// stays there only where it pushes no other out.
  Future<LibraryList?> passList(ViewModel view) {
    final id = view.id;
    if (_nowhere || _offline || keptTypesFor(view.collectionType) == null) return Future.value(null);
    if (_lists.peek(id) case final kept?) return Future.value(kept);
    if (_loading[id] case final loading?) return loading;
    return _passing[id] ??= _load(id, passing: true).whenComplete(() {
      _passing.remove(id);
    });
  }

  /// The thing [id] as a library in memory keeps it, enough to open its page
  /// on while the server is asked for the rest; null where none has it.
  ItemBaseModel? itemFor(String id, Ref ref) => switch (entryFor(id)) {
    (final list, final entry) => list.modelOf(entry, ref),
    null => null,
  };

  /// What a library in memory keeps of the thing [id], with the list it is
  /// in; null where none has it.
  (LibraryList, LibraryEntry)? entryFor(String id) {
    if (_nowhere || _offline) return null;
    for (final library in _lists.keys) {
      final list = _lists.peek(library);
      if (list?[id] case final entry?) return (list!, entry);
    }
    return null;
  }

  /// The device's guess at the things most like [itemId], from a library in
  /// memory that is kept whole and has it; null where none has. Shown only
  /// until the server's own list is in.
  List<ItemBaseModel>? similarTo(String itemId, Ref ref) {
    if (_nowhere || _offline) return null;
    for (final library in _lists.keys) {
      final list = _lists.peek(library);
      final entry = list?[itemId];
      if (list == null || entry == null || !list.complete) continue;
      final ids = similarIds(entry, list.entries);
      return ids.isEmpty ? null : list.modelsOf(ids, ref);
    }
    return null;
  }

  Future<LibraryList?> _load(String libraryId, {bool passing = false}) async {
    final owner = _owner;
    if (owner == null) return null;
    final epoch = _epoch;
    final asked = _tellings;
    final loaded = await _run(loadLibraryTask(owner, libraryId));
    if (loaded == null || epoch != _epoch || _owner != owner) return null;
    final kept = _lists.get(libraryId);
    if (kept != null) return kept;
    final list = LibraryList._(libraryId, loaded, _tellOf);
    if (passing) {
      final held = _lists.keys.fold(0, (bytes, library) => bytes + _lists.peek(library)!.meta.bytes);
      if (_lists.length >= _keptLists || held + list.meta.bytes > kLibraryCacheMaxBytes) {
        _putBack(list, asked);
        return list;
      }
    }
    _lists[libraryId] = list;
    _letListsGo(keep: libraryId);
    // Marked while it was read: on the disk already, behind the read.
    _putBack(list, asked);
    return list;
  }

  /// [view] is on screen and its first page in: brings what is kept of it up
  /// to date, behind the page - fetched whole the first time, its changes
  /// after that.
  ///
  /// [differs]: the server's answer did not match the one from the device -
  /// another count, things the device did not have - so the library is
  /// listed again now, not in a while: what went goes, what came is fetched.
  void opened(ViewModel view, {bool differs = false}) {
    if (_nowhere || _offline || keptTypesFor(view.collectionType) == null) return;
    if (differs && !_agreedLately(view.id)) _listAgain.add(view.id);
    if (!_syncing.add(view.id)) return;
    final epoch = _epoch;
    _sync(view, epoch).then((synced) {
      if (epoch != _epoch) return;
      _syncing.remove(view.id);
      // Asked for while this one was under way. Not after one that failed: a
      // server that cannot answer would be asked again without a pause.
      if (synced && _listAgain.contains(view.id)) opened(view);
    }).ignore();
  }

  /// The libraries to be listed again at their next sync: see [opened].
  final Set<String> _listAgain = {};

  /// When each library was last listed and found to be just what is kept. An
  /// answer that differs all the same differs by the server's own matching
  /// or sorting: listing the library again for it, at every pause in typing,
  /// would find nothing.
  final Map<String, DateTime> _agreed = {};

  bool _agreedLately(String libraryId) {
    final at = _agreed[libraryId];
    return at != null && DateTime.now().toUtc().difference(at) < _checkAfter;
  }

  /// What the account did with things lately, by id, and in which order it
  /// was heard: an answer asked for before it says the opposite, and must not
  /// undo it. See [_putBack].
  final Map<String, (int, UserItemDataDto)> _told = {};
  int _tellings = 0;

  /// How many of those are remembered: more than are marked while one answer
  /// is on its way.
  static const _toldLimit = 2000;

  /// How much has been heard of the account so far, for [confirm].
  int get heard => _tellings;

  /// Whether the account did something with [id] after [asked], so that an
  /// answer asked for then says less than is known here.
  bool toldSince(String id, int asked) => (_told[id]?.$1 ?? 0) > asked;

  void _tell(String id, UserItemDataDto data) {
    _told.remove(id);
    _told[id] = (++_tellings, data);
    if (_told.length > _toldLimit) _told.remove(_told.keys.first);
  }

  /// Puts what was heard since [asked] back over [list], and says what.
  Map<String, Map<String, Object?>> _putBack(LibraryList list, int asked) {
    final newer = <String, Map<String, Object?>>{};
    for (final MapEntry(key: id, value: (heard, data)) in _told.entries) {
      final entry = list[id];
      if (heard <= asked || entry == null) continue;
      list._replace(entry.withUserData(data, list.terms));
      newer[id] = compactUserData(data);
    }
    return newer;
  }

  /// What the server answered for things of [libraryId] that is on screen:
  /// the same things, in their newest form, kept so. Only those already
  /// kept as its own, and only what the account has done with them - an
  /// answer of the grid carries every field the library keeps, but a row's
  /// does not. [asked]: [heard] as the server was asked.
  void confirm(String libraryId, Iterable<BaseItemDto> items, {required int asked}) {
    final list = peekList(libraryId);
    if (list == null) return;
    final changed = <String, Map<String, Object?>>{};
    for (final item in items) {
      final id = item.id;
      final data = item.userData;
      final entry = id == null ? null : list[id];
      if (entry == null || data == null || toldSince(id!, asked) || entry.saysOfUser(data)) continue;
      list._replace(entry.withUserData(data, list.terms));
      changed[id] = compactUserData(data);
    }
    final owner = _owner;
    if (changed.isNotEmpty && owner != null) _run(userDataTask(owner, changed)).ignore();
  }

  /// What the server says of collections in [libraryId] under a query that
  /// may show them in place of their films: whether it does.
  void noteFolding(String libraryId, bool folds) {
    final list = peekList(libraryId);
    final owner = _owner;
    if (list == null || owner == null || list.folds == folds) return;
    _write(list, LibraryWrite(owner: owner, library: libraryId, folds: folds)).ignore();
  }

  /// [asked]: [_tellings] as the server was asked for what [write] holds.
  /// What was heard of the account since is newer, and put back over it.
  Future<LibraryWriteResult?> _write(LibraryList? list, LibraryWrite write, {int? epoch, int? asked}) async {
    final result = await _run(writeTask(write), epoch: epoch);
    if (result == null || list == null || !identical(_lists.peek(list.libraryId), list)) return result;
    list._apply(result);
    if (asked == null) return result;
    final newer = _putBack(list, asked);
    if (newer.isNotEmpty) _run(userDataTask(write.owner, newer), epoch: epoch).ignore();
    return result;
  }

  JellyfinOpenApi get _api => ref.read(jellyApiProvider).api;

  static const _fields = [
    ItemFields.sortname,
    ItemFields.originaltitle,
    ItemFields.genres,
    ItemFields.studios,
    ItemFields.tags,
    ItemFields.datecreated,
    ItemFields.datelastmediaadded,
    ItemFields.primaryimageaspectratio,
    ItemFields.childcount,
  ];

  static const _imageTypes = [ImageType.primary, ImageType.thumb, ImageType.backdrop, ImageType.logo];

  /// One page of [view]'s things as the library keeps them: [types], every
  /// level down, collections never folded over their films.
  Future<(chopper.Response<BaseItemDtoQueryResult>, Uint8List?)> _page(
    ViewModel view,
    Set<String> types, {
    int? startIndex,
    int? limit,
    DateTime? since,
    List<String>? ids,
    bool listing = false,
    bool folded = false,
    bool count = false,
  }) => _timed(
    () => _api.usersUserIdItemsGet(
      userId: ref.read(userProvider)?.id,
      parentId: ids == null ? view.id : null,
      ids: ids,
      recursive: true,
      includeItemTypes: ids == null ? _kinds(types, collections: folded) : null,
      collapseBoxSetItems: folded ? null : false,
      isMissing: false,
      sortBy: const [ItemSortBy.datecreated, ItemSortBy.sortname],
      sortOrder: const [SortOrder.ascending],
      startIndex: startIndex,
      limit: limit,
      minDateLastSaved: since,
      fields: listing ? const [] : _fields,
      enableImages: !listing,
      imageTypeLimit: listing ? null : 1,
      enableImageTypes: listing ? null : _imageTypes,
      enableUserData: !folded,
      enableTotalRecordCount: count,
    ),
  );

  static List<BaseItemKind> _kinds(Set<String> types, {bool collections = false}) => [
    for (final type in {...types, if (collections) 'BoxSet'})
      BaseItemKind.values.firstWhere((kind) => kind.value == type),
  ];

  /// How long each answer took: see [_serverTime].
  static final Expando<Duration> _took = Expando();

  static Future<(chopper.Response<T>, Uint8List?)> _timed<T>(Future<chopper.Response<T>> Function() call) async {
    final clock = Stopwatch()..start();
    final answer = await withRawBody(call);
    _took[answer.$1] = clock.elapsed;
    return answer;
  }

  /// The server's clock as it was asked, a little early: see [_syncMargin].
  /// Its Date is from when it began to answer - after the library was read,
  /// which for a large page is long enough to save something in between.
  static DateTime _serverTime(chopper.Response<dynamic> response) {
    final header = response.base.headers['date'];
    DateTime? date;
    if (header != null) {
      try {
        date = HttpDate.parse(header);
      } catch (_) {}
    }
    // Without the server's own, this device's clock, with room for the two
    // to disagree.
    return (date ?? DateTime.now().toUtc().subtract(const Duration(minutes: 10)))
        .subtract(_syncMargin)
        .subtract(_took[response] ?? Duration.zero);
  }

  static List<Map<String, dynamic>> _decoded(chopper.Response<BaseItemDtoQueryResult> response, Uint8List? bytes) {
    if (bytes != null) return const [];
    // No answer at all is not an empty library.
    final body = response.body;
    if (body == null) throw StateError('no body');
    // A client that decoded the body itself, like the fake one.
    return [
      for (final item in body.items ?? const <BaseItemDto>[])
        if (item.id?.isNotEmpty == true) item.toJson(),
    ];
  }

  bool _stillWanted(int epoch, String owner) => !_disposed && epoch == _epoch && _owner == owner && !_offline;

  /// Waits [time], or for good where the account goes meanwhile: nobody is
  /// left to wait for.
  Future<void> _pause(Duration time) {
    final done = Completer<void>();
    late final Timer timer;
    timer = Timer(time, () {
      _pauses.remove(timer);
      done.complete();
    });
    _pauses.add(timer);
    return done.future;
  }

  void _dropPauses() {
    for (final timer in _pauses) {
      timer.cancel();
    }
    _pauses.clear();
  }

  /// Whether a time on the server's clock is longer ago than [age]. One ahead
  /// of this device's clock says nothing of how long ago it was, and counts.
  static bool _olderThan(DateTime time, Duration age) => DateTime.now().toUtc().difference(time).abs() > age;

  /// Brings [view] up to date. False when the server could not say.
  Future<bool> _sync(ViewModel view, int epoch) async {
    final owner = _owner;
    final types = keptTypesFor(view.collectionType);
    if (owner == null || types == null) return false;
    final list = await loadList(view) ?? await _create(view, owner, types, epoch);
    if (list == null || !_stillWanted(epoch, owner)) return false;
    final tooBig = list.meta.tooBig;
    if (tooBig != null && !_olderThan(tooBig, _tooBigRetry)) {
      _listAgain.remove(view.id);
      return true;
    }
    try {
      if (!list.complete || !setEquals(list.types, types)) {
        // The posters of the page just opened first: a whole library is a
        // few megabytes beside them.
        await _pause(_wholeFetchDelay);
        if (!_stillWanted(epoch, owner)) return false;
        if (await _fetchWhole(view, list, owner, types, epoch)) await _fetchPlayedShows(view, list, owner, epoch);
        _listAgain.remove(view.id);
        return true;
      }
      var refold = list.folds == null || (list.folds == true && list.meta.behind == null);
      final synced = list.meta.synced;
      if (synced == null || _olderThan(synced, _deltaAfter)) {
        final kept = list.length;
        if (!await _fetchChanged(view, list, owner, epoch)) return true;
        // Something new may be in a collection.
        refold = refold || (list.folds == true && list.length != kept);
        await _fetchPlayedShows(view, list, owner, epoch);
      }
      final checked = list.meta.checked;
      if (_listAgain.contains(view.id) || checked == null || _olderThan(checked, _checkAfter)) {
        await _check(view, list, owner, epoch);
        _listAgain.remove(view.id);
      } else if (refold) {
        await _refold(view, list, owner, epoch);
      }
      return true;
    } catch (e) {
      // The next opening tries again; the server answers meanwhile.
      debugPrint('Library cache: sync of ${view.id} stopped: $e');
      return false;
    }
  }

  /// An empty list for a library never kept, to be filled.
  Future<LibraryList?> _create(ViewModel view, String owner, Set<String> types, int epoch) async {
    final result = await _run(
      writeTask(LibraryWrite(owner: owner, library: view.id, serverId: view.serverId)),
      epoch: epoch,
    );
    if (result == null || !_stillWanted(epoch, owner)) return null;
    final list = LibraryList._(view.id, LoadedLibrary(result.meta, result.terms, const []), _tellOf);
    _lists[view.id] = list;
    return list;
  }

  /// Every thing of the library, a page at a time. False when it is not kept
  /// after all.
  ///
  /// Goes on where an earlier fetch was cut short - the app closed, the
  /// connection gone - rather than from the start, which on a slow connection
  /// might never get to the end. What moved in the meantime is put right after
  /// it, as for any library not opened for a while.
  Future<bool> _fetchWhole(ViewModel view, LibraryList list, String owner, Set<String> types, int epoch) async {
    final goesOn = !list.complete && list.meta.synced != null && setEquals(list.types, types);
    if (!goesOn && !list.complete && list.length > 0) {
      // Of an older fetch, or of other kinds: not the first so many things.
      final result = await _write(
        list,
        LibraryWrite(owner: owner, library: view.id, remove: list._byId.keys.toList()),
        epoch: epoch,
      );
      if (result == null || !_stillWanted(epoch, owner)) return false;
    }
    final seen = <String>{};
    DateTime? synced = goesOn ? list.meta.synced : null;
    var start = goesOn ? list.length : 0;
    int? total;
    while (true) {
      await afterPlaybackStart(ref, wanted: () => !_disposed, pause: _pause);
      final asked = _tellings;
      final (response, bytes) = await _page(
        view,
        types,
        startIndex: start,
        limit: kLibrarySyncPageSize,
        count: start == 0,
      );
      if (!_stillWanted(epoch, owner)) return false;
      if (!response.isSuccessful) throw StateError('HTTP ${response.statusCode}');
      synced ??= _serverTime(response);
      final result = await _write(
        list,
        LibraryWrite(
          owner: owner,
          library: view.id,
          serverId: view.serverId,
          body: bytes,
          items: _decoded(response, bytes),
          types: types,
          // From when the first things are: a fetch that goes on later asks
          // what changed since.
          synced: start == 0 && !list.complete ? synced : null,
        ),
        epoch: epoch,
        asked: asked,
      );
      if (result == null || !_stillWanted(epoch, owner)) return false;
      total ??= result.total ?? response.body?.totalRecordCount;
      final count = result.changed.length;
      seen.addAll(result.changed.map((entry) => entry.id));
      // Too large to keep, by the first page's measure or the bytes written:
      // the server answers for it, as before. The page's own bytes: an
      // earlier fetch cut short left things of its own.
      final estimate = count > 0 && start == 0 && total != null ? result.writtenBytes / count * total : 0;
      if (estimate > kLibraryCacheMaxBytes || result.meta.bytes > kLibraryCacheMaxBytes) {
        await _dropTooBig(list, owner, epoch);
        return false;
      }
      if (count < kLibrarySyncPageSize) break;
      start += count;
    }
    final result = await _write(
      list,
      LibraryWrite(
        owner: owner,
        library: view.id,
        keepOnly: goesOn ? null : seen,
        complete: true,
        synced: synced,
        checked: goesOn ? null : DateTime.now().toUtc(),
      ),
      epoch: epoch,
    );
    if (result == null || !_stillWanted(epoch, owner)) return false;
    await _evict(owner, keep: view.id, epoch: epoch);
    if (goesOn) {
      if (!await _fetchChanged(view, list, owner, epoch)) return false;
      await _check(view, list, owner, epoch);
    } else {
      await _refold(view, list, owner, epoch);
    }
    return true;
  }

  /// How many shows of a library the order they were played in is kept for.
  static const _playedShows = 50;

  /// A library of shows: its shows by when an episode of each was last
  /// played - an order the server keeps and the shows' own data does not
  /// carry, as the episodes are not kept. One small request, ids only.
  Future<void> _fetchPlayedShows(ViewModel view, LibraryList list, String owner, int epoch) async {
    if (!list.complete || !list.types.contains(BaseItemKind.series.value)) return;
    final response = await _api.usersUserIdItemsGet(
      userId: ref.read(userProvider)?.id,
      parentId: view.id,
      recursive: true,
      includeItemTypes: const [BaseItemKind.series],
      sortBy: const [ItemSortBy.seriesdateplayed, ItemSortBy.sortname],
      sortOrder: const [SortOrder.descending],
      limit: _playedShows,
      fields: const [],
      enableImages: false,
      enableUserData: false,
      enableTotalRecordCount: false,
    );
    if (!_stillWanted(epoch, owner) || !response.isSuccessful) return;
    final played = [
      for (final item in response.body?.items ?? const <BaseItemDto>[])
        if (item.id case final id? when id.isNotEmpty) id,
    ];
    if (listEquals(played, list.playedShows)) return;
    await _write(
      list,
      LibraryWrite(owner: owner, library: view.id, played: played),
      epoch: epoch,
    );
  }

  /// Asks whether the server shows collections in place of their films here,
  /// as the page asks by default, and which: the answer moves with the
  /// library's setting and with every collection made. Whether that changed
  /// what is kept.
  ///
  /// Where it does not fold, one count says so. Where it does, a listing of
  /// ids says which films it leaves out, and the collections come after it as
  /// the library's own things do.
  Future<bool> _refold(ViewModel view, LibraryList list, String owner, int epoch) async {
    try {
      if (list.folds != true) {
        final (response, bytes) = await _page(view, list.types, folded: true, listing: true, limit: 0, count: true);
        if (!_stillWanted(epoch, owner) || !response.isSuccessful) return false;
        final total = bytes == null ? response.body?.totalRecordCount : _totalOf(bytes);
        if (total == null) return false;
        if (total == list.length) {
          if (list.folds == false) return false;
          await _write(
            list,
            LibraryWrite(owner: owner, library: view.id, folds: false),
            epoch: epoch,
          );
          return true;
        }
      }
      final (response, bytes) = await _page(view, list.types, folded: true, listing: true);
      if (!_stillWanted(epoch, owner) || !response.isSuccessful) return false;
      final fold = await _run(
        readFoldTask(owner, view.id, listing: bytes, listingItems: _decoded(response, bytes)),
        epoch: epoch,
      );
      if (fold == null || !_stillWanted(epoch, owner)) return false;
      final before = list.version;
      final fetched = <String>{};
      await _fetchByIds(
        view,
        list,
        fold.collections,
        owner,
        epoch,
        member: LibraryMember.collection,
        onPage: (result) => fetched.addAll(result.collections.map((entry) => entry.id)),
      );
      // One of them missing, the library as the server shows it is not known.
      if (!_stillWanted(epoch, owner) || !fetched.containsAll(fold.collections)) return false;
      await _write(
        list,
        LibraryWrite(owner: owner, library: view.id, fold: fold),
        epoch: epoch,
      );
      return list.version != before;
    } catch (e) {
      debugPrint('Library cache: the collections of ${view.id} are not known: $e');
      return false;
    }
  }

  static int? _totalOf(Uint8List bytes) {
    final body = utf8JsonDecoder.convert(bytes);
    return body is Map && body['TotalRecordCount'] is int ? body['TotalRecordCount'] as int : null;
  }

  /// The things [ids] names, a hundred to a request: each id is some forty
  /// letters of its address, and servers refuse one past 8 KB. False when a
  /// page of them did not come.
  Future<bool> _fetchByIds(
    ViewModel view,
    LibraryList list,
    List<String> ids,
    String owner,
    int epoch, {
    int member = LibraryMember.own,
    void Function(LibraryWriteResult result)? onPage,
  }) async {
    for (var start = 0; start < ids.length; start += 100) {
      final asked = _tellings;
      final (page, bytes) = await _page(view, list.types, ids: ids.skip(start).take(100).toList());
      if (!_stillWanted(epoch, owner) || !page.isSuccessful) return false;
      final result = await _write(
        list,
        LibraryWrite(owner: owner, library: view.id, body: bytes, items: _decoded(page, bytes), member: member),
        epoch: epoch,
        asked: asked,
      );
      if (result == null) return false;
      onPage?.call(result);
    }
    return true;
  }

  /// What changed since the last sync. False when the library is not kept
  /// any more.
  Future<bool> _fetchChanged(ViewModel view, LibraryList list, String owner, int epoch) async {
    final since = list.meta.synced;
    if (since == null) return true;
    DateTime? synced;
    var start = 0;
    while (true) {
      final asked = _tellings;
      final (response, bytes) = await _page(
        view,
        list.types,
        since: since,
        startIndex: start,
        limit: kLibrarySyncPageSize,
      );
      if (!_stillWanted(epoch, owner)) return false;
      if (!response.isSuccessful) throw StateError('HTTP ${response.statusCode}');
      synced ??= _serverTime(response);
      final result = await _write(
        list,
        LibraryWrite(
          owner: owner,
          library: view.id,
          body: bytes,
          items: _decoded(response, bytes),
          synced: synced,
          syncedBelow: kLibrarySyncPageSize,
        ),
        epoch: epoch,
        asked: asked,
      );
      if (result == null || !_stillWanted(epoch, owner)) return false;
      if (result.changed.length < kLibrarySyncPageSize) break;
      start += result.changed.length;
    }
    if (list.meta.bytes > kLibraryCacheMaxBytes) {
      await _dropTooBig(list, owner, epoch);
      return false;
    }
    await _evict(owner, keep: view.id, epoch: epoch);
    return true;
  }

  /// Every id of the library, with what the account has done with each and
  /// nothing else: what is not in it goes, what other apps marked comes in,
  /// and anything new it names that the last sync missed is fetched.
  Future<void> _check(ViewModel view, LibraryList list, String owner, int epoch) async {
    final asked = _tellings;
    final (response, bytes) = await _page(view, list.types, listing: true);
    if (!_stillWanted(epoch, owner)) return;
    if (!response.isSuccessful) throw StateError('HTTP ${response.statusCode}');
    final result = await _write(
      list,
      LibraryWrite(
        owner: owner,
        library: view.id,
        listing: bytes,
        listingItems: bytes == null ? _decoded(response, bytes) : null,
        checked: DateTime.now().toUtc(),
      ),
      epoch: epoch,
      asked: asked,
    );
    if (result == null || !_stillWanted(epoch, owner)) return;
    if (!await _fetchByIds(view, list, result.missing, owner, epoch)) return;
    final refolded = await _refold(view, list, owner, epoch);
    if (result.missing.isEmpty && result.removed.isEmpty && result.changed.isEmpty && !refolded) {
      _agreed[view.id] = DateTime.now().toUtc();
    } else {
      _agreed.remove(view.id);
    }
  }

  Future<void> _dropTooBig(LibraryList list, String owner, int epoch) async {
    final when = DateTime.now().toUtc();
    await _run(dropTooBigTask(owner, list.libraryId, when), epoch: epoch);
    _lists.remove(list.libraryId);
  }

  Future<void> _evict(String owner, {String? keep, int? epoch}) async {
    final evicted = await _run(evictTask(owner, kLibraryCacheTotalBytes, keep), epoch: epoch);
    if (evicted == null || _owner != owner) return;
    for (final library in evicted) {
      _lists.remove(library);
      _rows.remove(library);
    }
    _letListsGo(keep: keep);
  }

  /// Lets the lists used least recently out of memory once they take more
  /// than [kLibraryCacheMaxBytes] together - not [keep], nor one being
  /// brought up to date, which has to be there for what comes in.
  void _letListsGo({String? keep}) {
    var total = 0;
    for (final library in _lists.keys) {
      total += _lists.peek(library)!.meta.bytes;
    }
    for (final library in _lists.keys.toList()) {
      if (total <= kLibraryCacheMaxBytes) return;
      if (library == keep || _syncing.contains(library)) continue;
      total -= _lists.remove(library)!.meta.bytes;
    }
  }

  /// Things marked watched, unwatched or favourite - here or, through the
  /// server, anywhere - taken into every library that keeps them.
  void _userDataChanged(Map<String, UserData> byId) {
    final owner = _owner;
    if (_nowhere || _offline || owner == null || byId.isEmpty) return;
    final compact = <String, Map<String, Object?>>{};
    final playedNow = <LibraryList, List<String>>{};
    for (final MapEntry(key: id, value: data) in byId.entries) {
      final dto = UserData.toDto(data);
      compact[id] = compactUserData(dto);
      _tell(id, dto);
      for (final library in _rows.keys) {
        _rows.peek(library)!._take(id, dto);
      }
      for (final library in _lists.keys.toList()) {
        final list = _lists.peek(library)!;
        final entry = list[id];
        if (entry == null) continue;
        final kept = entry.withUserData(dto, list.terms);
        // A show whose episodes were just watched: the server says so of the
        // show, its season and the episode together. It goes to the front of
        // the shows played, as the server's own order will have it.
        if (entry.type == 'Series' && _watchedMore(entry.userData, kept.userData)) {
          (playedNow[list] ??= []).add(id);
        }
        list._replace(kept);
      }
    }
    _run(userDataTask(owner, compact)).ignore();
    for (final MapEntry(key: list, value: ids) in playedNow.entries) {
      final played = [...ids, ...list.playedShows.where((id) => !ids.contains(id))].take(_playedShows).toList();
      list._setPlayed(played);
      _write(list, LibraryWrite(owner: owner, library: list.libraryId, played: played)).ignore();
    }
  }

  /// Whether a show's data says more of it was watched than before.
  static bool _watchedMore(LibraryUserData before, LibraryUserData after) =>
      (after.played && !before.played) ||
      (after.percentage ?? 0) > (before.percentage ?? 0) ||
      (before.unplayed > 0 && after.unplayed < before.unplayed);

  /// What the server says was removed goes at once; for what was added or
  /// changed, the libraries in memory ask what changed when next opened.
  void _libraryChanged(LibraryChange change) {
    final owner = _owner;
    if (_nowhere || _offline || owner == null) return;
    for (final library in _lists.keys.toList()) {
      final list = _lists.peek(library)!;
      if (change.overflow || change.addsOrRemoves || change.updatedAny(list._byId.keys)) {
        _agreed.remove(library);
        list.meta = list.meta.copyWith(
          synced: () => list.meta.synced?.subtract(_deltaAfter),
          checked: () => change.overflow ? null : list.meta.checked,
        );
      }
      final gone = [
        for (final id in change.removed)
          if (list[id] != null) id,
      ];
      // A collection made, changed or gone moves which films stand behind
      // one: asked again at the next sync, the server answering till then.
      final refold =
          list.folds == true && (change.updatedAny(list._collections.keys) || gone.any(list._collections.containsKey));
      if (gone.isNotEmpty || refold) {
        _write(list, LibraryWrite(owner: owner, library: library, remove: gone, folds: refold ? true : null)).ignore();
      }
    }
  }

  // ---------------------------------------------------------------- rows

  /// [libraryId]'s rows on the Library tab if they are in memory.
  LibraryRowsSnapshot? peekRows(String libraryId) {
    if (_nowhere || _offline) return null;
    return _rows.peek(libraryId);
  }

  /// [libraryId]'s rows on the Library tab as last kept, from memory or the
  /// disk; null when there are none to use. Never fails.
  Future<LibraryRowsSnapshot?> readRows(String libraryId) {
    if (_nowhere || _offline) return Future.value(null);
    final kept = _rows.get(libraryId);
    if (kept != null) return Future.value(kept);
    final epoch = _epoch;
    return _readingRows[libraryId] ??= _readRows(libraryId).whenComplete(() {
      if (epoch == _epoch) _readingRows.remove(libraryId);
    });
  }

  Future<LibraryRowsSnapshot?> _readRows(String libraryId) async {
    final owner = _owner;
    if (owner == null) return null;
    final epoch = _epoch;
    final loaded = await _run(loadRowsTask(owner, libraryId), here: true);
    if (loaded == null || epoch != _epoch || _owner != owner) return null;
    final layout = LibraryRowsLayout.decode(loaded.layout);
    if (layout == null) return null;
    final kept = _rows.get(libraryId);
    if (kept != null) return kept;
    final snapshot = LibraryRowsSnapshot._(
      layout.narrowedTo(loaded.entries.containsKey),
      loaded.entries,
      loaded.terms,
      loaded.serverId,
    );
    _rows[libraryId] = snapshot;
    return snapshot;
  }

  /// Reads [libraryIds]' rows into memory, one after another, so they show
  /// on the first frame of the tab that opens them.
  Future<void> warmRows(Iterable<String> libraryIds) async {
    for (final id in libraryIds.toList()) {
      if (_nowhere || _offline) return;
      if (_rows.containsKey(id)) continue;
      await readRows(id);
    }
  }

  /// What the server said about things that may be in a library's rows.
  void remember(Iterable<BaseItemDto>? items) {
    if (items == null || _nowhere) return;
    for (final item in items) {
      final id = item.id;
      if (id != null && id.isNotEmpty) _fresh[id] = item;
    }
  }

  /// [libraryId]'s rows on the Library tab as they are now, with a fresh
  /// answer among them.
  void saveRows(
    String libraryId, {
    required List<RecommendedModel> recommendations,
    required List<ItemBaseModel> favourites,
    required List<RecommendedModel> genres,
    List<RecommendedModel> store = const [],
  }) {
    if (_nowhere || _offline) return;
    bool any(String _) => true;
    _pendingRows[libraryId] = LibraryRowsLayout(
      recommendations: [
        for (final row in recommendations) ?HomeSnapshotRow.of(row, limit: kLibraryRowsRowItems, known: any),
      ],
      favourites: favourites.take(kLibraryRowsRowItems).map((item) => item.id).toList(),
      genres: [
        for (final row in genres) ?HomeSnapshotRow.of(row, limit: kLibraryRowsGenreRowItems, known: any),
      ].take(kLibraryRowsGenreRows).toList(),
      store: [for (final row in store) ?HomeSnapshotRow.of(row, limit: kLibraryRowsRowItems, known: any)],
    );
    _rowsDebounce?.cancel();
    final epoch = _epoch;
    _rowsDebounce = Timer(_rowsWriteDelay, () => _flushRows(epoch));
  }

  Future<void> _flushRows(int epoch) async {
    final owner = _owner;
    if (owner == null || _disposed || epoch != _epoch || _offline) return;
    final pending = Map.of(_pendingRows);
    _pendingRows.clear();
    final fresh = Map.of(_fresh);
    _fresh.clear();
    for (final MapEntry(key: libraryId, value: layout) in pending.entries) {
      final before = await readRows(libraryId);
      if (_disposed || epoch != _epoch) return;
      // The library's own things, kept already, the rows made of it name too.
      final own = _lists.peek(libraryId);
      bool known(String id) => fresh.containsKey(id) || (before?._items.containsKey(id) ?? false) || own?[id] != null;
      final narrowed = layout.narrowedTo(known);
      final used = narrowed.ids.toSet();
      final result = await _run(
        writeTask(
          LibraryWrite(
            owner: owner,
            library: libraryId,
            member: LibraryMember.row,
            items: [
              for (final id in used)
                if (fresh[id] case final item?) item.toJson(),
            ],
            rows: narrowed.encode(),
          ),
        ),
        epoch: epoch,
      );
      if (result == null || epoch != _epoch) return;
      _rows.remove(libraryId);
      await readRows(libraryId);
    }
    await _evict(owner, epoch: epoch);
  }

  // ---------------------------------------------------------------- accounts

  /// Another account is signing in, or none: drops what this one had in
  /// memory and stops what is under way.
  void reset() {
    _dropPauses();
    _rowsDebounce?.cancel();
    _rowsDebounce = null;
    _fresh.clear();
    _pendingRows.clear();
    _lists.clear();
    _loading.clear();
    _rows.clear();
    _readingRows.clear();
    _syncing.clear();
    _listAgain.clear();
    _agreed.clear();
    _told.clear();
    _epoch++;
  }

  /// The account signed in last, kept while nobody is.
  String? _lastOwner;

  /// Signed in as someone else. On another server, every other server's
  /// libraries are taken off the disk: nothing of one server is kept once the
  /// app has moved to another.
  ///
  /// By the last account signed in, not the one just before: switching goes
  /// through nobody signed in. With none signed in yet since the app started,
  /// the last one is not known, and the disk is asked.
  void _ownerChanged(String? previous, String? next) {
    if (previous == next) return;
    reset();
    _leaving = null;
    final last = _lastOwner ?? previous;
    if (next == null) {
      _lastOwner = last;
      return;
    }
    _lastOwner = next;
    if (last == null || _serverOf(last) != _serverOf(next)) {
      _run(keepOnlyServerTask(_serverOf(next)), always: true).ignore();
    }
  }

  static String _serverOf(String owner) => owner.substring(0, owner.lastIndexOf('.').clamp(0, owner.length));

  /// Deletes [user]'s libraries: signing out leaves nothing of them behind.
  Future<void> forget(AccountModel? user) async {
    final owner = homeSnapshotOwner(user);
    if (owner == null || _nowhere) return;
    if (owner == _owner) {
      reset();
      _leaving = owner;
    }
    await _run(deleteOwnerTask(owner), always: true);
  }

  /// Deletes every account's libraries: the cache cleared from the settings.
  Future<void> clearAll() async {
    if (_nowhere) return;
    reset();
    await _run(deleteOwnerTask(null), always: true);
  }

  /// Every write asked for so far, done: for the tests.
  @visibleForTesting
  Future<void> get idle => _queue;

  /// Whether a library is being brought up to date: for the tests.
  @visibleForTesting
  bool get busy => _syncing.isNotEmpty;

  void dispose() {
    _disposed = true;
    _changes.close();
    _dropPauses();
    _rowsDebounce?.cancel();
  }
}
