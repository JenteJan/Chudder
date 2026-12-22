import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;

import 'package:auto_route/auto_route.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:drift_db_viewer/drift_db_viewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/syncing/download_stream.dart';
import 'package:chudder/providers/sync/downloads_overview_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/page_transition.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_download.dart';
import 'package:chudder/screens/shared/nested_scaffold.dart';
import 'package:chudder/screens/shared/nested_sliver_appbar.dart';
import 'package:chudder/screens/syncing/downloads_widgets.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/sliver_list_padding.dart';
import 'package:chudder/widgets/navigation_scaffold/components/background_image.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:chudder/widgets/shared/empty_state.dart';

/// The Downloads tab.
///
/// Built around three questions, in the order they matter: is anything
/// wrong or waiting (the status card), what is on its way (the queue), and
/// what can I watch without a connection (the library). Managing a single
/// download - its episodes, deleting, getting the rest - lives one tap away
/// in [showSyncItemDetails].
@RoutePage()
class SyncedScreen extends ConsumerStatefulWidget {
  const SyncedScreen({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SyncedScreenState();
}

enum _LibraryFilter { all, films, shows, music, other }

class _SyncedScreenState extends ConsumerState<SyncedScreen> {
  _LibraryFilter filter = _LibraryFilter.all;

  @override
  void initState() {
    super.initState();
    // Opens on the overview from last time, and goes over the disk once more
    // behind it. Only when there is one: the first is worked out as the page
    // asks for it, and a refresh on top of that did it all two more times.
    if (ref.read(downloadsOverviewProvider.exists)) ref.invalidate(downloadsOverviewProvider);
  }

  @override
  Widget build(BuildContext context) {
    final roots = ref.watch(syncProvider.select((value) => value.items));
    final overview = ref.watch(downloadsOverviewProvider);
    // Which downloads there are and where each stands, not how far along:
    // the queue changes with every progress tick of every download, and
    // watched whole it rebuilt this page - background, every entry - several
    // times a second. The rows and the status card follow the progress
    // themselves.
    ref.watch(downloadQueueProvider.select(_queueShape));
    final queue = ref.read(downloadQueueProvider);
    final padding = AdaptiveLayout.adaptivePadding(context);
    final userId = ref.watch(userProvider.select((user) => user?.id));
    final data = switch (overview.value) {
      final value? when value.isOf(userId) => value,
      _ => null,
    };

    final all = data?.entries ?? const <DownloadedEntry>[];
    // "On this device" means on this device: a download that has nothing
    // here yet is in the queue, and one that stopped with nothing here is
    // listed apart, under what it is.
    final entries = all.where((entry) => entry.onDevice.isNotEmpty).toList();
    final stalled =
        all.where((entry) => entry.onDevice.isEmpty && !entry.files.any((file) => queue.containsKey(file.id))).toList();
    final available = {for (final entry in entries) _filterOf(entry.model)};
    final shown = entries.where((entry) => filter == _LibraryFilter.all || _filterOf(entry.model) == filter).toList();

    return PullToRefresh(
      refreshOnStart: false,
      onRefresh: () async {
        await ref.read(syncProvider.notifier).refresh();
        if (!context.mounted) return;
        ref.invalidate(downloadsOverviewProvider);
        await ref.read(downloadsOverviewProvider.future);
      },
      child: (context) => NestedScaffold(
        background: BackgroundImage(images: roots.map((value) => value.images).nonNulls.toList()),
        body: CustomScrollView(
          scrollCacheExtent: posterCacheExtent(ref),
          physics: const AlwaysScrollableScrollPhysics(),
          controller: AdaptiveLayout.scrollOf(context, HomeTabs.sync),
          slivers: [
            if (AdaptiveLayout.viewSizeOf(context) == ViewSize.phone)
              NestedSliverAppBar(
                parent: context,
                route: LibrarySearchRoute(),
              )
            else
              const DefaultSliverTopBadding(),
            SliverPadding(
              padding: padding,
              sliver: SliverToBoxAdapter(
                // The page's own tools sit beside its title, not at the far
                // end of the line: that corner is the app's SyncPlay and
                // cast pair, drawn over the page, and they landed on them.
                child: Row(
                  spacing: 4,
                  children: [
                    Flexible(
                      child: Text(
                        context.localized.downloadsTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // The size of every page's title (Settings, Users).
                        style: Theme.of(context).textTheme.headlineLarge,
                      ),
                    ),
                    const SizedBox(width: 4),
                    // Debug builds only. kDebugMode is a constant, so a release
                    // build drops the viewer and drift_db_viewer with it.
                    if (kDebugMode)
                      LookIconButton(
                        tooltip: "View database",
                        onTap: () => Navigator.of(context, rootNavigator: true).push(
                          AppPageRoute(
                            builder: (context) => DriftDbViewer(ref.read(syncProvider.notifier).debugDatabase),
                          ),
                        ),
                        icon: const Icon(IconsaxPlusLinear.driver),
                      ),
                    // Files from this device are played from here too.
                    LookIconButton(
                      tooltip: context.localized.localFilesTitle,
                      onTap: () => context.pushRoute(const LocalMediaRoute()),
                      icon: const Icon(IconsaxPlusLinear.video_square),
                    ),
                    LookIconButton(
                      tooltip: context.localized.downloadSettings,
                      onTap: () => _showDownloadSettings(context),
                      icon: const Icon(IconsaxPlusLinear.setting_2),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: padding.copyWith(top: 12, bottom: 8),
              sliver: SliverToBoxAdapter(
                child: DownloadsStatusCard(overview: data),
              ),
            ),
            if (queue.isNotEmpty) ..._queueSlivers(context, queue, data, padding),
            if (entries.isNotEmpty) ...[
              SliverPadding(
                padding: padding.copyWith(top: 24, bottom: 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      // The app's section heading over a page's rows.
                      LookSectionLabel(context.localized.downloadsOnDevice, large: true, padding: EdgeInsets.zero),
                      if (available.length > 1)
                        LookChoiceChips<_LibraryFilter>(
                          scrollable: true,
                          options: {
                            for (final value in [
                              _LibraryFilter.all,
                              ..._LibraryFilter.values.where((value) => available.contains(value)),
                            ])
                              value: _filterLabel(context, value),
                          },
                          selected: filter,
                          onSelected: (value) => setState(() => filter = value),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: padding,
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 560,
                    mainAxisExtent: 132,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 4,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (context, index) => FocusProvider(
                    autoFocus: index == 0 && queue.isEmpty,
                    child: DownloadedRow(entry: shown[index]),
                  ),
                ),
              ),
            ],
            if (stalled.isNotEmpty) ...[
              SliverPadding(
                padding: padding.copyWith(top: 24, bottom: 4),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      LookSectionLabel(
                        context.localized.downloadsNotDownloadedTitle,
                        large: true,
                        padding: EdgeInsets.zero,
                      ),
                      Text(
                        context.localized.downloadsNotDownloadedDesc,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: padding,
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 560,
                    mainAxisExtent: 132,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 4,
                  ),
                  itemCount: stalled.length,
                  itemBuilder: (context, index) => DownloadedRow(entry: stalled[index]),
                ),
              ),
            ],
            if (entries.isEmpty && stalled.isEmpty && overview.hasValue && queue.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: IconsaxPlusLinear.document_download,
                  title: context.localized.downloadsEmptyTitle,
                  hint: context.localized.downloadsEmptyDesc,
                ),
              ),
            const DefaultSliverBottomPadding(),
          ],
        ),
      ),
    );
  }

  List<Widget> _queueSlivers(
    BuildContext context,
    Map<String, DownloadStream> queue,
    DownloadsOverview? overview,
    EdgeInsets padding,
  ) {
    // What needs a hand first, then what is moving, then what is waiting.
    int rank(DownloadStream stream) => switch (stream.status) {
          TaskStatus.failed || TaskStatus.notFound => 0,
          TaskStatus.running => 1,
          TaskStatus.enqueued || TaskStatus.waitingToRetry => 2,
          TaskStatus.paused => 3,
          _ => 4,
        };
    final streams = queue.values.toList()..sort((a, b) => rank(a).compareTo(rank(b)));
    return [
      SliverPadding(
        padding: padding.copyWith(top: 16, bottom: 4),
        sliver: SliverToBoxAdapter(
          child: LookSectionLabel(
            context.localized.downloadsInProgress(streams.length),
            large: true,
            padding: EdgeInsets.zero,
          ),
        ),
      ),
      SliverPadding(
        padding: padding,
        sliver: SliverList.builder(
          itemCount: streams.length,
          itemBuilder: (context, index) {
            final stream = streams[index];
            return FocusProvider(
              autoFocus: index == 0 && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
              child: DownloadQueueRow(stream: stream, label: overview?.labels[stream.id]),
            );
          },
        ),
      ),
    ];
  }
}

/// The queue as this page lays it out: each download and its state, in a
/// string so an unchanged layout compares equal.
String _queueShape(Map<String, DownloadStream> queue) =>
    [for (final entry in queue.entries) '${entry.key}:${entry.value.status.name}:${entry.value.needsRetry}'].join('|');

_LibraryFilter _filterOf(ItemBaseModel? model) => switch (model?.type) {
      FladderItemType.movie => _LibraryFilter.films,
      FladderItemType.series => _LibraryFilter.shows,
      FladderItemType.musicAlbum ||
      FladderItemType.audio ||
      FladderItemType.playlist ||
      FladderItemType.musicArtist =>
        _LibraryFilter.music,
      _ => _LibraryFilter.other,
    };

String _filterLabel(BuildContext context, _LibraryFilter filter) => switch (filter) {
      _LibraryFilter.all => context.localized.all,
      _LibraryFilter.films => context.localized.downloadsFilterFilms,
      _LibraryFilter.shows => context.localized.downloadsFilterShows,
      _LibraryFilter.music => context.localized.downloadsFilterMusic,
      _LibraryFilter.other => context.localized.downloadsFilterOther,
    };

Future<void> _showDownloadSettings(BuildContext context) {
  return showTvDialog(
    context: context,
    builder: (context) => LookDialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Consumer(
          builder: (context, ref, _) => StatefulBuilder(
            // Named, with the panels' close, as every dialog is.
            builder: (context, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LookPanelHeader(
                  title: context.localized.downloadSettings,
                  close: const LookCloseButton(),
                  padding: LookPanelHeader.defaultPadding.copyWith(top: 8),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 16),
                    children: buildClientSettingsDownload(context, ref, setState),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
