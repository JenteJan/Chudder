// Downloads read off the screen's thread come out as they do read on it, and
// a file changed since is read again.

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/user_provider.dart';

import 'dpad/dpad_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ProviderContainer container;
  late AppDatabase db;

  File dataOf(String id) => File(p.join(dir.path, id, 'data.json'));

  void writeData(String id, String type, String name, {int? season, int? number}) {
    dataOf(id)
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({
        'Id': id,
        'Name': name,
        'Type': type,
        'ParentIndexNumber': ?season,
        'IndexNumber': ?number,
      }));
  }

  SyncedItem row(String id, {String? parent, String? file}) => SyncedItem(
        id: id,
        userId: 'user',
        parentId: parent,
        path: p.join(dir.path, id),
        sortName: id,
        videoFileName: file,
        fileSize: file == null ? null : 5,
      );

  // Ids of their own per test: what was decoded is kept for the session.
  Future<SyncedItem> makeShow(String show) async {
    writeData(show, 'Series', 'Show');
    final rows = [row(show)];
    for (final season in [2, 1]) {
      writeData('$show-s$season', 'Season', 'Season $season', number: season);
      rows.add(row('$show-s$season', parent: show));
      for (var number = 1; number <= 5; number++) {
        final id = '$show-s${season}e$number';
        writeData(id, 'Episode', 'Episode $season.$number', season: season, number: number);
        rows.add(row(id, parent: '$show-s$season', file: 'video.mkv'));
      }
    }
    await db.insertMultipleEntries(rows);
    return (await db.getItem(show).getSingleOrNull())!;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('downloads_read_ahead');
    container = ProviderContainer(overrides: [userProvider.overrideWith(AdminUser.new)]);
    db = container.read(Provider((ref) => AppDatabase(ref, NativeDatabase.memory())));
  });

  tearDown(() async {
    await db.close();
    container.dispose();
    dir.deleteSync(recursive: true);
  });

  test('everything under a show, season by season', () async {
    final show = await makeShow('a');
    await db.decodeAhead();
    final children = await db.getNestedChildren(show);
    expect(children.map((child) => child.id), [
      'a-s1', 'a-s2', //
      for (final season in [1, 2])
        for (var number = 1; number <= 5; number++) 'a-s${season}e$number',
    ]);
    final episode = children.last.itemModel as EpisodeModel;
    expect((episode.name, episode.season, episode.episode), ('Episode 2.5', 2, 5));
  });

  test('a file written after it was read ahead is read again', () async {
    final show = await makeShow('b');
    await db.decodeAhead();
    writeData('b-s1e1', 'Episode', 'Renamed', season: 1, number: 1);
    dataOf('b-s1e1').setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
    final children = await db.getNestedChildren(show);
    expect(children.firstWhere((child) => child.id == 'b-s1e1').itemModel?.name, 'Renamed');
  });

  test('a file that cannot be read ahead leaves the others', () async {
    final show = await makeShow('c');
    dataOf('c-s1e1').deleteSync();
    await db.decodeAhead();
    final children = await db.getNestedChildren(show);
    expect(children, hasLength(12));
    expect(children.firstWhere((child) => child.id == 'c-s1e1').itemModel, isNull);
    expect(children.where((child) => child.itemModel != null), hasLength(11));
  });

  test('the sizes of what is there, null for what is not', () async {
    final files = [for (var i = 0; i < 10; i++) p.join(dir.path, 'file$i')];
    for (final (index, file) in files.indexed) {
      if (index.isEven) File(file).writeAsStringSync('x' * index);
    }
    final expected = [for (var i = 0; i < 10; i++) i.isEven ? i : null];
    expect(await fileSizesOf(files), expected);
    expect(await fileSizesOf(files.take(3).toList()), expected.take(3));
    expect(await fileSizesOf([for (var i = 0; i < 9; i++) dir.path]), List.filled(9, null));
  });
}
