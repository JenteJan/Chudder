import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';

/// Everything listed under Downloads, as far as the marks on the cards go by
/// it.
class DownloadRows {
  DownloadRows(List<DownloadRow> rows) : _byId = {for (final row in rows) row.id: row} {
    for (final row in rows) {
      if (row.parentId case final parentId?) (_byParent[parentId] ??= []).add(row);
    }
  }

  final Map<String, DownloadRow> _byId;
  final Map<String, List<DownloadRow>> _byParent = {};

  bool contains(String id) => _byId.containsKey(id);

  DownloadFiles? _filesOf(String id, FladderItemType type, List<String> playlistIds) {
    final own = _byId[id];
    if (own == null) return null;
    final children = _byParent[id] ?? const <DownloadRow>[];
    return DownloadFiles(own, switch (type) {
      FladderItemType.season || FladderItemType.musicAlbum => children,
      FladderItemType.series ||
      FladderItemType.musicArtist => [...children, for (final child in children) ...?_byParent[child.id]],
      FladderItemType.playlist => [for (final id in playlistIds) ?_byId[id]],
      _ => const [],
    });
  }
}

/// An item under Downloads and what is under it, the same for as long as its
/// own rows are: every write to the downloads is told to all who follow them,
/// also one about another title or how far a film was watched.
@immutable
class DownloadFiles {
  const DownloadFiles(this.own, this.nested);

  final DownloadRow own;
  final List<DownloadRow> nested;

  @override
  bool operator ==(Object other) => other is DownloadFiles && other.own == own && listEquals(other.nested, nested);

  @override
  int get hashCode => Object.hash(own, Object.hashAll(nested));
}

/// One question to the database for all cards together, asked again after a
/// write only while there are cards to see.
final downloadRowsProvider = StreamProvider<DownloadRows>((ref) {
  ref.watch(userProvider.select((user) => user?.id));
  return ref.watch(syncProvider.notifier).watchRows().map(DownloadRows.new);
});

typedef DownloadBadgeOf = ({String id, FladderItemType type});

final _playlistIdsProvider = FutureProvider.autoDispose.family<List<String>, String>((ref, id) async {
  // Its list is in a file, which may be written anew with any change.
  ref.watch(downloadRowsProvider);
  final playlist = await ref.read(syncProvider.notifier).getSyncedItem(id);
  return await playlist?.getPlaylistChildIdsAsync() ?? const [];
});

/// The files of an item, and which of them are on the device. Looked up on
/// the disk again when the rows or a download changed, but not for a download
/// that only got further.
final _filesHereProvider = Provider.autoDispose.family<({DownloadFiles files, Set<String> here})?, DownloadBadgeOf>((
  ref,
  item,
) {
  final playlistIds = item.type == FladderItemType.playlist
      ? ref.watch(_playlistIdsProvider(item.id)).value ?? const <String>[]
      : const <String>[];
  final files = ref.watch(downloadRowsProvider.select((rows) => rows.value?._filesOf(item.id, item.type, playlistIds)));
  if (files == null) return null;
  final here = <String>{};
  for (final row in [files.own, ...files.nested]) {
    ref.watch(downloadTasksProvider(row.id).select((task) => task.status == TaskStatus.running ? null : task));
    if (row.path case final path? when File(path).existsSync()) here.add(row.id);
  }
  return (files: files, here: here);
});

/// What the mark on a card says: complete once all that is listed under the
/// item is on the device. Null for an item that is not under Downloads.
final downloadBadgeProvider = Provider.autoDispose.family<({TaskStatus status, double progress})?, DownloadBadgeOf>((
  ref,
  item,
) {
  final found = ref.watch(_filesHereProvider(item));
  if (found == null) return null;
  final (:files, :here) = found;

  final own = ref.watch(downloadTasksProvider(files.own.id));
  var status = own.status;
  var progress = own.hasDownload ? own.progress : 0.0;
  var downloading = 0;
  for (final row in files.nested) {
    final task = ref.watch(downloadTasksProvider(row.id));
    if (!task.isEnqueuedOrDownloading) continue;
    downloading++;
    progress += task.progress.clamp(0.0, 1.0);
    if (status != TaskStatus.running) status = task.status;
  }

  final complete = files.nested.isEmpty
      ? here.contains(files.own.id)
      : files.nested.where((row) => here.contains(row.id)).length == files.nested.where((row) => row.hasFile).length;
  return (
    status: complete ? TaskStatus.complete : status,
    progress: progress / downloading.clamp(1, files.nested.length + 1),
  );
});
