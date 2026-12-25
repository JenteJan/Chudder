import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:path/path.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/models/syncing/transcode_download_model.dart';
import 'package:chudder/util/localization_helper.dart';

part 'sync_item.freezed.dart';

@Freezed(copyWith: true)
abstract class SyncedItem with _$SyncedItem {
  const SyncedItem._();

  factory SyncedItem({
    required String id,
    @Default(false) bool syncing,
    String? parentId,
    required String userId,
    String? path,
    @Default(false) bool markedForDelete,
    String? sortName,
    int? fileSize,
    String? videoFileName,
    MediaSegmentsModel? mediaSegments,
    TrickPlayModel? fTrickPlayModel,
    ImagesData? fImages,
    @Default([]) List<Chapter> fChapters,
    @Default([]) List<SubStreamModel> subtitles,
    @Default(false) bool unSyncedData,
    @UserDataJsonSerializer() UserData? userData,
    TranscodeDownloadModel? transcodeDownloadModel,
    // ignore: invalid_annotation_target
    @JsonKey(includeFromJson: false, includeToJson: false) ItemBaseModel? itemModel,
  }) = _SyncItem;

  static String trickPlayPath = "TrickPlay";
  static String chaptersPath = "Chapters";
  static const extrasFileName = "extras_pending.json";
  static const listingFileName = "listing_pending.json";

  /// A chapter picture that has not come down yet still has the server's
  /// address.
  List<Chapter> get chapters => fChapters
      .map((e) => e.imageUrl.startsWith("http") ? e : e.copyWith(imageUrl: joinAll({"$path", e.imageUrl})))
      .toList();

  ImagesData? get images => fImages?.copyWith(
        primary: () => _onDisk(fImages?.primary),
        thumb: () => _onDisk(fImages?.thumb),
        logo: () => _onDisk(fImages?.logo),
        backDrop: () => fImages?.backDrop?.map(_onDisk).nonNulls.toList(),
      );

  /// A picture saved with the download, by its full path. One the server
  /// would not hand over at the time - or a thumb, which downloads did not
  /// save before - still holds the server's address.
  ImageData? _onDisk(ImageData? image) {
    if (image == null || image.path.startsWith("http")) return image;
    return image.copyWith(path: joinAll(["$path", image.path]));
  }

  TrickPlayModel? get trickPlayModel => fTrickPlayModel?.copyWith(
      images: fTrickPlayModel?.images
              .map(
                (trickPlayPath) => joinAll(["$path", trickPlayPath]),
              )
              .toList() ??
          []);

  File get dataFile => File(joinAll(["$path", "data.json"]));
  File get overlayFile => File(joinAll(["$path", "overlay.json"]));
  File get lyricsFile => File(joinAll(["$path", "lyrics.json"]));

  /// There while the subtitles, trick play, chapter pictures or lyrics of a
  /// download are still to come. On disk with the item rather than in memory:
  /// they come behind the video and may have to wait for Wi-Fi, and the app
  /// can be closed in between.
  File get extrasFile => File(joinAll(["$path", extrasFileName]));

  /// There while the rows under a show, an album, an artist or a playlist are
  /// being written, so a list cut short is finished at the next launch.
  File get listingFile => File(joinAll(["$path", listingFileName]));

  Future<List<String>> getPlaylistChildIdsAsync() async {
    if (!overlayFile.existsSync()) return [];
    try {
      final content = await overlayFile.readAsString();
      final overlay = jsonDecode(content) as Map<String, dynamic>;
      final ids = overlay['playlistChildIds'];
      if (ids is List) return ids.whereType<String>().toList();
    } catch (_) {}
    return [];
  }

  bool get isTranscoded {
    if (!overlayFile.existsSync()) return false;
    final overlay = jsonDecode(overlayFile.readAsStringSync()) as Map<String, dynamic>;
    return overlay['isTranscoded'] == true;
  }

  LyricDto? get lyrics {
    if (!lyricsFile.existsSync()) return null;
    try {
      return LyricDto.fromJson(jsonDecode(lyricsFile.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  BaseItemDto? get data {
    if (!dataFile.existsSync()) return null;
    BaseItemDto dto = BaseItemDto.fromJson(jsonDecode(dataFile.readAsStringSync()));
    if (overlayFile.existsSync()) {
      final overlay = jsonDecode(overlayFile.readAsStringSync()) as Map<String, dynamic>;
      dto = _applyOverlay(dto, overlay);
    }
    return dto.copyWith(userData: UserData.toDto(userData), path: videoFile.existsSync() ? videoFile.path : '');
  }

  /// [data] as far as a list is narrowed and sorted by it, without going to
  /// the disk: it was read for [itemModel] already.
  BaseItemDto? get listingData {
    final listing = itemModel == null ? null : _decoded[id]?.listing;
    return listing == null ? data : listing.copyWith(userData: UserData.toDto(userData));
  }

  static BaseItemDto _listingOf(BaseItemDto dto) => BaseItemDto(
        type: dto.type,
        name: dto.name,
        sortName: dto.sortName,
        premiereDate: dto.premiereDate,
        dateCreated: dto.dateCreated,
        communityRating: dto.communityRating,
        criticRating: dto.criticRating,
        runTimeTicks: dto.runTimeTicks,
        productionYear: dto.productionYear,
      );

  static BaseItemDto _applyOverlay(BaseItemDto dto, Map<String, dynamic> overlay) {
    final container = overlay['container'] as String?;
    final mediaSources = overlay['mediaSources'] as List<dynamic>?;

    return dto.copyWith(
      container: container ?? dto.container,
      mediaSources: mediaSources != null
          ? mediaSources.map((e) => MediaSourceInfo.fromJson(e as Map<String, dynamic>)).toList()
          : dto.mediaSources,
    );
  }

  Directory get trickPlayDirectory => Directory(joinAll(["$path", trickPlayPath]));
  File get videoFile => File(joinAll(["$path", "$videoFileName"]));
  Directory get directory => Directory(path ?? "");

  TaskStatus get status => switch (videoFile.existsSync()) {
        true => TaskStatus.complete,
        _ => TaskStatus.notFound,
      };

  double get totalProgress => 0.0;

  bool get hasVideoFile => videoFileName?.isNotEmpty == true && (fileSize ?? 0) > 0;

  TaskStatus get anyStatus {
    return TaskStatus.notFound;
  }

  Future<bool> deleteDatFiles(Ref ref) async {
    bool success = true;
    for (final entity in [
      videoFile,
      overlayFile,
      lyricsFile,
      extrasFile,
      Directory(joinAll([directory.path, trickPlayPath])),
      Directory(joinAll([directory.path, chaptersPath])),
    ]) {
      try {
        if (entity is File) {
          if (entity.existsSync()) await entity.delete();
        } else if (entity is Directory) {
          if (entity.existsSync()) await entity.delete(recursive: true);
        }
      } catch (e) {
        log('Failed to delete ${entity.path} for item $id: $e');
        success = false;
      }
    }
    return success;
  }

  Future<int> get getDirSize async {
    var files = await directory.list(recursive: true).toList();
    var dirSize = files.fold(0, (int sum, file) => sum + file.statSync().size);
    return dirSize;
  }

  /// The model each item's data.json last decoded to, by id, with the
  /// modification times it was decoded from.
  ///
  /// The database row is converted on every emission of every watcher, and
  /// the database emits to all of them on any write - so a show page with
  /// a hundred episode cards, each watching its own row, used to read and
  /// decode a hundred files on the UI isolate every time a download made
  /// progress. Two stats per row now, and a decode only when a file changed.
  static final Map<String, ({_FilesStamp stamp, ItemBaseModel model, BaseItemDto listing})> _decoded = {};

  /// Reads and decodes the files of [rows] away from the screen's thread, and
  /// makes their models a few at a time, for the conversions that follow to
  /// find. Only those not decoded before.
  ///
  /// A data.json is some thirty kilobytes, and a list of downloads converts
  /// every row there is: the first time, that stood the whole app still while
  /// a hundred files were read and decoded.
  static Future<void> decodeAhead(Iterable<({String id, String? path})> rows, Ref ref) async {
    final folders = {
      for (final row in rows)
        if (row.path case final path? when !_decoded.containsKey(row.id)) path: row.id,
    };
    if (folders.length < _worthAnIsolate) return;
    final read = await compute(_readFolders, folders.keys.toList());
    for (final some in read.entries.slices(8)) {
      for (final MapEntry(key: folder, value: (:stamp, :dto)) in some) {
        _decoded[folders[folder]!] =
            (stamp: stamp, model: ItemBaseModel.fromBaseDto(dto, ref), listing: _listingOf(dto));
      }
      // Whatever is waiting - a frame, a key - goes in between.
      await Future<void>.delayed(Duration.zero);
      if (!ref.mounted) return;
    }
  }

  ItemBaseModel? createItemModel(Ref ref) {
    final stamp = _stampOf("$path");
    if (stamp == null) return null;
    final cached = _decoded[id];
    ItemBaseModel itemModel;
    if (cached != null && cached.stamp == stamp) {
      itemModel = cached.model;
    } else {
      final dto = _readDto("$path", stamp);
      itemModel = ItemBaseModel.fromBaseDto(dto, ref);
      _decoded[id] = (stamp: stamp, model: itemModel, listing: _listingOf(dto));
    }
    return itemModel.copyWith(
      images: images,
      userData: userData,
    );
  }
}

/// When a download's data.json and overlay.json were last written; no overlay
/// is null.
typedef _FilesStamp = ({int data, int? overlay});

/// From how many files on another isolate is quicker than starting one.
const _worthAnIsolate = 8;

/// Null where [folder] has no data.json.
_FilesStamp? _stampOf(String folder) {
  int? modified(String name) {
    final stat = FileStat.statSync(joinAll([folder, name]));
    return stat.type == FileSystemEntityType.notFound ? null : stat.modified.millisecondsSinceEpoch;
  }

  final data = modified("data.json");
  return data == null ? null : (data: data, overlay: modified("overlay.json"));
}

BaseItemDto _readDto(String folder, _FilesStamp stamp) {
  Object? read(String name) => jsonDecode(File(joinAll([folder, name])).readAsStringSync());
  final dto = BaseItemDto.fromJson(read("data.json") as Map<String, dynamic>);
  return stamp.overlay == null ? dto : SyncedItem._applyOverlay(dto, read("overlay.json") as Map<String, dynamic>);
}

Map<String, ({_FilesStamp stamp, BaseItemDto dto})> _readFolders(List<String> folders) {
  final read = <String, ({_FilesStamp stamp, BaseItemDto dto})>{};
  for (final folder in folders) {
    try {
      final stamp = _stampOf(folder);
      if (stamp != null) read[folder] = (stamp: stamp, dto: _readDto(folder, stamp));
    } catch (_) {
      // Left to the conversion, which reads it itself and fails as it would.
    }
  }
  return read;
}

/// The size of each of [paths] on disk, null for one that is not there. Away
/// from the screen's thread when there are many: a phone's shared storage
/// takes its time over every one.
Future<List<int?>> fileSizesOf(List<String> paths) async =>
    paths.length < _worthAnIsolate ? _fileSizes(paths) : compute(_fileSizes, paths);

List<int?> _fileSizes(List<String> paths) => [
      for (final path in paths)
        switch (FileStat.statSync(path)) {
          FileStat(type: FileSystemEntityType.file, :final size) => size,
          _ => null,
        },
    ];

extension StatusExtension on TaskStatus {
  IconData get icon => switch (this) {
        TaskStatus.enqueued => IconsaxPlusLinear.clock,
        TaskStatus.running => IconsaxPlusLinear.import,
        TaskStatus.complete => IconsaxPlusLinear.tick_circle,
        TaskStatus.notFound => IconsaxPlusLinear.import,
        TaskStatus.failed => IconsaxPlusLinear.danger,
        TaskStatus.canceled => IconsaxPlusLinear.tag_cross,
        TaskStatus.waitingToRetry => IconsaxPlusLinear.clock,
        TaskStatus.paused => IconsaxPlusLinear.pause_circle,
      };

  Color color(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;
    return isDarkMode
        ? switch (this) {
            TaskStatus.enqueued => Colors.blueAccent,
            TaskStatus.running => Colors.greenAccent,
            TaskStatus.complete => Colors.limeAccent,
            TaskStatus.notFound => const Color.fromARGB(255, 221, 135, 23),
            TaskStatus.canceled || TaskStatus.failed => Theme.of(context).colorScheme.error,
            TaskStatus.waitingToRetry => Colors.yellowAccent,
            TaskStatus.paused => Colors.tealAccent,
          }
        : switch (this) {
            TaskStatus.enqueued => Colors.blue,
            TaskStatus.running => Colors.green,
            TaskStatus.complete => Colors.lime,
            TaskStatus.notFound => const Color.fromARGB(255, 221, 135, 23),
            TaskStatus.canceled || TaskStatus.failed => Theme.of(context).colorScheme.error,
            TaskStatus.waitingToRetry => Colors.yellow,
            TaskStatus.paused => Colors.teal,
          };
  }

  String name(BuildContext context) => switch (this) {
        TaskStatus.enqueued => context.localized.syncStatusEnqueued,
        TaskStatus.running => context.localized.syncStatusRunning,
        TaskStatus.complete => context.localized.syncStatusSynced,
        TaskStatus.notFound => context.localized.syncStatusNotFound,
        TaskStatus.failed => context.localized.syncStatusFailed,
        TaskStatus.canceled => context.localized.syncStatusCanceled,
        TaskStatus.waitingToRetry => context.localized.syncStatusWaitingToRetry,
        TaskStatus.paused => context.localized.syncStatusPaused,
      };
}
