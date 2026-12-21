import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/recent_cache.dart';

/// The shape of a library snapshot file. A file of any other version is
/// ignored.
const kLibrarySnapshotSchema = 1;

/// How many posters of a library's grid are kept: its first page, at most.
const kLibrarySnapshotGridItems = 100;

/// How many things of one of the Library tab's rows are kept: more than a
/// wide screen shows; the rest come with the server's answer.
const kLibrarySnapshotRowItems = 12;

/// How many genre rows are kept, and how many things of each. They are dealt
/// anew every session and sit at the bottom of the page.
const kLibrarySnapshotGenreRows = 4;
const kLibrarySnapshotGenreRowItems = 10;

/// What every library snapshot of every account on this device may take
/// together. Past it the least recently used libraries go first.
const kLibrarySnapshotMaxBytes = 2 * 1024 * 1024;

/// A file larger than this is not read: something other than this wrote it.
const _maxFileBytes = 1024 * 1024;

/// How many libraries' snapshots are held in memory, read or written.
const _keptInMemory = 8;

/// How long after the last fresh answer for a library its file is written:
/// the Library tab's rows arrive one after another, and are written once.
const _writeDelay = Duration(seconds: 2);

/// What a poster card draws of a thing, as the server names it: its name and
/// kind, where it sits, its year, its pictures and their blurs, and what the
/// account has done with it. Everything else - the overview, streams, people,
/// genres, paths - comes with the server's answer behind it.
const _cardFields = {
  'ServerId',
  'Id',
  'Name',
  'OriginalTitle',
  'Type',
  'IsFolder',
  'MediaType',
  'CollectionType',
  'LocationType',
  'PlayAccess',
  'CanDelete',
  'CanDownload',
  'ParentId',
  'SeriesId',
  'SeriesName',
  'SeasonId',
  'SeasonName',
  'IndexNumber',
  'IndexNumberEnd',
  'ParentIndexNumber',
  'ProductionYear',
  'PremiereDate',
  'EndDate',
  'DateCreated',
  'DateLastMediaAdded',
  'Status',
  'RunTimeTicks',
  'OfficialRating',
  'CommunityRating',
  'CriticRating',
  'ChildCount',
  'RecursiveItemCount',
  'EpisodeCount',
  'MovieCount',
  'SeriesCount',
  'MediaSourceCount',
  'UserData',
  'ImageTags',
  'BackdropImageTags',
  'ImageBlurHashes',
  'PrimaryImageAspectRatio',
  'ParentBackdropItemId',
  'ParentBackdropImageTags',
  'ParentThumbItemId',
  'ParentThumbImageTag',
  'ParentLogoItemId',
  'ParentLogoImageTag',
  'ParentPrimaryImageItemId',
  'ParentPrimaryImageTag',
  'SeriesPrimaryImageTag',
  'SeriesThumbImageTag',
  'AlbumId',
  'Album',
  'AlbumPrimaryImageTag',
  'AlbumArtist',
  'Artists',
  'ChannelId',
  'PlaylistItemId',
};

/// The blurs a card shows while its picture loads. The backdrop's and the
/// logo's are for the page it opens, which asks for its own.
const _cardBlurs = {'Primary', 'Thumb'};

/// A thing as a library snapshot keeps it: what its card draws, and nothing
/// that [expandCardFields] can say again on reading - the server's id, said
/// once per file, the original title where it is the name, the id again in
/// what the account has done with it.
@visibleForTesting
Map<String, dynamic> cardFieldsOf(BaseItemDto item) {
  // The heavy parts let go of first rather than written out and dropped:
  // the streams and the cast were most of the work.
  final light = item.copyWithWrapped(
    mediaSources: const Wrapped.value(null),
    mediaStreams: const Wrapped.value(null),
    people: const Wrapped.value(null),
    chapters: const Wrapped.value(null),
    trickplay: const Wrapped.value(null),
    externalUrls: const Wrapped.value(null),
    remoteTrailers: const Wrapped.value(null),
    providerIds: const Wrapped.value(null),
    overview: const Wrapped.value(null),
    taglines: const Wrapped.value(null),
    genres: const Wrapped.value(null),
    genreItems: const Wrapped.value(null),
    studios: const Wrapped.value(null),
    tags: const Wrapped.value(null),
    artistItems: const Wrapped.value(null),
  );
  final fields = <String, dynamic>{
    for (final entry in light.toJson().entries)
      if (entry.value != null && _cardFields.contains(entry.key))
        entry.key: entry.value,
  };
  if (fields['OriginalTitle'] == fields['Name']) fields.remove('OriginalTitle');
  if (fields['UserData'] case final Map<String, dynamic> userData
      when userData['ItemId'] == fields['Id']) {
    fields['UserData'] = {...userData}..remove('ItemId');
  }
  if (fields['ImageBlurHashes'] case final Map<String, dynamic> blurs) {
    final kept = {
      for (final entry in blurs.entries)
        if (_cardBlurs.contains(entry.key) && entry.value != null)
          entry.key: entry.value,
    };
    if (kept.isEmpty) {
      fields.remove('ImageBlurHashes');
    } else {
      fields['ImageBlurHashes'] = kept;
    }
  }
  if (fields['PrimaryImageAspectRatio'] case final num ratio) {
    fields['PrimaryImageAspectRatio'] = double.parse(ratio.toStringAsFixed(4));
  }
  return fields;
}

/// [cardFieldsOf]'s fields as the server would say them, on [serverId].
@visibleForTesting
Map<String, dynamic> expandCardFields(
  Map<String, dynamic> fields,
  String? serverId,
) => {
  ...fields,
  if (serverId != null && !fields.containsKey('ServerId')) 'ServerId': serverId,
  if (!fields.containsKey('OriginalTitle') && fields['Name'] != null)
    'OriginalTitle': fields['Name'],
  if (fields['UserData'] case final Map<String, dynamic> userData
      when !userData.containsKey('ItemId'))
    'UserData': {...userData, 'ItemId': fields['Id']},
};

final librarySnapshotProvider = Provider<LibrarySnapshotStore>((ref) {
  final store = LibrarySnapshotStore(ref);
  store._lastOwner = homeSnapshotOwner(ref.read(userProvider));
  ref.listen(
    userProvider.select(homeSnapshotOwner),
    (previous, next) => store._ownerChanged(previous, next),
  );
  ref.onDispose(store.dispose);
  return store;
});

/// The first page of a library's grid, as it opens: under the query it was
/// asked with ([signature]), how many the library holds in all, and which
/// things came first.
class LibrarySnapshotGrid {
  const LibrarySnapshotGrid({
    required this.signature,
    required this.total,
    required this.ids,
  });

  final String signature;
  final int total;
  final List<String> ids;

  Map<String, Object?> toJson() => {
    'signature': signature,
    'total': total,
    'ids': ids,
  };

  static LibrarySnapshotGrid? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final signature = value['signature'];
    final total = value['total'];
    if (signature is! String || total is! int) return null;
    return LibrarySnapshotGrid(
      signature: signature,
      total: total,
      ids: _ids(value['ids']),
    );
  }
}

/// The Library tab's rows of one library: the top rows, the favourites and
/// the genre rows.
class LibrarySnapshotRows {
  const LibrarySnapshotRows({
    required this.recommendations,
    required this.favourites,
    required this.genres,
  });

  final List<HomeSnapshotRow> recommendations;
  final List<String> favourites;
  final List<HomeSnapshotRow> genres;

  Iterable<String> get ids => [
    for (final row in recommendations) ...row.ids,
    ...favourites,
    for (final row in genres) ...row.ids,
  ];

  /// The rows with only the things [keep] says yes to, and no row left empty.
  LibrarySnapshotRows narrowedTo(bool Function(String id) keep) {
    List<HomeSnapshotRow> narrow(List<HomeSnapshotRow> rows) => [
      for (final row in rows)
        if (row.ids.where(keep).toList() case final ids when ids.isNotEmpty)
          HomeSnapshotRow(
            name: row.name,
            type: row.type,
            kind: row.kind,
            ids: ids,
          ),
    ];
    return LibrarySnapshotRows(
      recommendations: narrow(recommendations),
      favourites: favourites.where(keep).toList(),
      genres: narrow(genres),
    );
  }

  Map<String, Object?> toJson() => {
    'recommendations': [for (final row in recommendations) row.toJson()],
    'favourites': favourites,
    'genres': [for (final row in genres) row.toJson()],
  };

  static LibrarySnapshotRows? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    return LibrarySnapshotRows(
      recommendations: HomeSnapshotRow.decodeAll(value['recommendations']),
      favourites: _ids(value['favourites']),
      genres: HomeSnapshotRow.decodeAll(value['genres']),
    );
  }
}

List<String> _ids(Object? value) =>
    value is List ? value.whereType<String>().toList() : const [];

/// One library as it was the last time the server answered for it: its
/// grid's first page and its rows on the Library tab, each where it has been
/// shown, and what the server said about the things in them.
class LibrarySnapshot with SnapshotItems {
  LibrarySnapshot({
    required this.libraryId,
    required this.items,
    required this.rawItems,
    this.serverId,
    this.grid,
    this.rows,
  });

  final String libraryId;

  /// The server every thing in it is on, said once.
  final String? serverId;
  final LibrarySnapshotGrid? grid;
  final LibrarySnapshotRows? rows;

  @override
  final Map<String, BaseItemDto> items;

  /// The same as stored, so what is still there at the next write is not
  /// written out again.
  final Map<String, String> rawItems;

  /// The things either part shows.
  Set<String> get used => {...?grid?.ids, ...?rows?.ids};

  /// The rows as the Library tab shows them, made of [made] where a thing is
  /// in more than one.
  ({
    List<RecommendedModel> recommendations,
    List<ItemBaseModel> favourites,
    List<RecommendedModel> genres,
  })?
  rowModels(Ref ref, [Map<String, ItemBaseModel>? made]) {
    final rows = this.rows;
    if (rows == null) return null;
    made ??= {};
    List<ItemBaseModel> models(Iterable<String> ids) =>
        this.models(ids, made!, ref);
    return (
      recommendations: rows.recommendations
          .map((row) => row.toModel(models))
          .nonNulls
          .toList(),
      favourites: models(rows.favourites),
      genres: rows.genres.map((row) => row.toModel(models)).nonNulls.toList(),
    );
  }

  String encode(String owner) {
    final body = StringBuffer()
      ..write(
        '{"schema":$kLibrarySnapshotSchema,"owner":${jsonEncode(owner)},"library":${jsonEncode(libraryId)},',
      )
      ..write('"server":${jsonEncode(serverId)},')
      ..write(
        '"grid":${jsonEncode(grid?.toJson())},"rows":${jsonEncode(rows?.toJson())},"items":{',
      );
    var first = true;
    for (final id in used) {
      final text = rawItems[id];
      if (text == null) continue;
      if (!first) body.write(',');
      first = false;
      body
        ..write(jsonEncode(id))
        ..write(':')
        ..write(text);
    }
    body.write('}}');
    return body.toString();
  }

  static LibrarySnapshot? decode(
    String text, {
    required String owner,
    required String libraryId,
  }) {
    try {
      final root = jsonDecode(text);
      if (root is! Map<String, dynamic> ||
          root['schema'] != kLibrarySnapshotSchema ||
          root['owner'] != owner ||
          root['library'] != libraryId) {
        return null;
      }
      final stored = root['items'];
      if (stored is! Map<String, dynamic>) return null;
      final serverId = root['server'] is String
          ? root['server'] as String
          : null;
      final items = <String, BaseItemDto>{};
      final raw = <String, String>{};
      stored.forEach((id, value) {
        if (value is! Map<String, dynamic>) return;
        try {
          items[id] = BaseItemDto.fromJson(expandCardFields(value, serverId));
          raw[id] = jsonEncode(value);
        } catch (_) {
          // One thing it cannot read is one card fewer.
        }
      });
      final grid = LibrarySnapshotGrid.decode(root['grid']);
      final rows = LibrarySnapshotRows.decode(root['rows']);
      if (items.isEmpty || (grid == null && rows == null)) return null;
      return LibrarySnapshot(
        libraryId: libraryId,
        items: items,
        rawItems: raw,
        serverId: serverId,
        grid: grid,
        rows: rows,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Reads and decodes a library's file, away from the screen's thread.
LibrarySnapshot? _readLibrarySnapshot(
  (String path, String owner, String libraryId) request,
) {
  try {
    final file = File(request.$1);
    if (!file.existsSync() || file.lengthSync() > _maxFileBytes) return null;
    return LibrarySnapshot.decode(
      file.readAsStringSync(),
      owner: request.$2,
      libraryId: request.$3,
    );
  } catch (_) {
    return null;
  }
}

/// A part of a library waiting to be written.
class _Pending {
  LibrarySnapshotGrid? grid;
  LibrarySnapshotRows? rows;
}

/// Each library as it was the last time the server answered for it, kept on
/// disk per account and library - one file each - so the Library tab's rows
/// and a library's grid show at once and refresh behind what they show.
///
/// Only the grid as the library opens (its own sort and filters, nothing
/// typed) is kept, and only its first [kLibrarySnapshotGridItems]. Things are
/// kept as their cards draw them, not as the server sent them.
///
/// Like [HomeSnapshotStore], the pages hand over what the server said
/// ([remember]) and what they show ([saveGrid], [saveRows]); one write per
/// library follows a moment later, made a few things at a time between frames.
/// Past [kLibrarySnapshotMaxBytes], on this device, the libraries opened least
/// recently go. Nothing is read or written offline, where the pages show the
/// downloads instead.
class LibrarySnapshotStore {
  LibrarySnapshotStore(this.ref);

  final Ref ref;

  final RecentCache<String, LibrarySnapshot> _memory = RecentCache(
    _keptInMemory,
  );
  final Map<String, Future<LibrarySnapshot?>> _reading = {};

  /// What the server said since the last write, by id.
  final Map<String, BaseItemDto> _fresh = {};
  final Map<String, _Pending> _pending = {};
  Timer? _debounce;
  Future<void>? _writing;

  /// Moved on by [reset]: what is under way for another account stops.
  int _epoch = 0;
  bool _disposed = false;

  Directory? _root;
  bool _rootKnown = false;

  Future<Directory?> _folder() async {
    if (!_rootKnown) {
      final home = await ref.read(homeSnapshotDirectoryProvider);
      _root = home == null ? null : Directory(p.join(home.path, 'libraries'));
      _rootKnown = true;
    }
    return _root;
  }

  bool get _nowhere => kIsWeb || _disposed || (_rootKnown && _root == null);

  String? get _owner => homeSnapshotOwner(ref.read(userProvider));

  bool get _offline => ref.read(offlineStateProvider);

  Future<File?> _fileFor(String owner, String libraryId) async {
    final root = await _folder();
    if (root == null) return null;
    return File(
      p.join(
        root.path,
        snapshotFileName(owner),
        '${snapshotFileName(libraryId)}.json',
      ),
    );
  }

  /// [libraryId]'s snapshot if it is in memory, without reading anything.
  LibrarySnapshot? peek(String libraryId) {
    if (_nowhere || _offline) return null;
    return _memory.peek(libraryId);
  }

  /// [libraryId]'s snapshot, from memory or its file; null when there is none
  /// to use. Never fails. Reading it counts as using it.
  Future<LibrarySnapshot?> read(String libraryId) {
    if (_nowhere || _offline) return Future.value(null);
    final kept = _memory.get(libraryId);
    if (kept != null) return Future.value(kept);
    // Let go of once read; not returned, as whenComplete would wait for it.
    return _reading[libraryId] ??= _read(libraryId).whenComplete(() {
      _reading.remove(libraryId);
    });
  }

  Future<LibrarySnapshot?> _read(String libraryId) async {
    final owner = _owner;
    if (owner == null) return null;
    final epoch = _epoch;
    try {
      final file = await _fileFor(owner, libraryId);
      // No isolate started for a library never kept.
      if (file == null || !await file.exists()) return null;
      final snapshot = await compute(_readLibrarySnapshot, (
        file.path,
        owner,
        libraryId,
      ));
      if (snapshot == null || epoch != _epoch || _disposed || _owner != owner) {
        return null;
      }
      // A write made meanwhile is newer.
      final written = _memory.get(libraryId);
      if (written != null) return written;
      _memory[libraryId] = snapshot;
      // Used now: the last to go when the cap is reached.
      file.setLastModified(DateTime.now()).ignore();
      return snapshot;
    } catch (_) {
      return null;
    }
  }

  /// Reads [libraryIds]' snapshots into memory, one after another, so they
  /// show on the first frame of the page that opens them.
  Future<void> warm(Iterable<String> libraryIds) async {
    for (final id in libraryIds.toList()) {
      if (_nowhere || _offline) return;
      if (_memory.containsKey(id)) continue;
      await read(id);
    }
  }

  /// What the server said about things that may be in a library's rows or
  /// grid.
  void remember(Iterable<BaseItemDto>? items) {
    if (items == null || _nowhere) return;
    for (final item in items) {
      final id = item.id;
      if (id != null && id.isNotEmpty) _fresh[id] = item;
    }
  }

  /// [libraryId]'s grid had a fresh first page under [signature]: [ids] in
  /// its order, of [total].
  void saveGrid(
    String libraryId, {
    required String signature,
    required int total,
    required Iterable<String> ids,
  }) {
    if (_nowhere || _offline) return;
    (_pending[libraryId] ??= _Pending()).grid = LibrarySnapshotGrid(
      signature: signature,
      total: total,
      ids: ids.take(kLibrarySnapshotGridItems).toList(),
    );
    _schedule();
  }

  /// [libraryId]'s rows on the Library tab as they are now, with a fresh
  /// answer among them.
  void saveRows(
    String libraryId, {
    required List<RecommendedModel> recommendations,
    required List<ItemBaseModel> favourites,
    required List<RecommendedModel> genres,
  }) {
    if (_nowhere || _offline) return;
    // Cut here, and narrowed to what there is something to write for when
    // written.
    bool any(String _) => true;
    (_pending[libraryId] ??= _Pending()).rows = LibrarySnapshotRows(
      recommendations: [
        for (final row in recommendations)
          ?HomeSnapshotRow.of(row, limit: kLibrarySnapshotRowItems, known: any),
      ],
      favourites: favourites
          .take(kLibrarySnapshotRowItems)
          .map((item) => item.id)
          .toList(),
      genres: [
        for (final row in genres)
          ?HomeSnapshotRow.of(
            row,
            limit: kLibrarySnapshotGenreRowItems,
            known: any,
          ),
      ].take(kLibrarySnapshotGenreRows).toList(),
    );
    _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    final epoch = _epoch;
    _debounce = Timer(_writeDelay, () {
      final previous = _writing ?? Future<void>.value();
      _writing = previous
          .then((_) => _flush(epoch))
          .whenComplete(() => _writing = null);
    });
  }

  /// Writes every library waiting to be.
  Future<void> _flush(int epoch) async {
    final owner = _owner;
    if (owner == null || _disposed || epoch != _epoch || _offline) return;
    final pending = Map.of(_pending);
    _pending.clear();
    final fresh = Map.of(_fresh);
    _fresh.clear();
    var wrote = false;
    for (final MapEntry(key: libraryId, value: parts) in pending.entries) {
      if (_disposed || epoch != _epoch) return;
      wrote |= await _writeLibrary(owner, libraryId, parts, fresh, epoch);
    }
    if (wrote && !_disposed && epoch == _epoch) await _evict(keep: owner);
  }

  Future<bool> _writeLibrary(
    String owner,
    String libraryId,
    _Pending parts,
    Map<String, BaseItemDto> fresh,
    int epoch,
  ) async {
    final file = await _fileFor(owner, libraryId);
    if (file == null) return false;
    // The other part, as it was: a grid written keeps the rows, and the rows
    // the grid.
    final before = await read(libraryId);
    if (_disposed || epoch != _epoch) return false;
    bool has(String id) =>
        fresh.containsKey(id) || (before?.rawItems.containsKey(id) ?? false);
    final grid = switch (parts.grid ?? before?.grid) {
      final grid? => LibrarySnapshotGrid(
        signature: grid.signature,
        total: grid.total,
        ids: grid.ids.where(has).toList(),
      ),
      null => null,
    };
    final rows = (parts.rows ?? before?.rows)?.narrowedTo(has);
    final used = {...?grid?.ids, ...?rows?.ids};

    final raw = <String, String>{};
    final items = <String, BaseItemDto>{};
    for (final id in used) {
      if (fresh.containsKey(id)) continue;
      final text = before?.rawItems[id];
      final item = before?.items[id];
      if (text != null && item != null) {
        raw[id] = text;
        items[id] = item;
      }
    }
    final serverId =
        before?.serverId ??
        fresh.values.map((item) => item.serverId).nonNulls.firstOrNull;
    final encoded = await encodeSnapshotItemsBetweenFrames(
      used.where(fresh.containsKey),
      (id) {
        final fields = cardFieldsOf(fresh[id]!);
        if (fields['ServerId'] == serverId) fields.remove('ServerId');
        raw[id] = jsonEncode(fields);
        // Held as it is stored, not as the server sent it: memory holds the
        // little a card needs, as the file does.
        items[id] = BaseItemDto.fromJson(expandCardFields(fields, serverId));
      },
      stillWanted: () => !_disposed && epoch == _epoch,
    );
    if (!encoded) return false;

    final snapshot = LibrarySnapshot(
      libraryId: libraryId,
      items: items,
      rawItems: raw,
      serverId: serverId,
      grid: grid,
      rows: rows,
    );
    _memory[libraryId] = snapshot;
    final content = snapshot.encode(owner);
    if (_disposed || epoch != _epoch || _owner != owner) return false;
    return writeSnapshotFile(file, content);
  }

  /// Takes the libraries used least recently off the disk until all of them,
  /// every account's together, fit [kLibrarySnapshotMaxBytes]. [keep]'s
  /// memory loses what goes too.
  Future<void> _evict({required String keep}) async {
    final root = await _folder();
    if (root == null) return;
    try {
      if (!await root.exists()) return;
      final files = <(File, int, DateTime)>[];
      await for (final entity in root.list(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        final stat = await entity.stat();
        files.add((entity, stat.size, stat.modified));
      }
      var total = files.fold<int>(0, (sum, file) => sum + file.$2);
      if (total <= kLibrarySnapshotMaxBytes) return;
      files.sort((a, b) => a.$3.compareTo(b.$3));
      final ownFolder = p.join(root.path, snapshotFileName(keep));
      for (final (file, size, _) in files) {
        if (total <= kLibrarySnapshotMaxBytes) break;
        try {
          await file.delete();
        } catch (_) {
          continue;
        }
        total -= size;
        if (p.equals(file.parent.path, ownFolder)) {
          final name = p.basenameWithoutExtension(file.path);
          for (final id in _memory.keys.toList()) {
            if (snapshotFileName(id) == name) _memory.remove(id);
          }
        }
      }
    } catch (_) {
      // A cap not kept this time is kept at the next write.
    }
  }

  /// Another account is signing in, or none: drops what this one had in
  /// memory and stops a write under way.
  void reset() {
    _debounce?.cancel();
    _debounce = null;
    _fresh.clear();
    _pending.clear();
    _memory.clear();
    _reading.clear();
    _epoch++;
  }

  /// Signed in as someone else. On another server, the last server's
  /// libraries are taken off the disk: nothing of one server is kept once the
  /// app has moved to another.
  ///
  /// By the last account signed in, not the one just before: switching goes
  /// through nobody signed in.
  void _ownerChanged(String? previous, String? next) {
    if (previous == next) return;
    reset();
    final last = _lastOwner ?? previous;
    if (next == null) {
      _lastOwner = last;
      return;
    }
    _lastOwner = next;
    if (last != null && _serverOf(last) != _serverOf(next)) {
      _deleteOwner(last).ignore();
    }
  }

  /// The account signed in last, kept while nobody is.
  String? _lastOwner;

  static String _serverOf(String owner) =>
      owner.substring(0, owner.lastIndexOf('.').clamp(0, owner.length));

  /// Deletes [user]'s libraries: signing out leaves nothing of them behind.
  Future<void> forget(AccountModel? user) async {
    final owner = homeSnapshotOwner(user);
    if (owner == null || kIsWeb) return;
    if (owner == _owner) reset();
    await _deleteOwner(owner);
  }

  Future<void> _deleteOwner(String owner) async {
    final root = await _folder();
    if (root == null) return;
    try {
      final folder = Directory(p.join(root.path, snapshotFileName(owner)));
      if (await folder.exists()) await folder.delete(recursive: true);
    } catch (_) {}
  }

  /// Deletes every account's libraries: the cache cleared from the settings.
  Future<void> clearAll() async {
    reset();
    final root = await _folder();
    if (root == null) return;
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
  }
}
