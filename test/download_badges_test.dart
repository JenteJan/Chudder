// The download marks on the cards: one question to the database for all of
// them, and nothing looked up again for a write that is about something else.

import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:drift/drift.dart' show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/download_stream.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/sync/download_badge_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';

import 'dpad/dpad_fakes.dart';

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

class _Questions extends QueryInterceptor {
  int asked = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) {
    if (statement.contains('file_size')) asked++;
    return super.runSelect(executor, statement, args);
  }
}

/// Counts how often a video is looked for on the disk.
final class _Disk extends IOOverrides {
  int looks = 0;

  @override
  File createFile(String path) {
    if (path.endsWith('video.mkv')) looks++;
    return super.createFile(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ProviderContainer container;
  late AppDatabase db;
  late _Questions questions;
  late _Disk disk;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('download_badges');
    questions = _Questions();
    disk = _Disk();
    container = ProviderContainer(overrides: [
      userProvider.overrideWith(AdminUser.new),
      connectivityStatusProvider.overrideWith(_Online.new),
      syncProvider.overrideWith((ref) {
        db = AppDatabase(ref, NativeDatabase.memory().interceptWith(questions));
        return SyncNotifier(ref, dir, database: db);
      }),
    ]);
    container.read(syncProvider);
  });

  tearDown(() async {
    IOOverrides.global = null;
    container.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  File video(String id) => File(p.join(dir.path, id, 'video.mkv'));

  SyncedItem row(String id, {String? parent, bool file = false}) => SyncedItem(
        id: id,
        userId: 'user',
        parentId: parent,
        path: p.join(dir.path, id),
        sortName: id,
        videoFileName: file ? 'video.mkv' : null,
        fileSize: file ? 5 : null,
      );

  void download(String id) => video(id)
    ..createSync(recursive: true)
    ..writeAsStringSync('video');

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

  TaskStatus? follow(String id, FladderItemType type) =>
      container.listen(downloadBadgeProvider((id: id, type: type)), (_, _) {}).read()?.status;
  TaskStatus? status(String id, FladderItemType type) =>
      container.read(downloadBadgeProvider((id: id, type: type)))?.status;

  void task(String id, TaskStatus status, double progress) => container.read(downloadTasksProvider(id).notifier).state =
      DownloadStream(id: id, status: status, progress: progress);

  Future<void> makeShow() async {
    await db.insertMultipleEntries([
      row('show'),
      for (final season in ['s1', 's2']) ...[
        row(season, parent: 'show'),
        for (final number in [1, 2]) row('$season-e$number', parent: season, file: true),
      ],
      row('film', file: true),
    ]);
  }

  test('a card, a season and a show say what is on the device', () async {
    await makeShow();
    ['s1-e1', 's1-e2', 's2-e1'].forEach(download);
    const cards = {
      's1-e1': FladderItemType.episode,
      's2-e2': FladderItemType.episode,
      's1': FladderItemType.season,
      's2': FladderItemType.season,
      'show': FladderItemType.series,
      'other': FladderItemType.movie,
    };
    cards.forEach((id, type) => follow(id, type));
    await settle();
    Map<String, TaskStatus?> all() => {for (final MapEntry(:key, :value) in cards.entries) key: status(key, value)};
    expect(all(), {
      's1-e1': TaskStatus.complete,
      's2-e2': TaskStatus.notFound,
      's1': TaskStatus.complete,
      's2': TaskStatus.notFound,
      'show': TaskStatus.notFound,
      'other': null,
    });

    // The last episode comes down.
    task('s2-e2', TaskStatus.running, 0.5);
    await settle();
    expect(status('s2', FladderItemType.season), TaskStatus.running);
    expect(container.read(downloadBadgeProvider((id: 'show', type: FladderItemType.series)))?.progress, 0.5);
    download('s2-e2');
    container.read(downloadTasksProvider('s2-e2').notifier).state = DownloadStream.empty();
    await settle();
    expect(all(), {for (final id in cards.keys) id: id == 'other' ? null : TaskStatus.complete});

    // And its file is taken off again; the row stays.
    video('s2-e2').deleteSync();
    container.read(downloadTasksProvider('s2-e2').notifier).state = DownloadStream.empty();
    await settle();
    expect(status('s2-e2', FladderItemType.episode), TaskStatus.notFound);
    expect(status('show', FladderItemType.series), TaskStatus.notFound);
    expect(status('s1', FladderItemType.season), TaskStatus.complete);

    // The show goes.
    await db.deleteAllItems([row('show'), row('s1'), row('s2'), for (final id in cards.keys) row(id)]);
    await settle();
    expect(all().values.toSet(), {null});
  });

  test('a playlist goes by the tracks in its list', () async {
    await db.insertMultipleEntries([
      row('list'),
      for (final id in ['t1', 't2']) row(id, parent: 'album', file: true),
    ]);
    Directory(p.join(dir.path, 'list')).createSync();
    File(p.join(dir.path, 'list', 'overlay.json')).writeAsStringSync(jsonEncode({
      'playlistChildIds': ['t1', 't2'],
    }));
    download('t1');
    follow('list', FladderItemType.playlist);
    await settle();
    expect(status('list', FladderItemType.playlist), TaskStatus.notFound);
    download('t2');
    container.read(downloadTasksProvider('t2').notifier).state = DownloadStream.empty();
    await settle();
    expect(status('list', FladderItemType.playlist), TaskStatus.complete);
  });

  test('one question for all cards, and no look at the disk for a write about something else', () async {
    await makeShow();
    for (final season in ['s1', 's2']) {
      follow(season, FladderItemType.season);
      for (final number in [1, 2]) {
        follow('$season-e$number', FladderItemType.episode);
      }
    }
    questions.asked = 0;
    await settle();
    expect(questions.asked, 1);

    IOOverrides.global = disk;
    questions.asked = 0;
    await db.updateUserData(row('film').copyWith(userData: const UserData(playbackPositionTicks: 900)));
    await db.updateUserData(row('s1-e1').copyWith(userData: const UserData(playbackPositionTicks: 900)));
    await settle();
    expect(questions.asked, inInclusiveRange(1, 2));
    expect(disk.looks, 0);

    // A download that gets further is not looked for either, its end is.
    task('s1-e1', TaskStatus.running, 0.1);
    await settle();
    disk.looks = 0;
    task('s1-e1', TaskStatus.running, 0.2);
    await settle();
    expect(disk.looks, 0);
    container.read(downloadTasksProvider('s1-e1').notifier).state = DownloadStream.empty();
    await settle();
    expect(disk.looks, greaterThan(0));
  });
}
