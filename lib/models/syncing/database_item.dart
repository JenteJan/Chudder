import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/models/syncing/no_downloads_executor.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/user_provider.dart';

part 'database_item.g.dart';

const _databseName = 'syncedDatabase';

/// A row as far as finding its file goes: [path] is that of the video or
/// track, and [hasFile] whether there is one to have.
typedef DownloadRow = ({String id, String? parentId, String? path, bool hasFile});

@TableIndex(name: 'database_id', columns: {#userId, #id})
class DatabaseItems extends Table {
  TextColumn get userId => text().withLength(min: 1)();
  TextColumn get id => text().withLength(min: 1)();
  BoolColumn get syncing => boolean().withDefault(const Constant(false))();
  TextColumn get sortName => text().nullable()();
  TextColumn get parentId => text().nullable()();
  TextColumn get path => text().nullable()();
  IntColumn get fileSize => integer().nullable()();
  TextColumn get videoFileName => text().nullable()();
  TextColumn get trickPlayModel => text().nullable()();
  TextColumn get mediaSegments => text().nullable()();
  TextColumn get images => text().nullable()();
  TextColumn get chapters => text().nullable()();
  TextColumn get subtitles => text().nullable()();
  BoolColumn get unSyncedData => boolean().withDefault(const Constant(false))();
  TextColumn get userData => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {userId, id};
}

@DriftDatabase(tables: [DatabaseItems])
class AppDatabase extends _$AppDatabase {
  AppDatabase(this.ref, [QueryExecutor? executor]) : super(executor ?? _openConnection());

  final Ref ref;

  String get userId => ref.read(userProvider.select((value) => value?.id ?? ""));

  @override
  int get schemaVersion => 1;

  /// The tables as they are, with an index for finding what is under a show,
  /// an album or a season: each such question read every row there is.
  ///
  /// Not a new schema version: an older version of the app opens the same file
  /// as before, and one without the index is only slower.
  @override
  MigrationStrategy get migration => MigrationStrategy(beforeOpen: (_) async {
        try {
          await customStatement(
            'CREATE INDEX IF NOT EXISTS database_items_parent ON database_items (user_id, parent_id)',
          );
        } catch (e) {
          // A full disk, for one: the downloads open without it.
          log('No index on the downloads: $e');
        }
      });

  Future<void> clearDatabase() async {
    final dbPath = await getApplicationSupportDirectory();
    final dbFile = File(p.join(dbPath.path, '$_databseName.sqlite'));

    if (await dbFile.exists()) {
      await dbFile.delete(recursive: true);
    }
  }

  Selectable<SyncedItem> getItem(String id) =>
      (select(databaseItems)..where((tbl) => tbl.id.equals(id) & tbl.userId.equals(userId))).map(databaseConverter);

  Selectable<SyncedItem> getParent(String id) =>
      (select(databaseItems)..where((tbl) => tbl.parentId.equals(id) & tbl.userId.equals(userId)))
          .map(databaseConverter);

  Selectable<SyncedItem> get getParentItems =>
      ((select(databaseItems)..where((tbl) => (tbl.parentId.isNull() & tbl.userId.equals(userId))))
            ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
          .map(databaseConverter);

  /// Only rows that actually have a downloaded file.
  ///
  /// Filtered in SQL on purpose: [databaseConverter] reads and decodes each
  /// row's data.json from disk, and syncing one episode writes a row for the
  /// series, every season and every episode of it. Converting all of them to
  /// find the one with a file meant a hundred blocking file reads per call.
  Selectable<SyncedItem> get getDownloadedItems => ((select(databaseItems)
        ..where((tbl) =>
            tbl.userId.equals(userId) &
            tbl.videoFileName.isNotNull() &
            tbl.videoFileName.equals('').not() &
            tbl.fileSize.isBiggerThanValue(0)))
        ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
      .map(databaseConverter);

  /// Rows whose watched state changed while offline and has not reached the
  /// server yet - usually none. Filtered in SQL for the reason above: this is
  /// asked on every change to the downloads and on every launch, and it used
  /// to convert every row there is to find out that nothing was waiting.
  Selectable<SyncedItem> get getUnsyncedItems => ((select(databaseItems)
        ..where((tbl) => tbl.userId.equals(userId) & tbl.unSyncedData.equals(true) & tbl.userData.isNotNull()))
        ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
      .map(databaseConverter);

  Selectable<SyncedItem> get getAllItems => ((select(databaseItems)..where((tbl) => tbl.userId.equals(userId)))
        ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
      .map(databaseConverter);

  /// Reads the files of every row there is - or, with [downloadedOnly], of
  /// those [getDownloadedItems] is about to give, or, with [parentId], those
  /// [getChildren] is - away from the screen's thread, before
  /// [databaseConverter] needs them.
  Future<void> decodeAhead({bool downloadedOnly = false, String? parentId}) async {
    var mine = databaseItems.userId.equals(userId);
    if (parentId != null) mine = mine & databaseItems.parentId.equals(parentId);
    final rows = await (selectOnly(databaseItems)
          ..addColumns([databaseItems.id, databaseItems.path])
          ..where(downloadedOnly ? mine & databaseItems.fileSize.isBiggerThanValue(0) : mine))
        .map((row) => (id: row.read(databaseItems.id)!, path: row.read(databaseItems.path)))
        .get();
    await SyncedItem.decodeAhead(rows, ref);
  }

  /// Every row's id, folder and artwork, for filling in pictures a download
  /// did not save.
  Selectable<({String id, String? path, ImagesData? images})> get getArtworkRows =>
      (selectOnly(databaseItems)
            ..addColumns([databaseItems.id, databaseItems.path, databaseItems.images])
            ..where(databaseItems.userId.equals(userId)))
          .map((row) {
        final images = row.read(databaseItems.images);
        return (
          id: row.read(databaseItems.id)!,
          path: row.read(databaseItems.path),
          images: images != null ? ImagesData.fromJson(jsonDecode(images)) : null,
        );
      });

  /// Every row's id and folder, without reading what is in either.
  Selectable<({String id, String? path})> get getFolders => (selectOnly(databaseItems)
        ..addColumns([databaseItems.id, databaseItems.path])
        ..where(databaseItems.userId.equals(userId)))
      .map((row) => (id: row.read(databaseItems.id)!, path: row.read(databaseItems.path)));

  /// Every row with its place and its video or track, without reading
  /// anything else of it. Whether the file is there is for the disk to say.
  Selectable<DownloadRow> get getRows => (selectOnly(databaseItems)
        ..addColumns([
          databaseItems.id,
          databaseItems.parentId,
          databaseItems.path,
          databaseItems.videoFileName,
          databaseItems.fileSize,
        ])
        ..where(databaseItems.userId.equals(userId)))
      .map((row) {
        final folder = row.read(databaseItems.path);
        final name = row.read(databaseItems.videoFileName);
        final named = name != null && name.isNotEmpty;
        return (
          id: row.read(databaseItems.id)!,
          parentId: row.read(databaseItems.parentId),
          path: folder != null && named ? p.join(folder, name) : null,
          hasFile: named && (row.read(databaseItems.fileSize) ?? 0) > 0,
        );
      });

  /// The row of [item], and only while it is still in the same folder: the
  /// other accounts on this device can have downloaded the same item.
  Expression<bool> _rowOf(DatabaseItems tbl, SyncedItem item) =>
      tbl.id.equals(item.id) & tbl.userId.equals(userId) & tbl.path.equals(item.path ?? '');

  /// Writes the pictures of several rows at once: every write has all the
  /// watchers read their rows again. A row whose pictures changed since it was
  /// read is left alone.
  Future<void> updateImages(Iterable<({SyncedItem row, ImagesData images})> changes) => transaction(() async {
        for (final (:row, :images) in changes) {
          final stored = await (selectOnly(databaseItems)
                ..addColumns([databaseItems.images])
                ..where(_rowOf(databaseItems, row)))
              .map((found) => found.read(databaseItems.images))
              .getSingleOrNull();
          if (stored == null || ImagesData.fromJson(jsonDecode(stored)).toJson() != row.fImages?.toJson()) continue;
          await (update(databaseItems)..where((tbl) => _rowOf(tbl, row)))
              .write(DatabaseItemsCompanion(images: Value(jsonEncode(images.toJson()))));
        }
      });

  /// Writes what a download brought along, and nothing else: the watched state
  /// in [item] may be older than the row's by the time all of it has come
  /// down. A row that has gone stays gone.
  Future<int> updateDownload(SyncedItem item) {
    final row = toDataBaseItem(item);
    return (update(databaseItems)..where((tbl) => _rowOf(tbl, item))).write(DatabaseItemsCompanion(
      videoFileName: row.videoFileName,
      trickPlayModel: row.trickPlayModel,
      mediaSegments: row.mediaSegments,
      chapters: row.chapters,
      subtitles: row.subtitles,
    ));
  }

  /// Writes the watched state in [item] and nothing else, marked as not sent
  /// yet. [quietly] leaves what follows the downloads to hear of it at the
  /// write that comes after. A row that has gone stays gone.
  Future<void> updateUserData(SyncedItem item, {bool quietly = false}) async {
    final row = toDataBaseItem(item);
    await customUpdate(
      'UPDATE database_items SET user_data = ?, un_synced_data = 1 WHERE id = ? AND user_id = ? AND path = ?',
      variables: [Variable(row.userData.value), Variable(item.id), Variable(item.userId), Variable(item.path ?? '')],
      updates: quietly ? const {} : {databaseItems},
      updateKind: UpdateKind.update,
    );
  }

  /// Takes the not-sent mark off the row of [item], whose watched state the
  /// server has now. Not when that has changed since [item] was read: the
  /// change is still to be sent.
  Future<void> markSent(SyncedItem item) => transaction(() async {
        final mine = databaseItems.id.equals(item.id) & databaseItems.userId.equals(item.userId);
        final stored = await (selectOnly(databaseItems)
              ..addColumns([databaseItems.userData])
              ..where(mine))
            .map((found) => found.read(databaseItems.userData))
            .getSingleOrNull();
        if (stored == null || jsonDecode(stored) != item.userData?.toJson()) return;
        await (update(databaseItems)..where((_) => mine))
            .write(const DatabaseItemsCompanion(unSyncedData: Value(false)));
      });

  /// Every download's folder and artwork, for [SyncedArtwork]. Two columns
  /// and no [databaseConverter], which would read each row's data.json.
  Selectable<({String? path, ImagesData? images})> get getArtwork =>
      (selectOnly(databaseItems)
            ..addColumns([databaseItems.path, databaseItems.images])
            ..where(databaseItems.userId.equals(userId)))
          .map((row) {
        final images = row.read(databaseItems.images);
        return (
          path: row.read(databaseItems.path),
          images: images != null ? ImagesData.fromJson(jsonDecode(images)) : null,
        );
      });

  Selectable<SyncedItem> getChildren(String parentId) =>
      ((select(databaseItems)..where((tbl) => (tbl.parentId.equals(parentId) & tbl.userId.equals(userId))))
            ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
          .map(databaseConverter);

  /// What [getChildren] gives for each of [parentIds], one after the other, in
  /// one query: an artist or a long show is a query per album or season
  /// otherwise.
  Future<List<SyncedItem>> _childrenOfAll(List<String> parentIds) async {
    if (parentIds.length == 1) return getChildren(parentIds.single).get();
    final rows = await ((select(databaseItems)
          ..where((tbl) => tbl.parentId.isIn(parentIds) & tbl.userId.equals(userId)))
          ..orderBy([(t) => OrderingTerm(expression: t.sortName)]))
        .map(databaseConverter)
        .get();
    final byParent = <String, List<SyncedItem>>{};
    for (final row in rows) {
      (byParent[row.parentId!] ??= []).add(row);
    }
    return [for (final id in parentIds) ...?byParent[id]];
  }

  Future<int> insertItem(SyncedItem item) async {
    final itemExists = await getItem(item.id).getSingleOrNull();
    if (itemExists != null) {
      return (update(databaseItems)..where((tbl) => tbl.id.equals(item.id) & tbl.userId.equals(userId)))
          .write(toDataBaseItem(item));
    } else {
      return into(databaseItems).insert(toDataBaseItem(item));
    }
  }

  Future<List<SyncedItem>> getNestedChildren(SyncedItem root) async {
    final itemType = root.createItemModel(ref)?.type;

    if (itemType == null) return [];

    final int maxDepth = switch (itemType) {
      FladderItemType.season => 1,
      FladderItemType.series => 2,
      FladderItemType.musicArtist => 2,
      FladderItemType.musicAlbum => 1,
      _ => 0,
    };

    final all = <SyncedItem>[];
    List<SyncedItem> toProcess = [root];

    if (maxDepth == 0) {
      return [];
    }

    for (var i = 0; i < maxDepth; i++) {
      final children = await _childrenOfAll([for (final item in toProcess) item.id]);

      if (children.isEmpty) break;

      all.addAll(children);
      toProcess = children;
    }

    return all;
  }

  Future<void> insertMultipleEntries(List<SyncedItem> items) async {
    await batch((batch) {
      batch.insertAll(
        databaseItems,
        items.map(toDataBaseItem),
        mode: InsertMode.insertOrReplace,
      );
    });
  }

  /// Adds those of [items] that have no row yet. The others are left as they
  /// are: a download under way may have written to them since [items] was
  /// read.
  Future<void> insertNew(List<SyncedItem> items) async {
    await batch((batch) {
      batch.insertAll(databaseItems, items.map(toDataBaseItem), mode: InsertMode.insertOrIgnore);
    });
  }

  Future<void> deleteAllItems(List<SyncedItem> items) async {
    await batch((batch) {
      batch.deleteWhere(databaseItems, (tbl) => tbl.id.isIn(items.map((e) => e.id)) & tbl.userId.equals(userId));
    });
  }

  DatabaseItemsCompanion toDataBaseItem(SyncedItem item) {
    return DatabaseItemsCompanion(
      id: Value(item.id),
      parentId: Value(item.parentId),
      syncing: Value(item.syncing),
      userId: Value(userId),
      path: Value(item.path),
      fileSize: Value(item.fileSize),
      sortName: Value(item.sortName),
      videoFileName: Value(item.videoFileName),
      trickPlayModel: Value(item.fTrickPlayModel != null ? jsonEncode(item.fTrickPlayModel?.toJson()) : null),
      mediaSegments: Value(item.mediaSegments != null ? jsonEncode(item.mediaSegments?.toJson()) : null),
      images: Value(item.fImages != null ? jsonEncode(item.fImages?.toJson()) : null),
      chapters: Value(jsonEncode(item.fChapters.map((e) => e.toJson()).toList())),
      subtitles: Value(jsonEncode(item.subtitles.map((e) => e.toJson()).toList())),
      userData: Value(item.userData != null ? jsonEncode(item.userData?.toJson()) : null),
      unSyncedData: Value(item.unSyncedData),
    );
  }

  SyncedItem databaseConverter(DatabaseItem dataItem) {
    final syncedItem = SyncedItem(
      id: dataItem.id,
      userId: dataItem.userId,
      parentId: dataItem.parentId,
      sortName: dataItem.sortName,
      syncing: dataItem.syncing,
      path: dataItem.path,
      fileSize: dataItem.fileSize,
      videoFileName: dataItem.videoFileName,
      fTrickPlayModel:
          dataItem.trickPlayModel != null ? TrickPlayModel.fromJson(jsonDecode(dataItem.trickPlayModel!)) : null,
      mediaSegments:
          dataItem.mediaSegments != null ? MediaSegmentsModel.fromJson(jsonDecode(dataItem.mediaSegments!)) : null,
      fImages: dataItem.images != null ? ImagesData.fromJson(jsonDecode(dataItem.images!)) : null,
      fChapters: (dataItem.chapters != null && dataItem.chapters!.isNotEmpty)
          ? (jsonDecode(dataItem.chapters!) as List).map((e) => Chapter.fromJson(e)).toList()
          : [],
      subtitles: (dataItem.subtitles != null && dataItem.subtitles!.isNotEmpty)
          ? (jsonDecode(dataItem.subtitles!) as List).map((e) => SubStreamModel.fromJson(e)).toList()
          : [],
      userData: dataItem.userData != null ? UserData.fromJson(jsonDecode(dataItem.userData!)) : null,
      unSyncedData: dataItem.unSyncedData,
    );

    return syncedItem.copyWith(
      itemModel: syncedItem.createItemModel(ref),
    );
  }

  static QueryExecutor _openConnection() {
    if (kIsWeb) return NoDownloadsExecutor();
    return driftDatabase(
      name: _databseName,
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
      ),
    );
  }
}
