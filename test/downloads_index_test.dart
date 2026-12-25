// The downloads of an installation from before the index: every row is still
// there and as it was, the file stays one the older version opens, and what is
// under a show is found by the index.

import 'dart:io';

import 'package:drift/drift.dart' show ApplyInterceptor, QueryExecutor, QueryInterceptor, Variable;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/user_provider.dart';

import 'dpad/dpad_fakes.dart';

class _Reads extends QueryInterceptor {
  int count = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) {
    count++;
    return super.runSelect(executor, statement, args);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File file;
  late ProviderContainer container;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('downloads_index');
    file = File(p.join(dir.path, 'downloads.sqlite'));
    container = ProviderContainer(overrides: [userProvider.overrideWith(AdminUser.new)]);
  });

  tearDown(() {
    container.dispose();
    dir.deleteSync(recursive: true);
  });

  AppDatabase open() => container.read(Provider.autoDispose((ref) => AppDatabase(ref, NativeDatabase(file))));

  /// The rows as they are in the file, and its version.
  (List<Map<String, Object?>>, int) raw() {
    final db = sqlite3.open(file.path);
    try {
      return ([for (final row in db.select('SELECT * FROM database_items ORDER BY id')) {...row}], db.userVersion);
    } finally {
      db.close();
    }
  }

  test('an older file keeps every row and its version, and gets the index', () async {
    final userId = container.read(userProvider)!.id;
    var db = open();
    await db.insertMultipleEntries([
      for (final (id, parent) in [('show', null), ('s1', 'show'), ('s2', 'show'), ('e1', 's1')])
        SyncedItem(
          id: id,
          userId: userId,
          parentId: parent,
          path: p.join(dir.path, id),
          sortName: id,
          videoFileName: 'video.mkv',
          fileSize: 5,
          unSyncedData: id == 'e1',
          userData: const UserData(playbackPositionTicks: 900, played: true),
        ),
    ]);
    await db.customStatement('DROP INDEX database_items_parent');
    await db.close();
    final before = raw();
    expect(before.$1, hasLength(4));

    // Opened twice: the second time it is there already.
    for (var i = 0; i < 2; i++) {
      db = open();
      expect((await db.getChildren('show').get()).map((row) => row.id), ['s1', 's2']);
      final plan = await db.customSelect(
        'EXPLAIN QUERY PLAN SELECT * FROM database_items WHERE parent_id = ? AND user_id = ?',
        variables: [const Variable('show'), Variable(userId)],
      ).get();
      expect(plan.single.data['detail'], contains('database_items_parent'));
      await db.close();
    }
    final after = raw();
    expect(after.$1, before.$1);
    expect(after.$2, before.$2);
  });

  test('a row is written over without being read first, and only this account\'s', () async {
    final userId = container.read(userProvider)!.id;
    final reads = _Reads();
    final db = container.read(
      Provider.autoDispose((ref) => AppDatabase(ref, NativeDatabase(file).interceptWith(reads))),
    );
    final film = SyncedItem(id: 'film', userId: userId, sortName: 'film', fileSize: 5, path: 'here');
    await db.insertItem(film);
    await db.customStatement(
      "INSERT INTO database_items (user_id, id, sort_name) VALUES ('someone else', 'film', 'theirs')",
    );
    reads.count = 0;
    await db.insertItem(film.copyWith(sortName: 'other', path: null));
    expect(reads.count, 0);
    await db.close();

    final rows = {for (final row in raw().$1) row['user_id']: row};
    expect(rows, hasLength(2));
    expect(rows[userId]!['sort_name'], 'other');
    expect(rows[userId]!['file_size'], 5);
    expect(rows[userId]!['path'], isNull, reason: 'what is gone is written too');
    expect(rows['someone else']!['sort_name'], 'theirs');
  });

  test('a file the index cannot be made in still opens', () async {
    var db = open();
    await db.insertItem(SyncedItem(id: 'film', userId: container.read(userProvider)!.id, sortName: 'film'));
    // Something else by that name.
    await db.customStatement('DROP INDEX database_items_parent');
    await db.customStatement('CREATE TABLE database_items_parent (id INTEGER)');
    await db.close();
    db = open();
    expect((await db.getAllItems.get()).map((row) => row.id), ['film']);
    await db.close();
  });
}
