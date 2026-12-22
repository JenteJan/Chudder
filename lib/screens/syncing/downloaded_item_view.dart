import 'package:flutter/material.dart' hide ConnectionState;

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/sync/downloads_overview_provider.dart';
import 'package:chudder/providers/sync/item_activity_provider.dart';
import 'package:chudder/providers/sync/sync_removal_plan.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/syncing/downloads_widgets.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/size_formatting.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// Opens the download [syncItem] belongs to: the whole film, show or album,
/// whichever part of it was asked about.
Future<void> showSyncItemDetails(
  BuildContext context,
  SyncedItem syncItem,
  WidgetRef ref,
) async {
  SyncedItem root = syncItem;
  // Up to the top: an episode's page asks about the episode, and the thing
  // to manage is the show it came down with.
  for (var i = 0; i < 4 && root.parentId != null; i++) {
    final parent = await ref.read(syncProvider.notifier).getSyncedItem(root.parentId);
    if (parent == null) break;
    root = parent;
  }
  if (!context.mounted) return;
  await showDialogAdaptive(
    context: context,
    builder: (context) => DownloadedItemView(rootId: root.id, fallback: root),
  );
  if (context.mounted) context.refreshData();
}

/// One download, managed: what it is, what of it is on the device, and every
/// action on it written out - nothing behind an unlabelled icon that has to
/// be guessed at.
class DownloadedItemView extends ConsumerWidget {
  const DownloadedItemView({required this.rootId, required this.fallback, super.key});

  final String rootId;
  final SyncedItem fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final localized = context.localized;
    final overview = ref.watch(downloadsOverviewProvider);
    final entry = overview.value?.entries.where((entry) => entry.root.id == rootId).firstOrNull;
    final root = entry?.root ?? fallback;
    final model = root.itemModel;

    final files = entry?.files ?? const <SyncedItem>[];
    final several = entry?.hasSeveral ?? false;
    final missing = files.length - (entry?.onDevice.length ?? 0);
    final watchedOnDevice = entry?.watchedOnDevice ?? 0;
    final next = entry?.next?.itemModel;
    final single = !several ? files.firstOrNull : null;

    // What is being done to the download as a whole - refreshing it, looking
    // for more, removing it. Nothing else is started meanwhile.
    final activity = ref.watch(itemActivityProvider.select((all) => all[rootId]));
    final busy = activity != null;
    final offline = ref.watch(connectivityStatusProvider) == ConnectionState.offline;

    void openPage() {
      if (model == null) return;
      Navigator.of(context).pop();
      model.navigateTo(context, ref: ref);
    }

    final quality = entry == null || entry.onDevice.isEmpty
        ? null
        : [
            if (entry.bytes > 0) entry.bytes.byteFormat,
            entry.transcoded
                ? [entry.heightLabel, localized.downloadsConverted].nonNulls.join(' ')
                : [localized.qualityOptionsOriginal, entry.heightLabel].nonNulls.join(' '),
          ].nonNulls.join("  ·  ");

    // As [showDialogAdaptive] opens it: full screen under a tablet's width.
    final fullScreen = AdaptiveLayout.viewSizeOf(context) < ViewSize.tablet;
    return LayoutBuilder(builder: (context, constraints) {
      final posterWidth = constraints.maxWidth < 420 ? 96.0 : 128.0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The panels' one header: full screen on a phone it goes back,
          // as a page does; as a dialog it has the close in its corner.
          if (fullScreen)
            LookPanelHeader(
              title: localized.syncDetails,
              leading: const LookBackButton(),
              padding: const EdgeInsetsDirectional.only(start: 8, end: LookPanelHeader.endInset, top: 4),
            )
          else
            LookPanelHeader(
              title: localized.syncDetails,
              close: const LookCloseButton(),
              padding: LookPanelHeader.defaultPadding.copyWith(top: 8),
            ),
          if (activity != null) _ActivityBanner(activity: activity),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    // The picture is the way to the item's own page, as it
                    // is everywhere else in the app.
                    SizedBox(
                      width: posterWidth,
                      child: AspectRatio(
                        aspectRatio: 2 / 3,
                        child: FocusButton(
                          onTap: model != null ? openPage : null,
                          borderRadius: FladderTheme.smallShape.borderRadius,
                          child: ClipRRect(
                            borderRadius: FladderTheme.smallShape.borderRadius,
                            child: FladderImage(image: root.images?.primary, decodeHeight: 400),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          // A step under the panel's title over it.
                          Text(
                            model?.name ?? localized.unknown,
                            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          if (entry != null) _Summary(entry: entry, single: single),
                          if (quality != null && quality.isNotEmpty)
                            Text(
                              quality,
                              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (next != null)
                      LookButton(
                        role: LookRole.primary,
                        autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                        onTap: () {
                          Navigator.of(context).pop();
                          next.play(context, ref, preferDownloaded: true);
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [
                            const ChudderPlayIcon(),
                            Text(next is EpisodeModel
                                ? "${localized.downloadsPlay} ${next.seasonEpisodeLabel(localized)}"
                                : (next.progress > 0 ? localized.downloadResume : localized.downloadsPlay)),
                          ],
                        ),
                      ),
                    if (model != null)
                      LookButton(
                        role: LookRole.secondary,
                        onTap: openPage,
                        icon: const Icon(IconsaxPlusLinear.info_circle),
                        child: Text(localized.downloadsOpenDetails),
                      ),
                    if (single != null) ..._singleFileActions(context, ref, single),
                  ],
                ),
                if (several) ...[
                  const SizedBox(height: 24),
                  ..._fileRows(context, ref, root, files, entry?.sizes ?? const {}),
                ],
                const SizedBox(height: 24),
                const Divider(),
                const SizedBox(height: 8),
                // While one of these runs the others stay pressable, doing
                // nothing: a button with nothing to do gives up the remote's
                // selection, which then fell off the row altogether.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (missing > 0 && several)
                      LookButton(
                        role: LookRole.secondary,
                        onTap: busy ? () {} : () => _getRemaining(context, ref, root),
                        icon: const Icon(IconsaxPlusLinear.import),
                        child: Text(localized.downloadsGetRemaining(missing)),
                      ),
                    if (watchedOnDevice > 0 && several)
                      LookButton(
                        role: LookRole.secondary,
                        onTap: busy ? () {} : () => _confirmDeleteWatched(context, ref, root, watchedOnDevice),
                        icon: const Icon(IconsaxPlusLinear.tick_circle),
                        child: Text(localized.downloadsDeleteWatched(watchedOnDevice)),
                      ),
                    // Both need the server. Said, rather than leaving a button
                    // that does nothing.
                    Tooltip(
                      message: offline ? localized.downloadsNeedsConnection : '',
                      child: LookButton(
                        role: LookRole.secondary,
                        onTap: offline ? null : busy ? () {} : () => _refreshInfo(context, ref, root),
                        icon: const Icon(IconsaxPlusLinear.refresh),
                        child: Text(localized.downloadsRefreshInfo),
                      ),
                    ),
                    if (SyncNotifier.canFindNew(root))
                      Tooltip(
                        message: offline ? localized.downloadsNeedsConnection : '',
                        child: LookButton(
                          role: LookRole.secondary,
                          onTap: offline ? null : busy ? () {} : () => _findNew(context, ref, root),
                          icon: const Icon(IconsaxPlusLinear.search_normal),
                          child: Text(model?.type == FladderItemType.series
                              ? localized.downloadsFindNewEpisodes
                              : localized.downloadsFindNewTracks),
                        ),
                      ),
                    // A text button in red: the look keeps it red when the
                    // remote lands on it, where the theme's inverted fill
                    // left red text on a light block.
                    LookButton(
                      role: LookRole.plain,
                      content: theme.colorScheme.error,
                      padding: const EdgeInsetsDirectional.only(start: 12, end: 16),
                      onTap: busy ? () {} : () => _removeAndClose(context, ref, root),
                      icon: const Icon(IconsaxPlusLinear.trash),
                      child: Text(localized.downloadsRemove),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    });
  }

  /// A film has one file, so what can be done to it sits with the other
  /// buttons, in words.
  List<Widget> _singleFileActions(BuildContext context, WidgetRef ref, SyncedItem file) {
    final localized = context.localized;
    final task = ref.watch(downloadTasksProvider(file.id));
    if (task.isPending) {
      return [
        if (task.canPause)
          LookButton(
            role: LookRole.secondary,
            onTap: () => ref.read(syncProvider.notifier).pauseTask(task),
            icon: const Icon(IconsaxPlusLinear.pause),
            child: Text(localized.downloadPause),
          ),
        if (task.status == TaskStatus.paused)
          LookButton(
            role: LookRole.secondary,
            onTap: () => ref.read(syncProvider.notifier).resumeTask(task),
            icon: const Icon(IconsaxPlusLinear.play),
            child: Text(localized.downloadResume),
          ),
        LookButton(
          role: LookRole.secondary,
          onTap: () => stopDownload(context, ref, file.id),
          icon: const Icon(IconsaxPlusLinear.stop_circle),
          child: Text(localized.downloadStop),
        ),
      ];
    }
    if (task.isFailed) {
      return [
        LookButton(
          role: LookRole.secondary,
          onTap: () => ref.read(syncProvider.notifier).retryDownload(file.id),
          icon: const Icon(IconsaxPlusLinear.refresh),
          child: Text(localized.retry),
        ),
      ];
    }
    if (!file.videoFile.existsSync()) {
      return [
        LookButton(
          role: LookRole.secondary,
          onTap: () => _downloadWithQuality(context, ref, [file]),
          icon: const Icon(IconsaxPlusLinear.import),
          child: Text(localized.downloadsDownload),
        ),
      ];
    }
    return const [];
  }

  /// The files, with a heading for each season of a show and each album of an
  /// artist: how much of it is here, and a menu for the group. A playlist
  /// stays in the order it was made in and an album is one group, so neither
  /// gets headings.
  List<Widget> _fileRows(BuildContext context, WidgetRef ref, SyncedItem root, List<SyncedItem> files, Map<String, int> sizes) {
    final localized = context.localized;
    final rootType = root.itemModel?.type;
    final showAlbum = rootType == FladderItemType.playlist || rootType == FladderItemType.musicArtist;
    if (rootType != FladderItemType.series && rootType != FladderItemType.musicArtist) {
      return [for (final file in files) _FileRow(file: file, size: sizes[file.id], showAlbum: showAlbum)];
    }

    final groups = <String, List<SyncedItem>>{};
    for (final file in files) {
      final key = switch (file.itemModel) {
        EpisodeModel episode => 'season:${episode.season}',
        AudioModel _ => 'album:${file.parentId}',
        _ => '',
      };
      groups.putIfAbsent(key, () => []).add(file);
    }

    final rows = <Widget>[];
    for (final groupFiles in groups.values) {
      final have = groupFiles.where((file) => sizes.containsKey(file.id)).length;
      final label = switch (groupFiles.first.itemModel) {
        EpisodeModel episode when episode.season == 0 => localized.downloadsSpecialsSummary(have, groupFiles.length),
        EpisodeModel episode => localized.downloadsSeasonSummary(episode.season, have, groupFiles.length),
        AudioModel audio => localized.downloadsGroupSummary(audio.albumLabel(), have, groupFiles.length),
        _ => null,
      };
      if (label != null) {
        rows.add(_GroupHeader(label: label, groupId: groupFiles.first.parentId, files: groupFiles));
      }
      rows.addAll(groupFiles.map((file) => _FileRow(file: file, size: sizes[file.id])));
    }
    return rows;
  }

  Future<void> _confirmDeleteWatched(BuildContext context, WidgetRef ref, SyncedItem root, int count) {
    final localized = context.localized;
    return showDefaultAlertDialog(
      context,
      localized.downloadsDeleteWatchedTitle,
      localized.downloadsDeleteWatchedDesc(count),
      (dialogContext) async {
        Navigator.of(dialogContext).pop();
        await ref.read(syncProvider.notifier).deleteWatched(root);
      },
      localized.delete,
      (dialogContext) => Navigator.of(dialogContext).pop(),
      localized.cancel,
    );
  }

  Future<void> _getRemaining(BuildContext context, WidgetRef ref, SyncedItem root) async {
    final sync = ref.read(syncProvider.notifier);
    final missing = (await sync.getNestedChildren(root))
        .where((file) => file.hasVideoFile && !file.videoFile.existsSync())
        .toList();
    if (!context.mounted) return;
    await _downloadWithQuality(context, ref, missing);
  }

  Future<void> _refreshInfo(BuildContext context, WidgetRef ref, SyncedItem root) async {
    final localized = context.localized;
    final result = await ref.read(syncProvider.notifier).refreshInfo(root);
    if (!context.mounted || result == null) return;
    FladderSnack.show(
      result.updated == 0 && result.failed > 0
          ? localized.downloadsServerUnreachable
          : result.failed == 0
              ? localized.downloadsRefreshDone(result.updated)
              : localized.downloadsRefreshPartial(result.updated, result.failed),
      context: context,
    );
  }

  Future<void> _findNew(BuildContext context, WidgetRef ref, SyncedItem root) async {
    final localized = context.localized;
    String? message;
    try {
      final found = await ref.read(syncProvider.notifier).findNew(root);
      if (found != null) message = localized.downloadsFoundNew(found);
    } catch (_) {
      message = localized.downloadsServerUnreachable;
    }
    if (message != null && context.mounted) FladderSnack.show(message, context: context);
  }

  Future<void> _removeAndClose(BuildContext context, WidgetRef ref, SyncedItem root) => confirmRemoveDownload(
        context,
        ref,
        root,
        onRemoved: () {
          if (context.mounted) Navigator.of(context).pop();
        },
      );
}

/// Starts downloading [files], asking for the quality first when the setting
/// says to. Dismissing that dialog cancels the download.
Future<void> _downloadWithQuality(BuildContext context, WidgetRef ref, List<SyncedItem> files) async {
  if (files.isEmpty) return;
  final sync = ref.read(syncProvider.notifier);
  final choice = await sync.chooseQuality(context, files);
  if (choice == null) return;
  await sync.downloadFiles(files, transcodeModel: choice.video, musicTranscodeModel: choice.music);
}

Future<void> _confirmDeleteFiles(BuildContext context, WidgetRef ref, List<SyncedItem> files) {
  final localized = context.localized;
  return showDefaultAlertDialog(
    context,
    localized.downloadsDeleteGroupTitle,
    localized.downloadsDeleteGroupDesc(files.length),
    (dialogContext) async {
      Navigator.of(dialogContext).pop();
      await ref.read(syncProvider.notifier).deleteFilesOnDevice(files);
    },
    localized.delete,
    (dialogContext) => Navigator.of(dialogContext).pop(),
    localized.cancel,
  );
}

/// Removes a download after asking, and [onRemoved] when it is gone.
///
/// Music is shared: a track sits in its album, its artist and any number of
/// playlists, and taking it out of one must not quietly take it from the rest.
/// What would stay under "keep what is used elsewhere" is asked for first, so
/// the dialog can say so.
Future<void> confirmRemoveDownload(
  BuildContext context,
  WidgetRef ref,
  SyncedItem root, {
  VoidCallback? onRemoved,
}) async {
  final localized = context.localized;
  final sync = ref.read(syncProvider.notifier);

  Future<void> removeAfterConfirm() => showDefaultAlertDialog(
        context,
        localized.syncRemoveDataTitle,
        localized.syncRemoveDataDesc,
        (dialogContext) async {
          Navigator.of(dialogContext).pop();
          if (await sync.removeSync(context, root)) onRemoved?.call();
        },
        localized.delete,
        (dialogContext) => Navigator.of(dialogContext).pop(),
        localized.cancel,
      );

  if (!SyncNotifier.isMusicRoot(root)) return removeAfterConfirm();

  final shared = await sync.planMusicRemovalFor(root, MusicRemovalMode.keepShared);
  if (!context.mounted) return;

  final MusicRemovalMode? mode;
  if (root.itemModel?.type == FladderItemType.playlist) {
    mode = await _askRemovalMode(
      context,
      title: localized.downloadsRemovePlaylistTitle,
      description: [
        localized.downloadsRemovePlaylistDesc,
        if (shared.keep.isNotEmpty) localized.downloadsTracksStay(shared.keep.length),
      ].join('\n\n'),
      options: [
        (localized.syncPlaylistKeepTracks, MusicRemovalMode.keepAll),
        (localized.downloadsRemoveUnusedTracks, MusicRemovalMode.keepShared),
      ],
    );
  } else if (shared.keep.isEmpty) {
    return removeAfterConfirm();
  } else {
    final names = await sync.playlistNames(shared.affectedPlaylists);
    if (!context.mounted) return;
    mode = await _askRemovalMode(
      context,
      title: localized.downloadsRemoveSharedTitle,
      description: localized.downloadsRemoveSharedDesc(shared.keep.length, names.join(', ')),
      options: [
        (localized.downloadsRemoveEverything, MusicRemovalMode.everything),
        (localized.downloadsKeepPlaylistTracks, MusicRemovalMode.keepShared),
      ],
    );
  }
  if (mode == null || !context.mounted) return;

  if (await sync.removeMusic(context, root, mode)) onRemoved?.call();
}

/// A choice with more than two answers, which the plain alert dialog cannot
/// hold. Cancel is the one a D-pad lands on.
Future<MusicRemovalMode?> _askRemovalMode(
  BuildContext context, {
  required String title,
  required String description,
  required List<(String, MusicRemovalMode)> options,
}) {
  return showTvDialog<MusicRemovalMode>(
    context: context,
    builder: (dialogContext) => LookAlertDialog(
      title: Text(title),
      content: Text(description),
      actions: [
        LookDialogAction.cancel(
          autofocus: AdaptiveLayout.inputDeviceOf(dialogContext) == InputDevice.dPad,
          label: context.localized.cancel,
          onTap: () => Navigator.of(dialogContext).pop(),
        ),
        for (final (label, mode) in options)
          LookDialogAction.danger(label: label, onTap: () => Navigator.of(dialogContext).pop(mode)),
      ],
    ),
  );
}

/// What is being done to the download, above everything else in the view.
/// Announced to screen readers as it changes.
class _ActivityBanner extends StatelessWidget {
  const _ActivityBanner({required this.activity});

  final ItemActivity activity;

  @override
  Widget build(BuildContext context) {
    final localized = context.localized;
    final label = switch (activity.kind) {
      ItemActivityKind.refreshing => activity.total > 0
          ? localized.downloadsRefreshing(activity.done, activity.total)
          : localized.downloadsRefreshingPlain,
      ItemActivityKind.searching => localized.downloadsSearching,
      ItemActivityKind.deleting => localized.downloadsDeleting,
    };
    return Semantics(
      liveRegion: true,
      label: label,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: activity.fraction, minHeight: 3),
            ),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// A season or an album in the file list: how much of it is here, and a menu
/// for the whole group.
class _GroupHeader extends ConsumerWidget {
  const _GroupHeader({required this.label, required this.groupId, required this.files});

  final String label;

  /// The season or album row, whose name the menu is opened under.
  final String? groupId;
  final List<SyncedItem> files;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: Theme.of(context).textTheme.titleSmall)),
          LookIconButton(
            tooltip: context.localized.downloadsGroupActions(label),
            onTap: () => _showMenu(context, ref),
            icon: const Icon(IconsaxPlusLinear.more),
          ),
        ],
      ),
    );
  }

  Future<void> _showMenu(BuildContext context, WidgetRef ref) async {
    final sync = ref.read(syncProvider.notifier);
    final group = (await sync.getSyncedItem(groupId))?.itemModel;
    if (group == null || !context.mounted) return;
    final localized = context.localized;

    final onDevice = files.where((file) => file.videoFile.existsSync()).toList();
    final missing = files
        .where((file) =>
            file.hasVideoFile &&
            !file.videoFile.existsSync() &&
            !ref.read(downloadTasksProvider(file.id)).isPending)
        .toList();
    final watched = onDevice.where((file) => file.userData?.played == true).toList();
    final streams = files.map((file) => ref.read(downloadTasksProvider(file.id))).toList();
    final pending = streams.where((stream) => stream.isPending).map((stream) => stream.id).toSet();
    final canPause = streams.any((stream) => stream.canPause);
    final paused = streams.where((stream) => stream.status == TaskStatus.paused).map((stream) => stream.id).toSet();

    await showItemActionsSheet(context, ref, group, actions: [
      if (missing.isNotEmpty)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.import),
          label: Text(localized.downloadsGetRemaining(missing.length)),
          action: () => _downloadWithQuality(context, ref, missing),
        ),
      if (canPause)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.pause),
          label: Text(localized.downloadPause),
          action: () => sync.pauseAll(ids: pending),
        ),
      if (paused.isNotEmpty)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.play),
          label: Text(localized.downloadResume),
          action: () => sync.resumeAll(ids: paused),
        ),
      if (pending.isNotEmpty)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.stop_circle),
          label: Text(localized.downloadStop),
          action: () => sync.stopFiles(pending),
        ),
      if (watched.isNotEmpty || onDevice.isNotEmpty) ItemActionDivider(),
      if (watched.isNotEmpty)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.tick_circle),
          label: Text(localized.downloadsDeleteWatched(watched.length)),
          action: () => _confirmDeleteFiles(context, ref, watched),
        ),
      if (onDevice.isNotEmpty)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.trash),
          label: Text(localized.downloadsDeleteFiles(onDevice.length)),
          foregroundColor: Theme.of(context).colorScheme.error,
          action: () => _confirmDeleteFiles(context, ref, onDevice),
        ),
    ]);
  }
}

/// Where the download as a whole stands, in one line with an icon.
class _Summary extends ConsumerWidget {
  const _Summary({required this.entry, this.single});

  final DownloadedEntry entry;
  final SyncedItem? single;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final localized = context.localized;
    final file = single;
    if (file != null) {
      final task = ref.watch(downloadTasksProvider(file.id));
      final onDevice = file.videoFile.existsSync();
      if (task.isPending || task.isFailed) {
        final status = describeDownload(context, ref, task, expectedBytes: expectedDownloadBytes(task, file));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            _StatusLine(icon: status.icon, text: status.text, color: status.color),
            if (task.status == TaskStatus.running || task.status == TaskStatus.paused)
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: task.progress >= 0 ? task.progress : null, minHeight: 4),
              ),
          ],
        );
      }
      return _StatusLine(
        icon: onDevice ? IconsaxPlusBold.tick_circle : IconsaxPlusLinear.import,
        text: onDevice ? localized.downloadsOnThisDevice : localized.downloadsNotDownloaded,
        color: onDevice ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
      );
    }
    final have = entry.onDevice.length;
    return _StatusLine(
      icon: entry.isComplete ? IconsaxPlusBold.tick_circle : IconsaxPlusLinear.document_download,
      text: localized.downloadsOnDeviceCount(have, entry.files.length),
      color: have > 0 ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 8,
      children: [
        Icon(icon, size: 18, color: color),
        Flexible(child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color))),
      ],
    );
  }
}

/// One episode or track: where it stands, in words, and the action that fits
/// - with its name on it for anyone who hovers or holds it. Long-press,
/// right-click and D-pad hold open the same menu as everywhere else in the app.
class _FileRow extends ConsumerWidget {
  const _FileRow({required this.file, this.size, this.showAlbum = false});

  final SyncedItem file;

  /// What the file takes up, as the page last found it. Null when it was not
  /// there: the row looks again itself, for one that has just come in.
  final int? size;

  /// Whether the track's album is worth saying: under an artist or in a
  /// playlist, where tracks of several albums sit together.
  final bool showAlbum;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final localized = context.localized;
    final sync = ref.read(syncProvider.notifier);
    final task = ref.watch(downloadTasksProvider(file.id));
    final model = file.itemModel;
    final onDevice = size != null || file.videoFile.existsSync();
    final watched = file.userData?.played == true;

    final name = switch (model) {
      EpisodeModel episode => "${episode.seasonEpisodeLabel(localized)}  ·  ${episode.name}",
      AudioModel audio when (audio.trackNumber ?? 0) > 0 => "${audio.trackNumber}. ${audio.name}",
      _ => model?.name ?? '',
    };
    final detail = model is AudioModel ? (showAlbum ? model.subText : model.artistsLabel) : null;

    final ({IconData icon, String text, Color? color}) status;
    final List<Widget> actions;
    if (task.isPending || task.isFailed) {
      status = describeDownload(context, ref, task, expectedBytes: expectedDownloadBytes(task, file));
      actions = [
        if (task.canPause)
          LookIconButton(
            tooltip: localized.downloadPause,
            onTap: () => sync.pauseTask(task),
            icon: const Icon(IconsaxPlusLinear.pause),
          ),
        if (task.status == TaskStatus.paused)
          LookIconButton(
            tooltip: localized.downloadResume,
            onTap: () => sync.resumeTask(task),
            icon: const Icon(IconsaxPlusLinear.play),
          ),
        if (task.isFailed)
          LookIconButton(
            tooltip: localized.retry,
            onTap: () => sync.retryDownload(file.id),
            icon: const Icon(IconsaxPlusLinear.refresh),
          ),
        LookIconButton(
          tooltip: localized.downloadStop,
          onTap: () => stopDownload(context, ref, file.id),
          icon: const Icon(IconsaxPlusLinear.stop_circle),
        ),
      ];
    } else if (onDevice) {
      int size = this.size ?? 0;
      try {
        if (this.size == null) size = file.videoFile.lengthSync();
      } catch (_) {}
      status = (
        icon: watched ? IconsaxPlusBold.tick_circle : IconsaxPlusLinear.tick_circle,
        text: [size.byteFormat, if (watched) localized.watchedState].nonNulls.join("  ·  "),
        color: theme.colorScheme.primary,
      );
      actions = [
        LookIconButton(
          tooltip: localized.delete,
          onTap: () => _confirmDelete(context, ref, name),
          icon: const Icon(IconsaxPlusLinear.trash),
        ),
      ];
    } else {
      status = (
        icon: IconsaxPlusLinear.import,
        text: localized.downloadsNotDownloaded,
        color: theme.colorScheme.onSurfaceVariant,
      );
      actions = [
        LookIconButton(
          tooltip: localized.downloadsDownload,
          onTap: () => _downloadWithQuality(context, ref, [file]),
          icon: const Icon(IconsaxPlusLinear.import),
        ),
      ];
    }

    Future<void> openMenu() async {
      final item = model;
      if (item == null) return;
      final showParent = item is EpisodeModel || item is AudioModel;
      await showItemActionsSheet(context, ref, item, actions: [
        if (onDevice)
          ItemActionButton(
            icon: const ChudderPlayIcon(),
            label: Text(localized.downloadsPlay),
            action: () => item.play(context, ref, preferDownloaded: true),
          ),
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.info_circle),
          label: Text(localized.downloadsOpenDetails),
          action: () {
            Navigator.of(context).pop();
            item.navigateTo(context, ref: ref);
          },
        ),
        if (showParent)
          ItemActionButton(
            icon: Icon((item is EpisodeModel ? FladderItemType.series : FladderItemType.musicAlbum).icon),
            label: Text(item is EpisodeModel ? localized.openShow : localized.showAlbum),
            action: () {
              Navigator.of(context).pop();
              item.parentBaseModel.navigateTo(context, ref: ref);
            },
          ),
        ItemActionDivider(),
        if (task.canPause)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.pause),
            label: Text(localized.downloadPause),
            action: () => sync.pauseTask(task),
          ),
        if (task.status == TaskStatus.paused)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.play),
            label: Text(localized.downloadResume),
            action: () => sync.resumeTask(task),
          ),
        if (task.isFailed)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.refresh),
            label: Text(localized.retry),
            action: () => sync.retryDownload(file.id),
          ),
        if (task.isPending)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.stop_circle),
            label: Text(localized.downloadStop),
            action: () => stopDownload(context, ref, file.id),
          ),
        if (!onDevice && !task.isPending && !task.isFailed)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.import),
            label: Text(localized.downloadsDownload),
            action: () => _downloadWithQuality(context, ref, [file]),
          ),
        if (onDevice)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.trash),
            label: Text(localized.downloadsDeleteFromDevice),
            foregroundColor: theme.colorScheme.error,
            action: () => _confirmDelete(context, ref, name),
          ),
      ]);
    }

    // The actions sit beside the row's button, not inside it: inside, a
    // remote could never land on them (the row keeps the selection to
    // itself) and hovering one lit the row.
    return Row(
      spacing: 4,
      children: [
        Expanded(
          child: FocusButton(
            onTap: onDevice && model != null ? () => model.play(context, ref, preferDownloaded: true) : null,
            onLongPress: model != null ? openMenu : null,
            onSecondaryTapDown: model != null ? (_) => openMenu() : null,
            borderRadius: FladderTheme.smallShape.borderRadius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                spacing: 12,
                children: [
                  Icon(status.icon, size: 22, color: status.color),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
                        if (detail != null && detail.isNotEmpty)
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        Text(status.text, style: theme.textTheme.bodySmall?.copyWith(color: status.color)),
                        if (task.status == TaskStatus.running || task.status == TaskStatus.paused)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(value: task.progress >= 0 ? task.progress : null, minHeight: 3),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        ...actions,
      ],
    );
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref, String name) {
    final localized = context.localized;
    return showDefaultAlertDialog(
      context,
      localized.downloadsDeleteFileTitle,
      localized.downloadsDeleteFileDesc(name),
      (dialogContext) async {
        Navigator.of(dialogContext).pop();
        await ref.read(syncProvider.notifier).deleteFullSyncFiles(file, null);
      },
      localized.delete,
      (dialogContext) => Navigator.of(dialogContext).pop(),
      localized.cancel,
    );
  }
}
