import 'package:drift/drift.dart';

/// What a row of `library_item` is kept as.
abstract final class LibraryMember {
  /// Only kept for the Library tab's rows (an episode in Continue).
  static const row = 0;

  /// One of the library's own things.
  static const own = 1;

  /// A collection the server shows in place of the films it holds.
  static const collection = 2;
}

/// The libraries kept on the device, in SQLite through drift - the same setup
/// as the artwork caches' indexes (see `openCacheDatabase`), in a file of its
/// own beside them.
///
/// Its own file rather than a table in an artwork index: those are one per
/// artwork cache, opened and closed with the cache manager's connections,
/// emptied with their pictures and built again when the cache's settings
/// change. A library is kept by different rules - per account, under its own
/// cap - and outlives all of that.
///
/// Two tables:
///
/// - `library`: one row per account and library - the account as
///   `homeSnapshotOwner` names it (server and user), when it was last opened,
///   how far its sync has got, the names its things share (see
///   `LibraryTerms`), the Library tab's rows for it, and for a library of
///   shows the ones played most recently first (`played`).
/// - `library_item`: one row per thing, keyed by the library's row and the
///   thing's id, holding what its card, the filters and the sorts read (see
///   `compactItem`). `member` says what it is there as: see [LibraryMember].
///
/// Where the server shows collections in place of their films, `behind` names
/// the films it leaves out for them.
///
/// A cache: a file of another version is emptied and started again, whatever
/// the version, rather than carried over.
class LibraryCacheDatabase extends GeneratedDatabase {
  LibraryCacheDatabase(super.executor);

  static const version = 3;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  Iterable<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  int get schemaVersion => version;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => _create(),
    // Up or down: what is kept can always be fetched again.
    onUpgrade: (m, from, to) async {
      await customStatement('DROP TABLE IF EXISTS library_item');
      await customStatement('DROP TABLE IF EXISTS library');
      await _create();
    },
  );

  Future<void> _create() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS library (
        lib_key INTEGER PRIMARY KEY,
        owner TEXT NOT NULL,
        library TEXT NOT NULL,
        server_id TEXT,
        used INTEGER NOT NULL DEFAULT 0,
        synced INTEGER,
        checked INTEGER,
        complete INTEGER NOT NULL DEFAULT 0,
        too_big INTEGER,
        folds INTEGER,
        behind TEXT,
        types TEXT,
        terms TEXT NOT NULL DEFAULT '[]',
        rows TEXT,
        played TEXT,
        bytes INTEGER NOT NULL DEFAULT 0,
        UNIQUE (owner, library)
      )''');
    await customStatement('''
      CREATE TABLE IF NOT EXISTS library_item (
        lib_key INTEGER NOT NULL,
        id TEXT NOT NULL,
        member INTEGER NOT NULL,
        data TEXT NOT NULL,
        PRIMARY KEY (lib_key, id)
      ) WITHOUT ROWID''');
  }
}
