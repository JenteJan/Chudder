// The cache databases are written through a log that is not flushed at every
// write: the artwork index writes for every picture first shown, and each
// write used to wait for the disk several times.

import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'package:chudder/util/artwork_cache_repository.dart';
import 'package:chudder/util/cache_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late String path;
  final setup = cacheDatabaseOptions(() async => '').setup!;

  Object? pragma(Database db, String name) => db.select('PRAGMA $name').first.values.first;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('cache_database_test');
    path = p.join(root.path, 'index.sqlite');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => root.path,
    );
  });

  tearDown(() => root.delete(recursive: true));

  test('a cache database keeps a log and does not flush at every write', () {
    final db = sqlite3.open(path);
    addTearDown(db.close);
    setup(db);
    expect(pragma(db, 'journal_mode'), 'wal');
    expect(pragma(db, 'synchronous'), 1);
  });

  test('a file another copy of the app is writing to still opens', () {
    final other = sqlite3.open(path)..execute('CREATE TABLE t (a INTEGER)');
    addTearDown(other.close);
    other.execute('BEGIN EXCLUSIVE');

    final db = sqlite3.open(path);
    addTearDown(db.close);
    // Waits its turn for a while, then goes on without the log.
    setup(db);

    other.execute('COMMIT');
    // As it was: fewer flushes are only safe with the log.
    expect(pragma(db, 'synchronous'), 2);
    db.execute('INSERT INTO t VALUES (1)');
    expect(other.select('SELECT a FROM t').first['a'], 1);
  });

  test('the artwork index is opened that way, on its own isolate', () async {
    final folder = await Directory(p.join(root.path, 'pictures')).create();
    final repository = ArtworkCacheRepository(directory: () async => folder, databaseName: 'artwork');
    await repository.open();
    await repository.insert(
      CacheObject(
        'https://server/Items/a/Images/Primary',
        key: 'a',
        relativePath: 'a.jpg',
        validTill: DateTime.now().add(const Duration(days: 1)),
      ),
    );
    expect((await repository.get('a'))?.key, 'a');
    await repository.close();

    // Bytes 18 and 19 of the file say how it is written: 2 is with a log.
    final header = await File(p.join(root.path, 'artwork.sqlite')).readAsBytes();
    expect(header.sublist(18, 20), [2, 2]);
  });
}
