import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_cache/library_entry.dart';

// What the library cache does with its database, each run on a short-lived
// isolate of its own through drift's computeWithDatabase: the server's
// answers read, the things kept written and read back, none of it on the
// thread that draws the screen. Plain functions of what they are handed, so
// nothing of the app goes with them to the isolate.

/// A library's row in the database: its key, and how far it has got.
class LibraryMeta {
  const LibraryMeta({
    required this.key,
    this.serverId,
    this.synced,
    this.checked,
    this.complete = false,
    this.tooBig,
    this.folds,
    this.behind,
    this.types = const {},
    this.bytes = 0,
    this.played = const [],
  });

  final int key;
  final String? serverId;

  /// From when, on the server's clock, the next sync asks for what changed.
  final DateTime? synced;

  /// When the library was last listed whole, to find what went.
  final DateTime? checked;

  /// Whether every thing of the library has been fetched once.
  final bool complete;

  /// When the library was found too large to keep.
  final DateTime? tooBig;

  /// Whether the server shows collections in place of their films here; null
  /// while not known.
  final bool? folds;

  /// Where it [folds]: the library's own things the server leaves out for the
  /// collections they are in. Null until that has been asked.
  final Set<String>? behind;

  /// The server's kinds of thing it was fetched with.
  final Set<String> types;
  final int bytes;

  /// A library of shows: its shows by when an episode of each was last
  /// played, the latest first, as the server sorts them - the shows never
  /// played after them. Empty for any other library, or before it is known.
  final List<String> played;

  LibraryMeta copyWith({DateTime? Function()? synced, DateTime? Function()? checked, List<String>? played}) =>
      LibraryMeta(
        key: key,
        serverId: serverId,
        synced: synced == null ? this.synced : synced(),
        checked: checked == null ? this.checked : checked(),
        complete: complete,
        tooBig: tooBig,
        folds: folds,
        behind: behind,
        types: types,
        bytes: bytes,
        played: played ?? this.played,
      );

  static LibraryMeta read(QueryRow row) {
    DateTime? time(String column) {
      final value = row.readNullable<int>(column);
      return value == null ? null : DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
    }

    final folds = row.readNullable<int>('folds');
    final types = row.readNullable<String>('types');
    final played = row.readNullable<String>('played');
    final behind = row.readNullable<String>('behind');
    return LibraryMeta(
      key: row.read<int>('lib_key'),
      serverId: row.readNullable<String>('server_id'),
      synced: time('synced'),
      checked: time('checked'),
      complete: row.read<int>('complete') == 1,
      tooBig: time('too_big'),
      folds: folds == null ? null : folds == 1,
      behind: behind == null ? null : (jsonDecode(behind) as List).whereType<String>().toSet(),
      types: types == null ? const {} : (jsonDecode(types) as List).whereType<String>().toSet(),
      bytes: row.read<int>('bytes'),
      played: played == null ? const [] : (jsonDecode(played) as List).whereType<String>().toList(),
    );
  }
}

/// A library read off the disk: its row, the names its things share, and
/// its own things.
class LoadedLibrary {
  const LoadedLibrary(this.meta, this.terms, this.entries, [this.collections = const []]);

  final LibraryMeta meta;
  final LibraryTerms terms;

  /// By name: see [LibraryEntry.compareNames].
  final List<LibraryEntry> entries;

  /// The collections the server shows in place of their films, by name.
  final List<LibraryEntry> collections;
}

/// The Library tab's rows of a library, read off the disk: their layout and
/// the things in them.
class LoadedRows {
  const LoadedRows(this.layout, this.serverId, this.terms, this.entries);

  final String layout;
  final String? serverId;
  final LibraryTerms terms;
  final Map<String, LibraryEntry> entries;
}

const _metaColumns = 'lib_key, server_id, synced, checked, complete, too_big, folds, behind, types, bytes, played';

Future<LibraryMeta?> _meta(LibraryCacheDatabase db, String owner, String library) async {
  final row = await db
      .customSelect(
        'SELECT $_metaColumns FROM library WHERE owner = ? AND library = ?',
        variables: [Variable<String>(owner), Variable<String>(library)],
      )
      .getSingleOrNull();
  return row == null ? null : LibraryMeta.read(row);
}

Future<int> _keyFor(LibraryCacheDatabase db, String owner, String library) async {
  await db.customStatement(
    'INSERT INTO library (owner, library, used) VALUES (?, ?, ?) ON CONFLICT (owner, library) DO NOTHING',
    [owner, library, DateTime.now().millisecondsSinceEpoch],
  );
  return (await _meta(db, owner, library))!.key;
}

Future<LibraryTerms> _terms(LibraryCacheDatabase db, int key) async {
  final row = await db
      .customSelect('SELECT terms FROM library WHERE lib_key = ?', variables: [Variable<int>(key)])
      .getSingleOrNull();
  return LibraryTerms.decode(row?.readNullable<String>('terms'));
}

/// [library]'s own things and where its sync has got, or null when nothing
/// of it is kept.
Future<LoadedLibrary?> loadLibraryJob(LibraryCacheDatabase db, String owner, String library) async {
  final meta = await _meta(db, owner, library);
  if (meta == null) return null;
  final terms = await _terms(db, meta.key);
  final rows = await db
      .customSelect(
        'SELECT id, data, member FROM library_item WHERE lib_key = ? AND member != ${LibraryMember.row}',
        variables: [Variable<int>(meta.key)],
      )
      .get();
  final entries = <LibraryEntry>[];
  final collections = <LibraryEntry>[];
  for (final row in rows) {
    final entry = LibraryEntry.read(row.read<String>('id'), row.read<String>('data'), terms);
    if (entry == null) continue;
    (row.read<int>('member') == LibraryMember.collection ? collections : entries).add(entry..prepare());
  }
  // Sorted here, off the screen's thread: by name is how a library opens.
  return LoadedLibrary(
    meta,
    terms,
    entries..sort(LibraryEntry.compareNames),
    collections..sort(LibraryEntry.compareNames),
  );
}

/// The Library tab's rows of [library], with every thing they name that is
/// kept, or null when none are kept.
Future<LoadedRows?> loadRowsJob(LibraryCacheDatabase db, String owner, String library) async {
  final row = await db
      .customSelect(
        'SELECT lib_key, server_id, rows, terms FROM library WHERE owner = ? AND library = ?',
        variables: [Variable<String>(owner), Variable<String>(library)],
      )
      .getSingleOrNull();
  final layout = row?.readNullable<String>('rows');
  if (row == null || layout == null) return null;
  final key = row.read<int>('lib_key');
  final terms = LibraryTerms.decode(row.readNullable<String>('terms'));
  final ids = _layoutIds(layout);
  final entries = <String, LibraryEntry>{};
  for (var start = 0; start < ids.length; start += 500) {
    final chunk = ids.skip(start).take(500).toList();
    final items = await db
        .customSelect(
          'SELECT id, data FROM library_item WHERE lib_key = ? AND id IN (${List.filled(chunk.length, '?').join(',')})',
          variables: [Variable<int>(key), for (final id in chunk) Variable<String>(id)],
        )
        .get();
    for (final item in items) {
      final entry = LibraryEntry.read(item.read<String>('id'), item.read<String>('data'), terms);
      if (entry != null) entries[entry.id] = entry;
    }
  }
  return LoadedRows(layout, row.readNullable<String>('server_id'), terms, entries);
}

/// Every id a rows layout names, wherever in it.
List<String> _layoutIds(String layout) {
  final ids = <String>{};
  void collect(Object? value) {
    if (value is Map) {
      final list = value['ids'];
      if (list is List) ids.addAll(list.whereType<String>());
      value.values.forEach(collect);
    } else if (value is List) {
      value.forEach(collect);
    }
  }

  try {
    collect(jsonDecode(layout));
  } catch (_) {}
  return ids.toList();
}

/// What a write changes of one library. See [writeJob].
class LibraryWrite {
  const LibraryWrite({
    required this.owner,
    required this.library,
    this.serverId,
    this.body,
    this.items = const [],
    this.member = LibraryMember.own,
    this.remove = const [],
    this.keepOnly,
    this.listing,
    this.listingItems,
    this.rows,
    this.complete,
    this.synced,
    this.syncedBelow,
    this.checked,
    this.tooBig,
    this.folds,
    this.fold,
    this.types,
    this.played,
  });

  final String owner;
  final String library;
  final String? serverId;

  /// An `/Items` answer as the server sent it, read on the isolate.
  final Uint8List? body;

  /// Things as the server sent them, in its own field names.
  final List<Map<String, dynamic>> items;

  /// What [body] and [items] are kept as: see [LibraryMember]. Those only
  /// kept for the rows never overwrite another, as a row's answer carries
  /// fewer fields than the library's.
  final int member;

  /// The library's own things that are gone.
  final List<String> remove;

  /// The library's own things, all of them: any other kept as its own goes.
  final Set<String>? keepOnly;

  /// A listing of the library's things with what the account has done with
  /// them, and nothing else (see `LibraryCache`'s check): anything of its own
  /// not in it is gone, and what it says of the account is taken in.
  final Uint8List? listing;
  final List<Map<String, dynamic>>? listingItems;

  /// The Library tab's rows: their layout. Things kept only for the rows
  /// that it no longer names go.
  final String? rows;

  final bool? complete;
  final DateTime? synced;

  /// [synced] holds only with fewer things than this in the write: a full
  /// page has more behind it, and a sync that stops before those are in has
  /// to ask for them again.
  final int? syncedBelow;
  final DateTime? checked;
  final DateTime? tooBig;

  /// Whether the server folds here, where which films it leaves out is not
  /// known: see [fold], which says both.
  final bool? folds;

  /// What the server's collections leave out: takes the place of what was
  /// kept of it, and any collection it does not name goes.
  final LibraryFold? fold;
  final Set<String>? types;

  /// See [LibraryMeta.played].
  final List<String>? played;
}

/// A library as the server shows it with collections in place of the films
/// they hold: those [collections], and the library's own things left out for
/// them. Both empty where it folds nothing.
class LibraryFold {
  const LibraryFold({required this.collections, required this.behind});

  final List<String> collections;
  final List<String> behind;
}

/// Reads [listing] - every id the server shows of [library] with its
/// collections folded, and what kind each is - against the library's own
/// things. Null when nothing of the library is kept.
Future<LibraryFold?> readFoldJob(
  LibraryCacheDatabase db,
  String owner,
  String library, {
  Uint8List? listing,
  List<Map<String, dynamic>> listingItems = const [],
}) async {
  final meta = await _meta(db, owner, library);
  if (meta == null) return null;
  final shown = <String>{};
  final collections = <String>[];
  for (final item in [...listingItems, ..._itemsOf(listing)]) {
    final id = item['Id'] as String;
    shown.add(id);
    if (item['Type'] == 'BoxSet') collections.add(id);
  }
  if (collections.isEmpty) return const LibraryFold(collections: [], behind: []);
  final own = await db
      .customSelect(
        'SELECT id FROM library_item WHERE lib_key = ? AND member = ${LibraryMember.own}',
        variables: [Variable<int>(meta.key)],
      )
      .get();
  return LibraryFold(
    collections: collections,
    behind: [
      for (final row in own)
        if (!shown.contains(row.read<String>('id'))) row.read<String>('id'),
    ],
  );
}

/// What a write did: the library's own things it changed and took away, the
/// ids a listing named that are not kept, and the names they share now.
class LibraryWriteResult {
  const LibraryWriteResult({
    required this.meta,
    required this.terms,
    this.changed = const [],
    this.collections = const [],
    this.writtenBytes = 0,
    this.removed = const [],
    this.missing = const [],
    this.total,
  });

  final LibraryMeta meta;
  final LibraryTerms terms;
  final List<LibraryEntry> changed;

  /// The collections it wrote: see [LibraryMember.collection].
  final List<LibraryEntry> collections;

  /// What the things in it take, leaving out all that was kept before.
  final int writtenBytes;
  final List<String> removed;
  final List<String> missing;

  /// The count the server gave with [LibraryWrite.body], where it gave one.
  final int? total;
}

/// The things in [body]. Throws where it is no list of things: taken for an
/// empty one, it would empty the library, or end its fetch halfway.
List<Map<String, dynamic>> _itemsOf(Uint8List? body, {void Function(int? total)? total}) {
  if (body == null) return const [];
  Object? decoded;
  try {
    decoded = utf8JsonDecoder.convert(body);
  } on FormatException {
    decoded = json.decode(utf8.decode(body, allowMalformed: true));
  }
  final items = decoded is Map ? decoded['Items'] : null;
  if (decoded is! Map || items is! List) throw const FormatException('not a list of things');
  total?.call(decoded['TotalRecordCount'] is int ? decoded['TotalRecordCount'] as int : null);
  return [
    for (final item in items)
      if (item is Map<String, dynamic> && item['Id'] is String && (item['Id'] as String).isNotEmpty) item,
  ];
}

/// Writes [write] in one transaction.
Future<LibraryWriteResult> writeJob(LibraryCacheDatabase db, LibraryWrite write) async {
  int? total;
  final items = [...write.items, ..._itemsOf(write.body, total: (value) => total = value)];
  final listing = [...?write.listingItems, ..._itemsOf(write.listing)];
  // A listing of nothing counts too: the library was emptied.
  final listed = write.listing != null || write.listingItems != null;
  final changed = <LibraryEntry>[];
  final collections = <LibraryEntry>[];
  var writtenBytes = 0;
  final removed = <String>[];
  final missing = <String>[];
  late LibraryTerms terms;
  late int key;
  await db.transaction(() async {
    key = await _keyFor(db, write.owner, write.library);
    terms = await _terms(db, key);

    // The things, a few hundred to a statement.
    final rows = [for (final item in items) LibraryEntry.fromServer(item, terms, libraryId: write.library)];
    for (final row in rows) {
      row.prepare();
      writtenBytes += row.data.length + row.id.length + kLibraryRowOverhead;
    }
    final upsert = write.member == LibraryMember.row
        ? 'ON CONFLICT (lib_key, id) DO UPDATE SET data = excluded.data WHERE library_item.member = ${LibraryMember.row}'
        : 'ON CONFLICT (lib_key, id) DO UPDATE SET data = excluded.data, member = excluded.member';
    for (var start = 0; start < rows.length; start += 200) {
      final chunk = rows.skip(start).take(200).toList();
      await db.customStatement(
        'INSERT INTO library_item (lib_key, id, member, data) VALUES '
        '${List.filled(chunk.length, '(?, ?, ?, ?)').join(', ')} $upsert',
        [
          for (final row in chunk) ...[key, row.id, write.member, row.data],
        ],
      );
    }
    if (write.member == LibraryMember.own) changed.addAll(rows);
    if (write.member == LibraryMember.collection) collections.addAll(rows);

    final gone = {...write.remove};
    if (write.keepOnly != null || listed) {
      final keep = write.keepOnly ?? {for (final item in listing) item['Id'] as String};
      final stored = await db
          .customSelect(
            'SELECT id, data FROM library_item WHERE lib_key = ? AND member = ${LibraryMember.own}',
            variables: [Variable<int>(key)],
          )
          .get();
      for (final row in stored) {
        final id = row.read<String>('id');
        if (!keep.contains(id)) gone.add(id);
      }
      // What the account has done with each, where the listing says
      // otherwise than what is kept.
      if (listing.isNotEmpty) {
        final byId = {for (final row in stored) row.read<String>('id'): row.read<String>('data')};
        final updates = <(String, String)>[];
        for (final item in listing) {
          final id = item['Id'] as String;
          final data = byId[id];
          if (data == null) {
            missing.add(id);
            continue;
          }
          final fields = jsonDecode(data) as Map<String, dynamic>;
          final fresh = compactItem({'UserData': item['UserData']}, terms)['u'];
          if (jsonEncode(fields['u']) == jsonEncode(fresh)) continue;
          if (fresh == null) {
            fields.remove('u');
          } else {
            fields['u'] = fresh;
          }
          final text = jsonEncode(fields);
          updates.add((id, text));
          final entry = LibraryEntry.read(id, text, terms);
          if (entry != null) changed.add(entry..prepare());
        }
        for (final (id, text) in updates) {
          await db.customStatement('UPDATE library_item SET data = ? WHERE lib_key = ? AND id = ?', [text, key, id]);
        }
      }
    }
    for (final chunk in _chunks(gone.toList(), 500)) {
      await db.customStatement(
        'DELETE FROM library_item WHERE lib_key = ? AND member != ${LibraryMember.row} AND id IN (${List.filled(chunk.length, '?').join(',')})',
        [key, ...chunk],
      );
    }
    removed.addAll(gone);

    if (write.fold case final fold?) {
      final shown = fold.collections.toSet();
      final stored = await db
          .customSelect(
            'SELECT id FROM library_item WHERE lib_key = ? AND member = ${LibraryMember.collection}',
            variables: [Variable<int>(key)],
          )
          .get();
      final unshown = [
        for (final row in stored)
          if (!shown.contains(row.read<String>('id'))) row.read<String>('id'),
      ];
      for (final chunk in _chunks(unshown, 500)) {
        await db.customStatement(
          'DELETE FROM library_item WHERE lib_key = ? AND id IN (${List.filled(chunk.length, '?').join(',')})',
          [key, ...chunk],
        );
      }
      removed.addAll(unshown);
    }

    final rowsLayout = write.rows;
    if (rowsLayout != null) {
      final named = _layoutIds(rowsLayout).toSet();
      final others = await db
          .customSelect(
            'SELECT id FROM library_item WHERE lib_key = ? AND member = ${LibraryMember.row}',
            variables: [Variable<int>(key)],
          )
          .get();
      final unnamed = [
        for (final row in others)
          if (!named.contains(row.read<String>('id'))) row.read<String>('id'),
      ];
      for (final chunk in _chunks(unnamed, 500)) {
        await db.customStatement(
          'DELETE FROM library_item WHERE lib_key = ? AND member = ${LibraryMember.row} AND id IN (${List.filled(chunk.length, '?').join(',')})',
          [key, ...chunk],
        );
      }
    }

    final sets = <String>[];
    final values = <Object?>[];
    void set(String column, Object? value) {
      sets.add('$column = ?');
      values.add(value);
    }

    if (terms.changed) set('terms', terms.encode());
    if (write.serverId != null) set('server_id', write.serverId);
    if (rowsLayout != null) set('rows', rowsLayout);
    if (write.complete != null) set('complete', write.complete! ? 1 : 0);
    final syncedBelow = write.syncedBelow;
    if (write.synced != null && (syncedBelow == null || items.length < syncedBelow)) {
      set('synced', write.synced!.millisecondsSinceEpoch);
    }
    if (write.checked != null) set('checked', write.checked!.millisecondsSinceEpoch);
    if (write.tooBig != null) set('too_big', write.tooBig!.millisecondsSinceEpoch);
    if (write.folds != null) {
      set('folds', write.folds! ? 1 : 0);
      // Only that it does or does not: which films is not known any more.
      set('behind', null);
    }
    if (write.fold case final fold?) {
      set('folds', fold.collections.isEmpty ? 0 : 1);
      set('behind', jsonEncode(fold.behind));
    }
    // Written behind a visit - a sync of it, or the rows it showed: it is in
    // use, where one only read (Home reads several for its genre rows) is not.
    if (write.synced != null || write.checked != null || write.rows != null) {
      set('used', DateTime.now().millisecondsSinceEpoch);
    }
    if (write.types != null) set('types', jsonEncode(write.types!.toList()..sort()));
    if (write.played != null) set('played', jsonEncode(write.played));
    sets.add(
      'bytes = (SELECT COALESCE(SUM(length(data) + length(id) + $kLibraryRowOverhead), 0) '
      'FROM library_item WHERE lib_key = ?)',
    );
    values.add(key);
    await db.customStatement('UPDATE library SET ${sets.join(', ')} WHERE lib_key = ?', [...values, key]);
  });
  final meta = (await _meta(db, write.owner, write.library))!;
  return LibraryWriteResult(
    meta: meta,
    terms: terms,
    changed: changed,
    collections: collections,
    writtenBytes: writtenBytes,
    removed: removed,
    missing: missing,
    total: total,
  );
}

/// What SQLite spends on a thing's row beyond its id and its data: the
/// library's key, the member flag, the record's and the page's own
/// bookkeeping. Measured on files of 2,000 and 10,000 films: about 460 bytes
/// a film on disk for 414 of id and data.
const kLibraryRowOverhead = 48;

Iterable<List<T>> _chunks<T>(List<T> list, int size) sync* {
  for (var start = 0; start < list.length; start += size) {
    yield list.sublist(start, start + size > list.length ? list.length : start + size);
  }
}

/// Takes [ids]' account data in, wherever [owner] keeps them: [userData] in
/// [compactUserData]'s form by id.
Future<void> userDataJob(LibraryCacheDatabase db, String owner, Map<String, Map<String, Object?>> userData) async {
  if (userData.isEmpty) return;
  await db.transaction(() async {
    final ids = userData.keys.toList();
    for (final chunk in _chunks(ids, 500)) {
      final rows = await db
          .customSelect(
            'SELECT i.lib_key AS lib_key, i.id AS id, i.data AS data FROM library_item i '
            'JOIN library l ON l.lib_key = i.lib_key '
            'WHERE l.owner = ? AND i.id IN (${List.filled(chunk.length, '?').join(',')})',
            variables: [Variable<String>(owner), for (final id in chunk) Variable<String>(id)],
          )
          .get();
      for (final row in rows) {
        final fields = jsonDecode(row.read<String>('data')) as Map<String, dynamic>;
        final fresh = userData[row.read<String>('id')]!;
        if (fresh.isEmpty) {
          fields.remove('u');
        } else {
          fields['u'] = fresh;
        }
        await db.customStatement('UPDATE library_item SET data = ? WHERE lib_key = ? AND id = ?', [
          jsonEncode(fields),
          row.read<int>('lib_key'),
          row.read<String>('id'),
        ]);
      }
    }
  });
}

/// Takes [owner]'s libraries used least recently off the disk until the rest
/// fit [cap], never [keep]. The libraries it took.
Future<List<String>> evictJob(LibraryCacheDatabase db, String owner, int cap, String? keep) async {
  final evicted = <String>[];
  await db.transaction(() async {
    final rows = await db
        .customSelect(
          'SELECT lib_key, library, bytes FROM library WHERE owner = ? ORDER BY used ASC',
          variables: [Variable<String>(owner)],
        )
        .get();
    var total = rows.fold<int>(0, (sum, row) => sum + row.read<int>('bytes'));
    for (final row in rows) {
      if (total <= cap) break;
      final library = row.read<String>('library');
      if (library == keep) continue;
      await _deleteLibrary(db, row.read<int>('lib_key'));
      total -= row.read<int>('bytes');
      evicted.add(library);
    }
  });
  return evicted;
}

Future<void> _deleteLibrary(LibraryCacheDatabase db, int key) async {
  await db.customStatement('DELETE FROM library_item WHERE lib_key = ?', [key]);
  await db.customStatement('DELETE FROM library WHERE lib_key = ?', [key]);
}

/// Takes [library]'s own things off the disk - too large to keep - and
/// notes when, so it is not fetched whole again for a while. Its rows stay.
Future<void> dropTooBigJob(LibraryCacheDatabase db, String owner, String library, DateTime when) async {
  await db.transaction(() async {
    final key = await _keyFor(db, owner, library);
    await db.customStatement('DELETE FROM library_item WHERE lib_key = ? AND member != ${LibraryMember.row}', [key]);
    await db.customStatement(
      'UPDATE library SET too_big = ?, complete = 0, synced = NULL, checked = NULL, folds = NULL, behind = NULL, bytes = '
      '(SELECT COALESCE(SUM(length(data) + length(id) + $kLibraryRowOverhead), 0) FROM library_item WHERE lib_key = ?) '
      'WHERE lib_key = ?',
      [when.millisecondsSinceEpoch, key, key],
    );
  });
}

/// Takes everything of [owner] off the disk - every account's, with none.
Future<void> deleteOwnerJob(LibraryCacheDatabase db, String? owner) async {
  await db.transaction(() async {
    if (owner == null) {
      await db.customStatement('DELETE FROM library_item');
      await db.customStatement('DELETE FROM library');
      return;
    }
    await db.customStatement(
      'DELETE FROM library_item WHERE lib_key IN (SELECT lib_key FROM library WHERE owner = ?)',
      [owner],
    );
    await db.customStatement('DELETE FROM library WHERE owner = ?', [owner]);
  });
  await _shrink(db);
}

/// What was deleted out of the file too: SQLite only marks its pages free,
/// with an account's titles still in them.
Future<void> _shrink(LibraryCacheDatabase db) => db.customStatement('VACUUM');

/// Takes every account's libraries off the disk but [server]'s: the app has
/// moved to it, and nothing of another server stays behind.
Future<void> keepOnlyServerJob(LibraryCacheDatabase db, String server) async {
  final prefix = '$server.';
  const others = 'SELECT lib_key FROM library WHERE substr(owner, 1, ?) != ?';
  final found = await db
      .customSelect('$others LIMIT 1', variables: [Variable<int>(prefix.length), Variable<String>(prefix)])
      .get();
  if (found.isEmpty) return;
  await db.transaction(() async {
    await db.customStatement('DELETE FROM library_item WHERE lib_key IN ($others)', [prefix.length, prefix]);
    await db.customStatement('DELETE FROM library WHERE lib_key IN ($others)', [prefix.length, prefix]);
  });
  await _shrink(db);
}

/// A job for `computeWithDatabase`.
typedef LibraryCacheTask<T> = Future<T> Function(LibraryCacheDatabase db);

// Each job as a task made here, at the top level, so the closure that goes to
// the isolate holds its arguments and nothing of whoever asked for it.

LibraryCacheTask<LoadedLibrary?> loadLibraryTask(String owner, String library) =>
    (db) => loadLibraryJob(db, owner, library);

LibraryCacheTask<LoadedRows?> loadRowsTask(String owner, String library) =>
    (db) => loadRowsJob(db, owner, library);

LibraryCacheTask<LibraryWriteResult> writeTask(LibraryWrite write) =>
    (db) => writeJob(db, write);

LibraryCacheTask<LibraryFold?> readFoldTask(
  String owner,
  String library, {
  Uint8List? listing,
  List<Map<String, dynamic>> listingItems = const [],
}) =>
    (db) => readFoldJob(db, owner, library, listing: listing, listingItems: listingItems);

LibraryCacheTask<void> userDataTask(String owner, Map<String, Map<String, Object?>> userData) =>
    (db) => userDataJob(db, owner, userData);

LibraryCacheTask<List<String>> evictTask(String owner, int cap, String? keep) =>
    (db) => evictJob(db, owner, cap, keep);

LibraryCacheTask<void> dropTooBigTask(String owner, String library, DateTime when) =>
    (db) => dropTooBigJob(db, owner, library, when);

LibraryCacheTask<void> deleteOwnerTask(String? owner) =>
    (db) => deleteOwnerJob(db, owner);

LibraryCacheTask<void> keepOnlyServerTask(String server) =>
    (db) => keepOnlyServerJob(db, server);
