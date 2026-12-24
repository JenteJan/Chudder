import 'dart:io' as io;

import 'package:flutter/foundation.dart';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

/// Opens one of the app's cache databases - SQLite through drift, on drift's
/// own background isolate - at [file]: the artwork caches' indexes and the
/// libraries kept on the device. Their contents can always be fetched again,
/// so each is a file of its own that can be deleted on its own.
QueryExecutor openCacheDatabase(String name, Future<io.File> Function() file) => driftDatabase(
  name: name,
  native: cacheDatabaseOptions(() async => (await file()).path),
);

/// How a cache database is opened.
///
/// With a write-ahead log that is not flushed to the disk at every write.
/// SQLite's own way is a journal and several flushes for each one, and the
/// artwork index writes once for every picture first shown in a run: 4 to 8
/// milliseconds each on a PC, more on a television's flash, with the next
/// pictures' lookups waiting behind them. This way a write takes a twentieth
/// of a millisecond. A power cut can lose the last few, which are fetched
/// again; it does not damage the file. The app being killed loses nothing.
///
/// Not for the downloads: what those hold cannot be fetched again.
///
/// `setup` is sent to the background isolate, so nothing here may be captured
/// by a closure: it would be sent along.
@visibleForTesting
DriftNativeOptions cacheDatabaseOptions(Future<String> Function() path) => DriftNativeOptions(
  databasePath: path,
  setup: (db) {
    // Several copies of the app on a PC share these files: one that finds the
    // other writing waits its turn instead of failing.
    db.execute('PRAGMA busy_timeout = 2000');
    try {
      final mode = db.select('PRAGMA journal_mode = WAL').first['journal_mode'];
      // Only with the log: with the old journal, fewer flushes can damage the
      // file.
      if (mode == 'wal') db.execute('PRAGMA synchronous = NORMAL');
    } catch (_) {
      // Another copy is in the middle of something. The file is opened as it
      // was, only slower; the next start tries again.
    }
  },
);

/// The files SQLite keeps for the database at [path]: the file itself and its
/// write-ahead log beside it.
List<String> cacheDatabaseFiles(String path) => [path, '$path-wal', '$path-shm', '$path-journal'];
