import 'dart:io' as io;

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

/// Opens one of the app's cache databases - SQLite through drift, on drift's
/// own background isolate - at [file]: the artwork caches' indexes and the
/// libraries kept on the device. Their contents can always be fetched again,
/// so each is a file of its own that can be deleted on its own.
QueryExecutor openCacheDatabase(String name, Future<io.File> Function() file) => driftDatabase(
  name: name,
  native: DriftNativeOptions(databasePath: () async => (await file()).path),
);

/// The files SQLite keeps for the database at [path]: the file itself and its
/// write-ahead log beside it.
List<String> cacheDatabaseFiles(String path) => [path, '$path-wal', '$path-shm', '$path-journal'];
