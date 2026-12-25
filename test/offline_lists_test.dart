// Lists without a connection, out of what was downloaded: in the order the
// server would give, and without reading each file again to get there.

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/sync/sync_removal_plan.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';

import 'dpad/dpad_fakes.dart';

class _Offline extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.offline;
}

/// The files opened on the screen's thread, by path.
final class _Opened extends IOOverrides {
  final List<String> paths = [];
  @override
  File createFile(String path) {
    paths.add(path);
    return super.createFile(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ProviderContainer container;
  late AppDatabase db;
  late JellyService service;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline_lists');
    container = ProviderContainer(overrides: [
      userProvider.overrideWith(AdminUser.new),
      connectivityStatusProvider.overrideWith(_Offline.new),
      offlineStateProvider.overrideWithValue(true),
      syncProvider.overrideWith((ref) {
        db = AppDatabase(ref, NativeDatabase.memory());
        return SyncNotifier(ref, dir, database: db);
      }),
    ]);
    container.read(syncProvider);
    service = container.read(Provider((ref) => JellyService(ref, JellyfinOpenApi.create())));
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  /// Films of which every order differs: by name a..l, by year, by rating and
  /// by times played.
  Future<void> addFilms(String prefix) async {
    final userId = container.read(userProvider)!.id;
    final rows = <SyncedItem>[];
    for (var i = 0; i < 12; i++) {
      final id = '$prefix$i';
      File(p.join(dir.path, id, 'data.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'Id': id,
          'Name': 'Film $i',
          'SortName': 'film ${String.fromCharCode(97 + i)}',
          'Type': i == 3 ? 'Series' : 'Movie',
          'ProductionYear': 2000 + (i * 5) % 12,
          'CommunityRating': ((i * 7) % 12).toDouble(),
          'PremiereDate': DateTime.utc(2000 + (i * 5) % 12).toIso8601String(),
        }));
      rows.add(SyncedItem(
        id: id,
        userId: userId,
        path: p.join(dir.path, id),
        sortName: id,
        videoFileName: 'video.mkv',
        fileSize: 5,
        userData: UserData(playCount: (i * 11) % 12),
      ));
    }
    await db.insertMultipleEntries(rows);
    await container.read(syncProvider.notifier).refresh();
  }

  Future<List<int>> listed(String prefix, ItemSortBy by, {bool descending = false}) async {
    final response = await service.itemsGet(
      includeItemTypes: [BaseItemKind.movie],
      sortBy: [by],
      sortOrder: [descending ? SortOrder.descending : SortOrder.ascending],
    );
    return [for (final item in response.body!.items) int.parse(item.id.substring(prefix.length))];
  }

  List<int> inOrderOf(int Function(int i) key) =>
      [for (var i = 0; i < 12; i++) if (i != 3) i]..sort((a, b) => key(a).compareTo(key(b)));

  test('films only, by name, year, rating, premiere and times played', () async {
    await addFilms('x');
    expect(await listed('x', ItemSortBy.sortname), inOrderOf((i) => i));
    expect(await listed('x', ItemSortBy.sortname, descending: true), inOrderOf((i) => -i));
    expect(await listed('x', ItemSortBy.productionyear), inOrderOf((i) => (i * 5) % 12));
    expect(await listed('x', ItemSortBy.communityrating), inOrderOf((i) => (i * 7) % 12));
    expect(await listed('x', ItemSortBy.premieredate), inOrderOf((i) => (i * 5) % 12));
    expect(await listed('x', ItemSortBy.playcount), inOrderOf((i) => (i * 11) % 12));
  });

  test('no file is opened for it again', () async {
    await addFilms('y');
    final opened = _Opened();
    await IOOverrides.runWithIOOverrides(() => listed('y', ItemSortBy.sortname), opened);
    expect(opened.paths.where((path) => path.endsWith('data.json')), isEmpty);
  });

  /// Twelve under one parent, none of them read yet; [prefix]12 has no file.
  Future<void> addChildren(String prefix, String type) async {
    final userId = container.read(userProvider)!.id;
    await db.insertMultipleEntries([
      for (var i = 10; i < 22; i++)
        SyncedItem(
          id: '$prefix$i',
          userId: userId,
          parentId: 'parent',
          path: p.join(dir.path, '$prefix$i'),
          sortName: '$prefix$i',
          videoFileName: 'video.mkv',
          fileSize: 5,
        ),
    ]);
    for (var i = 10; i < 22; i++) {
      File(p.join(dir.path, '$prefix$i', 'data.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'Id': '$prefix$i', 'Name': 'Number $i', 'Type': type}));
      if (i != 12) File(p.join(dir.path, '$prefix$i', 'video.mkv')).writeAsStringSync('video');
    }
  }

  test('the first play of an episode has the others that are on the device after it, read off the screen', () async {
    await addChildren('e', 'Episode');
    final episode = (await db.getItem('e10').getSingle()).itemModel!;

    final opened = _Opened();
    final model = await IOOverrides.runWithIOOverrides(
      () => container.read(playbackModelHelper).createPlaybackModel(null, episode),
      opened,
    );
    expect(model, isA<OfflinePlaybackModel>());
    expect(model!.item.id, 'e10');
    expect(model.queue.map((item) => item.id), [for (var i = 10; i < 22; i++) if (i != 12) 'e$i']);
    expect((model as OfflinePlaybackModel).syncedQueue, hasLength(12));
    expect(opened.paths.where((path) => path.endsWith('data.json')), isEmpty);
  });

  test('what removing an album does is worked out without opening the other downloads', () async {
    await addChildren('m', 'Audio');
    final root = await db.getItem('m10').getSingle();
    final opened = _Opened();
    await IOOverrides.runWithIOOverrides(
      () => container.read(syncProvider.notifier).planMusicRemovalFor(root, MusicRemovalMode.everything),
      opened,
    );
    expect(opened.paths.where((path) => path.endsWith('data.json')), isEmpty);
  });
}
