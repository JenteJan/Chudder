import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' show CollectionType;
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/library_screen_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/dashboard/dashboard_rows.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/metadata/refresh_metadata.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/screens/shared/nested_scaffold.dart';
import 'package:chudder/screens/shared/nested_sliver_appbar.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/continue_row.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/sliver_list_padding.dart';
import 'package:chudder/widgets/navigation_scaffold/components/background_image.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_items.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/screens/arrange/home_row_menu.dart';
import 'package:chudder/screens/labels/label_row.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/offline_empty_state.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/focus_mark_clip.dart';

@RoutePage()
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> with SingleTickerProviderStateMixin {
  final GlobalKey<RefreshIndicatorState>? refreshKey = GlobalKey();

  bool refreshing = false;

  /// A library picked for the first time is loading, and has been for
  /// longer than [kRefreshIndicatorDelay]: the page's own spinner shows.
  bool _showLibrarySpinner = false;
  Timer? _librarySpinnerTimer;

  /// The library [_loadPickedLibrary] is loading.
  ViewModel? _picking;

  @override
  void dispose() {
    _librarySpinnerTimer?.cancel();
    super.dispose();
  }

  /// Loads the rows of a library picked for the first time.
  ///
  /// It went through the pull-to-refresh indicator, which drops from the top
  /// of the page - right over the picker card's label the choice was just
  /// made on. Nobody pulled: the page dims as for a refresh, and the app's
  /// spinner shows in the middle of it, once the load has taken long enough
  /// to be worth saying so.
  ///
  /// Not once its rows from last time are on screen (see
  /// [LibraryScreen.showsRowsOf]): there is something to look at.
  Future<void> _loadPickedLibrary(ViewModel view) async {
    if (refreshing) return;
    setState(() {
      refreshing = true;
      _picking = view;
    });
    _librarySpinnerTimer = Timer(kRefreshIndicatorDelay, () {
      if (mounted && refreshing && !ref.read(libraryScreenProvider.notifier).showsRowsOf(view)) {
        setState(() => _showLibrarySpinner = true);
      }
    });
    try {
      await ref.read(libraryScreenProvider.notifier).fetchAllLibraries();
    } finally {
      _librarySpinnerTimer?.cancel();
      _librarySpinnerTimer = null;
      if (mounted) {
        setState(() {
          refreshing = false;
          _picking = null;
          _showLibrarySpinner = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    // The first load runs here rather than through the refresh indicator.
    //
    // It used to be [PullToRefresh]'s refreshOnStart, which shows the spinner
    // and dims the page whatever the reason for it. Coming back from a film -
    // where the provider is keepAlive and every row is still in memory - that
    // meant a spinner, a dimmed page, every row replaced, the genre rows
    // re-rolled and the scroll position thrown away, to arrive at what was
    // already on screen. A pull, F5 or turning on a new filter still shows the
    // indicator, because those are somebody asking for one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final views = ref.read(libraryScreenProvider).views;
      if (views.isNotEmpty) return;
      ref.read(libraryScreenProvider.notifier).fetchAllLibraries(reuseKnownViews: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final libraryScreenState = ref.watch(libraryScreenProvider);
    final library = ref.read(libraryScreenProvider.notifier);
    final views = libraryScreenState.views;
    final combineContinue = ref.watch(homeSettingsProvider.select((value) => value.nextUp == HomeNextUp.combined));
    final continueWide =
        ref.watch(homeSettingsProvider.select((value) => value.continueArt == HomeContinueArt.screenshots));
    final continueEpisodes = ref.watch(homeSettingsProvider.select((value) => value.continueEpisodes));
    final recommendations = libraryContinueRows(
      libraryScreenState.recommendations,
      combine: combineContinue,
      episodes: continueEpisodes,
      showsPlayedAt: ref.read(dashboardProvider.notifier).showsPlayedAt,
    );
    final favourites = libraryScreenState.favourites;
    final selectedView = libraryScreenState.selectedViewModel;
    final genres = libraryScreenState.genres;
    final padding = AdaptiveLayout.adaptivePadding(context);
    // The rows the device makes of a library kept whole.
    final storeRows = libraryScreenState.storeRows;
    // Offline the libraries are stand-ins built from the downloads (see
    // [LibraryScreenNotifier]); searching one, asking the server to scan it or
    // arranging its page has nothing to act on.
    final offline = ref.watch(offlineStateProvider);
    final arranged = selectedView?.libraryKey;
    String? rowMenu(String key) => offline ? null : key;
    PosterRow storeRow(RecommendedModel row, String homeRow) {
      final library = selectedView;
      final (key, sort) = switch (row.name) {
        RecentlyPlayed() => (
          'lib-store-played',
          // The server cannot sort shows by when their episodes were played.
          library?.collectionType == CollectionType.tvshows ? null : SortingOptions.datePlayed,
        ),
        HighlyRated() => ('lib-store-rated', SortingOptions.communityRating),
        _ => ('lib-store-similar', null),
      };
      return PosterRow(
        key: ValueKey(key),
        homeRow: rowMenu(homeRow),
        contentPadding: padding,
        posters: row.posters,
        onLabelClick: library == null || sort == null
            ? null
            : () => context.pushRoute(
                  LibrarySearchRoute(
                    parentId: [library.id],
                    sortingOptions: sort,
                    sortOrder: SortingOrder.descending,
                    recursive: true,
                  ),
                ),
        label: row.type != null
            ? "${row.type?.label(context.localized)} - ${row.name.label(context.localized)}"
            : row.name.label(context.localized),
      );
    }

    // Scanning is the server's to allow: for anyone else it failed.
    final canScan = ref.watch(userProvider.select((user) => user?.isAdmin ?? false));

    final labels = arranged == null || offline
        ? const <String>[]
        : ref.watch(libraryLabelIdsProvider(arranged)).split('\n');

    /// What a place on the page shows: nothing while it is empty.
    List<Widget> rowsOf(String key) => switch (key) {
      LibraryRowKeys.carryOn || LibraryRowKeys.latest || LibraryRowKeys.suggestions => [
        for (final row in recommendations)
          if (row.posters.isNotEmpty && libraryRowKeyOf(row) == key)
            PosterRow(
              key: ValueKey('lib-rec-${row.name.label(context.localized)}-${row.type}'),
              homeRow: rowMenu(key),
              contentPadding: padding,
              posters: row.posters,
              // Not primaryPosters: that swaps each poster for the item's own
              // image, which for an episode is a wide still, so the Continue
              // row came out as short wide tiles among rows of posters. The
              // dashboard's Continue row has always used posters.
              wideArt: continueWide && key == LibraryRowKeys.carryOn,
              // Named the way Home names the same rows: what kind of row
              // first, then the title it was drawn from.
              label: row.name is Continue && combineContinue
                  ? context.localized.dashboardContinueWatching
                  : row.type != null
                  ? "${row.type?.label(context.localized)} - ${row.name.label(context.localized)}"
                  : row.name.label(context.localized),
            ),
      ],
      LibraryRowKeys.favourites => [
        if (favourites.isNotEmpty)
          PosterRow(
            key: const ValueKey('lib-favourites'),
            homeRow: rowMenu(key),
            contentPadding: padding,
            onLabelClick: () => context.pushRoute(
              LibrarySearchRoute(
                parentId: [selectedView?.id ?? ""],
              ).withFilter(const LibraryFilterModel(favourites: true, recursive: true)),
            ),
            posters: favourites,
            label: context.localized.favorites,
          ),
      ],
      LibraryRowKeys.played => [
        for (final row in storeRows)
          if (row.name is RecentlyPlayed) storeRow(row, key),
      ],
      LibraryRowKeys.rated => [
        for (final row in storeRows)
          if (row.name is HighlyRated) storeRow(row, key),
      ],
      LibraryRowKeys.similar => [
        for (final row in storeRows)
          if (row.name is Other) storeRow(row, key),
      ],
      LibraryRowKeys.genres => [
        for (final row in genres)
          if (row.posters.isNotEmpty)
            PosterRow(
              key: ValueKey('lib-genre-${row.name.label(context.localized)}'),
              homeRow: rowMenu(key),
              contentPadding: padding,
              posters: row.posters,
              onLabelClick: () => context.pushRoute(
                LibrarySearchRoute(
                  parentId: [selectedView?.id ?? ""],
                ).withFilter(
                  LibraryFilterModel(
                    recursive: true,
                    genres: {(row.name as Other).customLabel: true},
                    types: row.kinds,
                  ),
                ),
              ),
              label: row.type != null
                  ? "${row.type?.label(context.localized)} - ${row.name.label(context.localized)}"
                  : row.name.label(context.localized),
            ),
      ],
      _ => [
        if (key.startsWith(LibraryRowKeys.label))
          if (key.substring(LibraryRowKeys.label.length) case final id when labels.contains(id))
            LabelRow(key: ValueKey('lib-label-$id'), id: id, library: arranged, contentPadding: padding),
      ],
    };
    final drawn = <(String, List<Widget>)>[
      if (arranged != null)
        for (final place in ref.watch(libraryRowsProvider(arranged)))
          if (place.shown)
            if (rowsOf(place.key) case final rows when rows.isNotEmpty) (place.key, rows),
    ];
    // More genres come in under the ones there, wherever those stand.
    int? genresEnd;
    var count = 0;
    for (final (key, rows) in drawn) {
      count += rows.length;
      if (key == LibraryRowKeys.genres) genresEnd = count;
    }

    return NestedScaffold(
      topScrim: true,
      background: BackgroundImage(
        items: [
          ...recommendations.expand((e) => e.posters),
          ...favourites,
        ],
      ),
      body: PullToRefresh(
        // Never automatically: the indicator is for somebody who asked for one.
        // The first load is in [initState].
        refreshOnStart: false,
        // And not on behalf of whatever is drawn inside this page either.
        // `context.refreshData()` walks up the tree and fires the nearest
        // indicator, so anything on the page - a poster's menu marking an
        // episode watched, a sheet closing - could make the whole library
        // fetch itself again: every row replaced, the genre rows re-rolled and
        // the scroll position gone, for a change to one card. What the server
        // says about an item now arrives on its own, over the socket - see
        // [userDataUpdatesProvider] - so nothing here needs a page reload to
        // notice it. A pull, F5 or a new filter still refreshes.
        contextRefresh: false,
        refreshKey: refreshKey,
        onRefresh: () async {
          if (refreshing) return;
          setState(() => refreshing = true);
          try {
            await Future.wait([
              ref.read(libraryScreenProvider.notifier).fetchAllLibraries(),
              if (arranged != null && !offline) refreshLibraryLabels(ProviderScope.containerOf(context, listen: false), arranged),
            ]);
          } finally {
            if (mounted) {
              setState(() => refreshing = false);
            }
          }
        },
        child: (context) => LookSpinnerOverlay(
          loading: _showLibrarySpinner,
          child: AnimatedOpacity(
            opacity: refreshing && !(_picking != null && library.showsRowsOf(_picking!)) ? 0.75 : 1.0,
            duration: const Duration(milliseconds: 175),
            child: SizedBox.expand(
              child: CustomScrollView(
                scrollCacheExtent: posterCacheExtent(ref),
                controller: AdaptiveLayout.scrollOf(context, HomeTabs.library),
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  const DefaultSliverTopBadding(),
                  if (AdaptiveLayout.viewSizeOf(context) == ViewSize.phone)
                    NestedSliverAppBar(
                      route: LibrarySearchRoute(),
                      parent: context,
                    ),
                  if (views.isNotEmpty)
                    SliverToBoxAdapter(
                      child: LibraryRow(
                        padding: padding,
                        views: views,
                        sideBarToggle: true,
                        selectedView: libraryScreenState.selectedViewModel,
                        onSelected: (view) {
                          if (refreshing) return;
                          final library = ref.read(libraryScreenProvider.notifier);
                          // A library shown before comes back with its rows at
                          // once, and catches up behind them without the spinner
                          // or the dimmed page: there is something to look at.
                          final remembered = library.remembers(view);
                          library.selectLibrary(view);
                          if (remembered) {
                            library.fetchAllLibraries().ignore();
                          } else {
                            _loadPickedLibrary(view);
                          }
                        },
                      ),
                    ),
                  if (selectedView != null)
                    SliverToBoxAdapter(
                      // Room above and below the buttons, inside the row's
                      // clip, for the remote's focus mark around them.
                      child: Padding(
                        padding: const EdgeInsets.only(
                          top: 24 - FocusMarkClip.focusMarkRoom,
                          bottom: 16 - FocusMarkClip.focusMarkRoom,
                        ),
                        child: SizedBox(
                          height: 40 + 2 * FocusMarkClip.focusMarkRoom,
                          child: ListView(
                            padding: padding.copyWith(top: FocusMarkClip.focusMarkRoom, bottom: FocusMarkClip.focusMarkRoom),
                            shrinkWrap: true,
                            scrollDirection: Axis.horizontal,
                            children: [
                              if (!offline) ...[
                                // The library's own page opens in place over
                                // this one.
                                LookButton(
                                  role: LookRole.secondary,
                                  // Pressing a search is asking to type: the
                                  // field has the selection once it lands.
                                  onTap: () => context.pushRoute(
                                    LibrarySearchRoute(parentId: [selectedView.id], focusSearch: true),
                                  ),
                                  icon: const Icon(IconsaxPlusLinear.search_normal_1),
                                  child: Text("${context.localized.search} ${selectedView.name}..."),
                                ),
                                const SizedBox(width: 8),
                                // The same page, opened to look through rather
                                // than to type: the field is left alone. Its
                                // favourites and genres are the grid's own
                                // filter chips.
                                LookButton(
                                  role: LookRole.secondary,
                                  onTap: () => context.pushRoute(LibrarySearchRoute(parentId: [selectedView.id])),
                                  icon: const Icon(IconsaxPlusLinear.grid_2),
                                  child: Text(context.localized.showFullLibrary),
                                ),
                                const SizedBox(width: 8),
                              ],
                              LookButton(
                                role: LookRole.secondary,
                                onTap: () => context.pushRoute(const LabelsRoute()),
                                icon: const Icon(IconsaxPlusLinear.tag),
                                child: Text(context.localized.labelsMine),
                              ),
                              if (!offline && hasLibraryPage(selectedView.collectionType)) ...[
                                const SizedBox(width: 8),
                                LookButton(
                                  role: LookRole.secondary,
                                  onTap: () => context.pushRoute(ArrangeRoute(library: selectedView.id)),
                                  icon: const Icon(IconsaxPlusLinear.row_vertical),
                                  child: Text(context.localized.arrangeLibrary),
                                ),
                              ],
                              if (!offline && canScan) ...[
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 4.0),
                                  child: VerticalDivider(),
                                ),
                                LookButton(
                                  role: LookRole.secondary,
                                  onTap: () => showRefreshPopup(context, selectedView.id, selectedView.name),
                                  icon: const Icon(IconsaxPlusLinear.refresh),
                                  child: Text(context.localized.scanLibrary),
                                ),
                              ],
                              // Files from this device, played as library items.
                              if (!kIsWeb) ...[
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 4.0),
                                  child: VerticalDivider(),
                                ),
                                LookButton(
                                  role: LookRole.secondary,
                                  onTap: () => context.pushRoute(const LocalMediaRoute()),
                                  icon: const Icon(IconsaxPlusLinear.video_square),
                                  child: Text(context.localized.localFilesTitle),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  // Nothing downloaded, so no stand-in libraries either: a page
                  // blank below its bar.
                  if (offline && views.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: OfflineEmptyState(body: context.localized.offlineLibraryBody),
                    )
                  else
                    // Built as they come into view. Each row was its own
                    // SliverToBoxAdapter, which is not lazy: a library with forty
                    // genres laid all forty out on the first frame and set every
                    // one of their pictures loading. The rows carry a hundred
                    // items now, so it counts for more than it did.
                    HomeRowsDrawn(
                      library: arranged,
                      keys: [for (final (key, _) in drawn) key],
                      child: DashboardRows(
                        spacing: sectionSpacing,
                        // The picker above holds the selection; a row taking it
                        // would drop the pad down the page on arrival.
                        autoFocusFirst: false,
                        onNearEnd: genresEnd == null ? null : library.moreGenres,
                        end: genresEnd,
                        rows: [for (final (_, rows) in drawn) ...rows],
                      ),
                    ),
                  const DefaultSliverBottomPadding(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class LibraryRow extends ConsumerWidget {
  const LibraryRow({
    super.key,
    required this.views,
    this.selectedView,
    required this.padding,
    this.onSelected,
    this.onLongPress,
    this.viewActions,
    this.enableImageCache = true,
    this.sideBarToggle = false,
  });

  /// Whether each library's menu offers to put it in the side bar or take
  /// it off: the Library tab's row, not the control panel's.
  final bool sideBarToggle;

  final List<ViewModel> views;
  final ViewModel? selectedView;
  final EdgeInsets padding;
  final FutureOr Function(ViewModel selected)? onSelected;
  final FutureOr Function(ViewModel selected)? onLongPress;
  final List<ItemActionButton> Function(ViewModel item)? viewActions;
  final bool enableImageCache;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canScan = ref.watch(userProvider.select((user) => user?.isAdmin ?? false));
    final inSideBar = sideBarKeys(context, ref);
    final offline = ref.watch(offlineStateProvider);
    return HorizontalList(
      label: context.localized.library(views.length),
      items: views,
      height: 155,
      // This row is the top of the screen, where the arrows and the
      // jump-to-current dot sit under the SyncPlay and Cast buttons. The row
      // scrolls by drag and wheel regardless.
      showScrollControls: false,
      autoFocus: true,
      startIndex: selectedView != null ? views.indexOf(selectedView!) : null,
      contentPadding: padding,
      itemBuilder: (context, index) {
        final view = views[index];
        final isSelected = selectedView == view;
        final List<ItemAction> combinedViewActions = [
          ItemActionButton(
            label: Text(context.localized.search),
            icon: const Icon(IconsaxPlusLinear.search_normal_1),
            action: () => context.pushRoute(LibrarySearchRoute(parentId: [view.id])),
          ),
          if (canScan)
            ItemActionButton(
              label: Text(context.localized.scanLibrary),
              icon: const Icon(IconsaxPlusLinear.refresh),
              action: () => showRefreshPopup(context, view.id, view.name),
            ),
          if (sideBarToggle && !offline && hasLibraryPage(view.collectionType)) arrangeLibraryAction(context, view.id),
          // The way back for a library taken off the side bar, and the way
          // to take one off from here too.
          if (sideBarToggle)
            !inSideBar.contains('${BarKeys.library}${view.id}')
                ? ItemActionButton(
                    label: Text(context.localized.addToSideBar),
                    icon: const Icon(IconsaxPlusLinear.add_circle),
                    action: () => setLibraryInSideBar(context, ref, view, true),
                  )
                : ItemActionButton(
                    label: Text(context.localized.removeFromSideBar),
                    icon: const Icon(IconsaxPlusLinear.minus_cirlce),
                    action: () => setLibraryInSideBar(context, ref, view, false),
                  ),
          ...?viewActions?.call(view),
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FocusButton(
              ringOnHover: true,
              borderRadius: lookCardRadius(context),
              key: Key(view.id),
              onTap: isSelected ? null : () => onSelected?.call(view),
              // On the Library tab a long press - a finger's, a remote's long
              // OK - opens the card's menu, as a right click does: its side bar
              // entry is only put back from there. Search leads it.
              onLongPress: onLongPress != null
                  ? () => onLongPress?.call(view)
                  : sideBarToggle
                  ? () => showItemActions(context, combinedViewActions, useIcons: true, title: view.name)
                  : () => context.pushRoute(LibrarySearchRoute(parentId: [view.id])),
              onSecondaryTapDown: (details) async {
                await showLookMenu(
                  context: context,
                  anchor: SurfaceAnchor.point(details.globalPosition),
                  items: combinedViewActions.popupMenuItems(useIcons: true),
                );
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: lookCardRadius(context),
                ),
                // The open library marked the look's way for "current", not
                // with a ring: a ring is what the remote's focus wears, and
                // the two could not be told apart.
                foregroundDecoration: isSelected ? lookCurrentCardDecoration(context) : null,
                clipBehavior: Clip.hardEdge,
                width: 200,
                child: ClipRRect(
                  borderRadius: lookCardRadius(context),
                  child: AspectRatio(
                    aspectRatio: 1.60,
                    child: FladderImage(
                      image: view.imageData?.primary,
                      fit: BoxFit.cover,
                      cachedImage: enableImageCache,
                      placeHolder: Center(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 8,
                          children: [
                            Icon(view.collectionType.icon),
                            Text(
                              view.name,
                              style: Theme.of(context).textTheme.titleMedium,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              spacing: 8,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (isSelected)
                  Container(
                    height: 12,
                    width: 12,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                Text(
                  view.name,
                  style: Theme.of(context).textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.start,
                )
              ],
            )
          ],
        );
      },
    );
  }
}
