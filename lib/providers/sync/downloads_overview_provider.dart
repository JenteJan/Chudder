import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/sync_provider.dart';

/// What the Downloads tab knows about one thing that was downloaded: a film,
/// a show, an album, a playlist - one root of the downloads.
class DownloadedEntry {
  const DownloadedEntry({
    required this.root,
    required this.files,
    required this.onDevice,
    this.sizes = const {},
    required this.bytes,
    required this.watchedOnDevice,
    this.heightLabel,
    this.transcoded = false,
    this.next,
  });

  final SyncedItem root;

  /// Every file that could be downloaded under it - the film itself, each
  /// episode, each track - in the order they come in.
  final List<SyncedItem> files;

  /// The ones actually on the device.
  final List<SyncedItem> onDevice;

  /// How much each of those takes up, by id. Asked of the disk once, for the
  /// page's rows to read as often as they are built.
  final Map<String, int> sizes;

  /// What those take up.
  final int bytes;

  /// How many of the ones on the device have been watched.
  final int watchedOnDevice;

  /// "720p" and the like, from the first file on the device.
  final String? heightLabel;
  final bool transcoded;

  /// What Play starts: the film, or the first episode on the device not yet
  /// watched - the one in progress first.
  final SyncedItem? next;

  ItemBaseModel? get model => root.itemModel;
  bool get isComplete => files.isNotEmpty && onDevice.length == files.length;
  bool get hasSeveral => files.length > 1 || files.firstOrNull?.id != root.id;
}

class DownloadsOverview {
  const DownloadsOverview({required this.entries, required this.labels, required this.pendingUserData});

  final List<DownloadedEntry> entries;

  /// The root every downloadable file belongs to, by file id, so a row in the
  /// queue can say "Show - S1E3" rather than just the episode's name.
  final Map<String, ({SyncedItem file, SyncedItem root})> labels;

  /// Watch progress made offline that the server has not heard about yet.
  final int pendingUserData;

  int get bytes => entries.fold(0, (sum, entry) => sum + entry.bytes);

  /// Whether this is [userId]'s: the last one worked out is kept while the
  /// next is on its way, which after a change of account is somebody else's.
  bool isOf(String? userId) => entries.every((entry) => entry.root.userId == userId);
}

/// How long the overview rests after it was worked out, however much changes.
const _overviewRest = Duration(milliseconds: 500);

/// Everything the Downloads tab lists, worked out from the database and the
/// files on disk. Recomputed when the roots change or a download changes
/// state - not on every progress tick, which the queue rows follow by
/// themselves.
///
/// A change after a quiet moment shows at once. A season being prepared is a
/// write for every file, hundreds in a burst: those are taken together. A
/// download that is added or removed waits for nothing.
///
/// Kept once worked out, so the tab opens on what it showed last and goes over
/// it again behind that; nothing is worked out while nobody is looking.
final downloadsOverviewProvider = FutureProvider<DownloadsOverview>((ref) async {
  var resting = true;
  var changed = false;
  void again() => resting ? changed = true : ref.invalidateSelf();

  ref.listen(syncProvider.select((value) => value.items), (_, _) => again());
  ref.listen(
    syncProvider.select((value) => _shown(value.items).map((root) => root.id).join(',')),
    (_, _) => ref.invalidateSelf(),
  );
  // A download finishing or failing changes what is on the device.
  ref.listen(
    downloadQueueProvider.select((queue) {
      final keys = queue.entries.map((entry) => '${entry.key}:${entry.value.status.name}').toList()..sort();
      return keys.join(',');
    }),
    (_, _) => again(),
  );

  try {
    return await _workOut(ref.read(syncProvider.notifier), _shown(ref.read(syncProvider).items).toList());
  } finally {
    if (ref.mounted) {
      final rest = Timer(_overviewRest, () {
        resting = false;
        if (changed) ref.invalidateSelf();
      });
      ref.onDispose(rest.cancel);
    }
  }
});

Iterable<SyncedItem> _shown(List<SyncedItem> roots) => roots.where((root) => !root.markedForDelete);

Future<DownloadsOverview> _workOut(SyncNotifier notifier, List<SyncedItem> shown) async {
  final children = await notifier.getNestedChildrenOf(shown);
  final filesOf = [
    for (final (index, root) in shown.indexed)
      [
        if (root.hasVideoFile) root,
        ...children[index].where((child) => child.hasVideoFile),
      ],
  ];
  final paths = {for (final files in filesOf) for (final file in files) file.videoFile.path}.toList();
  final sizes = Map.fromIterables(paths, await fileSizesOf(paths));

  final entries = <DownloadedEntry>[];
  final labels = <String, ({SyncedItem file, SyncedItem root})>{};
  for (final (index, root) in shown.indexed) {
    final files = filesOf[index];
    // A playlist is in the order its maker put it in.
    sortForPlaying(files, keepOrder: root.itemModel?.type == FladderItemType.playlist);
    for (final file in files) {
      labels[file.id] = (file: file, root: root);
    }

    final onDevice = files.where((file) => sizes[file.videoFile.path] != null).toList();
    final sizeOf = {for (final file in onDevice) file.id: sizes[file.videoFile.path]!};
    final watched = onDevice.where((file) => file.userData?.played == true).length;

    final first = onDevice.firstOrNull;
    final height = first?.itemModel?.streamModel?.videoStreams.firstOrNull?.height;

    // In progress first, then the first not yet watched, then from the top.
    final next = onDevice.firstWhereOrNull((file) => (file.userData?.progress ?? 0) > 0 && file.userData?.played != true) ??
        onDevice.firstWhereOrNull((file) => file.userData?.played != true) ??
        onDevice.firstOrNull;

    entries.add(DownloadedEntry(
      root: root,
      files: files,
      onDevice: onDevice,
      sizes: sizeOf,
      bytes: onDevice.fold(0, (sum, file) => sum + sizeOf[file.id]!),
      watchedOnDevice: watched,
      heightLabel: height != null && height > 0 ? '${height}p' : null,
      transcoded: first?.isTranscoded ?? false,
      next: next,
    ));
  }

  return DownloadsOverview(
    entries: entries,
    labels: labels,
    pendingUserData: await notifier.pendingUserDataCount(),
  );
}

/// Files in the order they are watched or listened to in: episodes by season
/// and episode, specials last; tracks by album (oldest first), disc and track
/// number. Anything else keeps the order it came in.
void sortForPlaying(List<SyncedItem> files, {bool keepOrder = false}) {
  if (keepOrder) return;
  // Stable, so what has no order of its own stays where it was.
  mergeSort(files, compare: compareForPlaying);
}

int compareForPlaying(SyncedItem a, SyncedItem b) {
  final x = a.itemModel;
  final y = b.itemModel;
  if (x is EpisodeModel && y is EpisodeModel) {
    // Season 0 is the specials: after the seasons, not before them.
    int rank(int season) => season == 0 ? 1 << 30 : season;
    final season = rank(x.season).compareTo(rank(y.season));
    return season != 0 ? season : x.episode.compareTo(y.episode);
  }
  if (x is AudioModel && y is AudioModel) {
    final year = (x.overview.yearAired ?? 1 << 30).compareTo(y.overview.yearAired ?? 1 << 30);
    if (year != 0) return year;
    final album = (x.album ?? '').toLowerCase().compareTo((y.album ?? '').toLowerCase());
    if (album != 0) return album;
    final disc = (x.discNumber ?? 1).compareTo(y.discNumber ?? 1);
    return disc != 0 ? disc : (x.trackNumber ?? 0).compareTo(y.trackNumber ?? 0);
  }
  return 0;
}
