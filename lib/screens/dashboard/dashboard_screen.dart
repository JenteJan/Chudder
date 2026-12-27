import 'dart:async';

import 'package:flutter/material.dart' hide ConnectionState;

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/util/app_in_use.dart';
import 'package:chudder/util/app_return.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/cast_lately_provider.dart';
import 'package:chudder/providers/dashboard_mode_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/providers/websocket/socket_hearing.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/arrange/home_row_menu.dart';
import 'package:chudder/screens/dashboard/dashboard_rows.dart';
import 'package:chudder/screens/dashboard/home_banner_widget.dart';
import 'package:chudder/screens/dashboard/home_refresh.dart';
import 'package:chudder/screens/dashboard/music_dashboard_screen.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/labels/label_row.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/screens/shared/nested_scaffold.dart';
import 'package:chudder/screens/shared/nested_sliver_appbar.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/continue_row.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/sliver_list_padding.dart';
import 'package:chudder/widgets/navigation_scaffold/components/background_image.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/offline_empty_state.dart';
import 'package:chudder/widgets/shared/pinch_poster_zoom.dart';
import 'package:chudder/widgets/shared/poster_size_slider.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';
import 'package:chudder/widgets/shared/route_of.dart';

@RoutePage()
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  late final Timer _timer;
  final GlobalKey<RefreshIndicatorState> _refreshIndicatorKey = GlobalKey<RefreshIndicatorState>();
  final GlobalKey<RefreshIndicatorState> _musicRefreshKey = GlobalKey<RefreshIndicatorState>();

  late final HomeRefreshSchedule _schedule;

  /// What was watched elsewhere meanwhile is what someone comes back to. The
  /// server tells of a film stopped but never of one under way, and a cast
  /// left with the Home button stops without a word: its place stayed the old
  /// one for as long as the server seemed to be telling everything.
  late final AppReturn _return;

  /// Nothing tells the music rows what was played or marked, so they keep
  /// asking.
  final HomeRefreshSchedule _musicSchedule = HomeRefreshSchedule();

  /// With a television playing, or left playing, it is the television that reports how far it
  /// is, so Home keeps asking.
  bool get _casting => ref.read(castLatelyProvider).mayStillPlay;

  final textController = TextEditingController();

  final selectedPoster = ValueNotifier<ItemBaseModel?>(null);

  TabsRouter? _tabsRouter;

  /// The page's route, from [RouteOf]. Asked for with this page's own context
  /// it made all of Home depend on it, and every row was built again each time
  /// a page opened over it or closed.
  ModalRoute<dynamic>? _route;

  /// Whether the rows have waited long enough for the ones above them; see
  /// [_revealHold].
  bool _holdOver = false;
  Timer? _holdTimer;

  @override
  void initState() {
    super.initState();
    // A refresh that came due while the app was not in use is had on return.
    appInUse.addListener(_refreshIfDue);
    _return = AppReturn(() {
      if (!mounted || ref.read(musicDashboardModeProvider)) return;
      ref.read(dashboardProvider.notifier).refetchContinue().ignore();
    });
    _timer = Timer.periodic(kHomeRefreshCheck, (_) => _refreshIfDue());
    // Listened to from the start, to know what came in since.
    final hearing = ref.read(socketHearingProvider);
    _schedule = HomeRefreshSchedule(
      toldSince: () => _casting ? null : hearing.since,
      upToDate: () =>
          ref.read(viewsProvider.notifier).lastFetchAnswered && ref.read(dashboardProvider.notifier).lastFetchAnswered,
    );
    _holdTimer = Timer(_revealHold, () {
      if (mounted) setState(() => _holdOver = true);
    });
    // The first load, once, and without the indicator - see the PullToRefresh
    // below for why this page must not reload itself on the way back.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final home = ref.read(dashboardProvider);
      // Last session's rows are there to be refreshed, not instead of it.
      if (home.hasContinueRows && !home.fromSnapshot) return;
      _refreshHome();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabsRouter = AutoTabsRouter.of(context);
    if (tabsRouter != _tabsRouter) {
      _tabsRouter?.removeListener(_refreshIfDue);
      _tabsRouter = tabsRouter..addListener(_refreshIfDue);
    }
  }

  @override
  void dispose() {
    appInUse.removeListener(_refreshIfDue);
    _return.dispose();
    _timer.cancel();
    _holdTimer?.cancel();
    _tabsRouter?.removeListener(_refreshIfDue);
    super.dispose();
  }

  /// Whether this screen is what is on screen: its tab is the active one and
  /// nothing is pushed over Home.
  bool get _isVisible =>
      (_tabsRouter?.activeIndex ?? HomeTabs.dashboard.index) == HomeTabs.dashboard.index &&
      (_route?.isCurrent ?? true);

  /// The tab stays alive once it has been shown, so this used to fire every
  /// two minutes for as long as the app was open - a dozen requests a time,
  /// for a screen that was behind the library or a details page. Now it only
  /// refreshes what can be seen, and catches up once when the tab comes back.
  /// How often is [HomeRefreshSchedule]'s to say. The music page stands in
  /// for this one and goes by the same rules.
  void _refreshIfDue() {
    if (!mounted || !_isVisible || !appInUse.value) return;
    if (ref.read(musicDashboardModeProvider)) {
      if (_musicSchedule.due) _musicRefreshKey.currentState?.show();
    } else if (_schedule.due) {
      _refreshIndicatorKey.currentState?.show();
    } else {
      // What is on now goes by the clock, not by anything the server says.
      ref.read(dashboardProvider.notifier).keepLiveTvCurrent();
    }
  }

  /// Whether the server's [change] concerns the rows on this page: one of
  /// its libraries gained or lost something - a Latest row, or Next up for a
  /// new episode - or something in a row was changed or removed.
  bool _libraryChangeAffects(LibraryChange change) {
    final views = ref.read(viewsProvider).dashboardViews;
    if (change.contentsChangedIn(views.map((view) => view.id))) return true;
    // A batch that names no library at all: a server that could not work
    // them out. Better a refresh too many than a new film that never shows.
    if (change.addsOrRemoves && change.collectionFolders.isEmpty) return true;
    final home = ref.read(dashboardProvider);
    return change.touches([
      for (final items in [
        home.continueWatching,
        home.nextUp,
        home.resumeVideo,
        home.resumeAudio,
        home.resumeBooks,
        home.bannerItems,
        for (final view in views) view.recentlyAdded,
      ])
        for (final item in items) item.id,
      ...ref.read(labelItemsProvider).items.keys,
    ]);
  }

  /// The rows a change in the libraries can move - the Latest rows of the
  /// libraries it is in, Continue, Next up and the labels - and not the rest of
  /// [_refreshHome]: the account, the banner and the genre and suggestion rows
  /// stay as they are.
  Future<void> _refreshForLibraryChange(LibraryChange change) async {
    await Future.wait([
      ref.read(viewsProvider.notifier).fetchLatestFor(change).then<void>((_) {}, onError: (_) {}),
      ref.read(dashboardProvider.notifier).fetchNextUpAndResume().then<void>((_) {}, onError: (_) {}),
      ref.read(labelItemsProvider.notifier).refreshHome().then<void>((_) {}, onError: (_) {}),
    ]);
  }

  Future<void> _refreshHome() => _schedule.run(_fetchHome);

  Future<void> _fetchHome() async {
    if (!mounted) return;
    final dashboard = ref.read(dashboardProvider.notifier);
    final bannerSource = ref.read(homeSettingsProvider).carouselSettings;
    // Favourites change with what you mark; a random pick stays for the session.
    dashboard.fetchBannerItems(bannerSource, force: bannerSource == HomeCarouselSettings.favourites).ignore();
    await dashboard.refresh();
  }

  /// The rows as last split, for as long as they are split out of the same
  /// ones: a new list is a new row, with every card in it built again.
  ({List<ItemBaseModel> resume, List<ItemBaseModel> nextUp})? _apart;
  (List<ItemBaseModel>, List<ItemBaseModel>, ContinueEpisodes)? _apartFor;

  ({List<ItemBaseModel> resume, List<ItemBaseModel> nextUp}) _rowsApart(
    List<ItemBaseModel> nextUp,
    List<ItemBaseModel> resume,
    ContinueEpisodes episodes,
  ) {
    final (wasNextUp, wasResume, wasEpisodes) = _apartFor ?? (null, null, null);
    final kept = _apart;
    if (kept != null && identical(wasNextUp, nextUp) && identical(wasResume, resume) && wasEpisodes == episodes) {
      return kept;
    }
    _apartFor = (nextUp, resume, episodes);
    return _apart = splitContinueRows(
      nextUp,
      resume,
      episodes: episodes,
      showsPlayedAt: ref.read(dashboardProvider.notifier).showsPlayedAt,
    );
  }

  @override
  Widget build(BuildContext context) => RouteOf(onRoute: (route) => _route = route, child: _page(context));

  Widget _page(BuildContext context) {
    if (ref.watch(musicDashboardModeProvider)) {
      return MusicDashboardScreen(refreshKey: _musicRefreshKey, schedule: _musicSchedule);
    }

    ref.listen(
      homeSettingsProvider.select((value) => value.carouselSettings),
      (_, next) => ref.read(dashboardProvider.notifier).fetchBannerItems(next),
    );
    // The rows start where the banner and Continue Watching do (16 past the
    // side bar), not 4 px further left.
    final padding = AdaptiveLayout.adaptivePadding(context, horizontalPadding: 16);
    final bannerType = ref.watch(homeSettingsProvider.select((value) => value.homeBanner));
    final dashboardData = ref.watch(dashboardProvider);
    // Only the rows this screen draws. The full views model also carries the
    // list the drawer shows, and changes to that used to rebuild everything
    // here.
    final dashboardViews = ref.watch(viewsProvider.select((value) => value.dashboardViews));
    final homeSettings = ref.watch(homeSettingsProvider);
    final homeBanner = bannerType != HomeBanner.hide;
    final showResumeRows = homeSettings.nextUp == HomeNextUp.cont || homeSettings.nextUp == HomeNextUp.separate;
    // In rows of their own, a show has as many cards over the two as in the
    // combined one.
    final apart = showResumeRows
        ? _rowsApart(
            homeSettings.nextUp == HomeNextUp.separate ? dashboardData.nextUp : const [],
            dashboardData.resumeVideo,
            homeSettings.continueEpisodes,
          )
        : null;
    final resumeVideo = apart?.resume ?? dashboardData.resumeVideo;
    final resumeAudio = dashboardData.resumeAudio;
    final resumeBooks = dashboardData.resumeBooks;
    final tvChannels = dashboardData.activePrograms;

    final allResume = [...resumeVideo, ...resumeAudio, ...resumeBooks];
    // One entry per thing and in the order it was last played - see
    // [DashboardNotifier]. It used to be the resume lists and the next-up list
    // simply laid end to end, which put everything you are part-way through
    // ahead of everything you finished, however long ago, and let a show you
    // are watching appear in both halves.
    final combined = dashboardData.continueWatching;

    final combinedMode = homeSettings.nextUp == HomeNextUp.combined;
    final bannerSource = homeSettings.carouselSettings;
    // Continue watching, however the rows are set: the combined row, or what
    // is part-way through.
    final continueItems = combinedMode ? combined : (resumeVideo.isNotEmpty ? resumeVideo : allResume);
    final homeCarouselItems = switch (bannerSource) {
      HomeCarouselSettings.cont || HomeCarouselSettings.combined => continueItems,
      HomeCarouselSettings.nextUp => dashboardData.nextUp,
      HomeCarouselSettings.recentlyAdded => _recentlyAdded(dashboardViews),
      HomeCarouselSettings.random ||
      HomeCarouselSettings.favourites =>
        dashboardData.bannerSource == bannerSource ? dashboardData.bannerItems : const <ItemBaseModel>[],
    };

    // The detailed banner is a row of cards itself. Showing what a row further
    // down shows, it takes that row's place rather than standing over a copy.
    final detailedBanner = homeBanner && bannerType == HomeBanner.detailedBanner && homeCarouselItems.isNotEmpty;
    final bannerIsCombinedRow = detailedBanner && bannerSource.isContinue && combinedMode;
    final bannerIsResumeRow = detailedBanner && bannerSource.isContinue && !combinedMode;
    final bannerIsNextUpRow = detailedBanner && bannerSource == HomeCarouselSettings.nextUp && !combinedMode;

    final viewSize = AdaptiveLayout.viewSizeOf(context);

    // The page fills in from the top. Each part of it is drawn once the parts
    // above it have had their answer - the banner, then the rows to carry on
    // with, then the Latest rows, then the rows to browse - so nothing that is
    // already on screen is pushed down by something arriving over it. The
    // Latest rows are often back first, and the page used to build itself
    // from the bottom up: the rows to carry on with and the banner landing on
    // top of them a moment later, taking the selection's place with them.
    // Not for ever: after [_revealHold] whatever is there is shown.
    // The offline layout only once offline has lasted: a moment of it leaves
    // the page as it is. See [kOfflineLayoutDelay].
    final offline = ref.watch(settledOfflineProvider);
    final viewsLoaded = ref.watch(viewsProvider.select((value) => value.loaded));
    final bannerSettled = offline ||
        !homeBanner ||
        switch (bannerSource) {
          HomeCarouselSettings.random || HomeCarouselSettings.favourites => dashboardData.bannerSource == bannerSource,
          HomeCarouselSettings.recentlyAdded => viewsLoaded,
          _ => dashboardData.continueLoaded,
        };
    final labels = ref.watch(homeLabelsProvider);
    final places = ref.watch(homeRowsProvider);

    // Only the rows of things to carry on with. Music and books keep their
    // covers in rows of their own.
    final continueWide = homeSettings.continueArt == HomeContinueArt.screenshots;
    final nextUpRow = apart?.nextUp ?? dashboardData.nextUp;

    /// What a place on Home shows: nothing while it is empty, and offline
    /// nothing that only opens with a server.
    List<Widget> rowsOf(Placed place) => switch (place.key) {
      HomeRowKeys.carryOn => [
        if (showResumeRows && resumeVideo.isNotEmpty && !bannerIsResumeRow)
          PosterRow(
            homeRow: HomeRowKeys.carryOn,
            contentPadding: padding,
            key: const ValueKey('row-resume-video'),
            wideArt: continueWide,
            label: context.localized.dashboardContinueWatching,
            posters: resumeVideo,
          ),
        if (showResumeRows && resumeAudio.isNotEmpty)
          PosterRow(
            homeRow: HomeRowKeys.carryOn,
            contentPadding: padding,
            key: const ValueKey('row-resume-audio'),
            label: context.localized.dashboardContinueListening,
            posters: resumeAudio,
          ),
        if (showResumeRows && resumeBooks.isNotEmpty)
          PosterRow(
            homeRow: HomeRowKeys.carryOn,
            contentPadding: padding,
            key: const ValueKey('row-resume-books'),
            label: context.localized.dashboardContinueReading,
            posters: resumeBooks,
          ),
        if (nextUpRow.isNotEmpty &&
            !bannerIsNextUpRow &&
            (homeSettings.nextUp == HomeNextUp.nextUp || homeSettings.nextUp == HomeNextUp.separate))
          PosterRow(
            homeRow: HomeRowKeys.carryOn,
            contentPadding: padding,
            key: const ValueKey('row-next-up'),
            wideArt: continueWide,
            label: context.localized.nextUp,
            posters: nextUpRow,
          ),
        if (combined.isNotEmpty && combinedMode && !bannerIsCombinedRow)
          PosterRow(
            homeRow: HomeRowKeys.carryOn,
            contentPadding: padding,
            key: const ValueKey('row-continue'),
            wideArt: continueWide,
            // What you left at the end of an episode is something to
            // continue with too; "Next up" needs no row name of its own.
            label: context.localized.dashboardContinueWatching,
            posters: combined,
          ),
      ],
      // Under the rows to carry on with rather than over them: the
      // channels and what is on them now are the slowest thing on
      // the page, and arriving last at the top they pushed
      // everything else down.
      HomeRowKeys.liveTv => [
        if (tvChannels.isNotEmpty)
          PosterRow(
            homeRow: HomeRowKeys.liveTv,
            key: const ValueKey('row-live-tv'),
            contentPadding: padding,
            label: context.localized.activeTvChannels,
            collectionAspectRatio: 0.55,
            onLabelClick: () {
              return LiveTvRoute().navigate(context);
            },
            posters: tvChannels,
          ),
      ],
      HomeRowKeys.suggestions when !offline => [
        ...dashboardData.suggestions.map(
          (row) => PosterRow(
            homeRow: HomeRowKeys.suggestions,
            key: ValueKey('row-suggestion-${row.name.label(context.localized)}-${row.type}'),
            contentPadding: padding,
            // The category says what the row is for; the film it was
            // drawn from says which one it is.
            label: row.type != null
                ? "${row.type!.label(context.localized)} - ${row.name.label(context.localized)}"
                : row.name.label(context.localized),
            posters: row.posters,
          ),
        ),
      ],
      HomeRowKeys.genres when !offline => [
        ...dashboardData.genres.indexed.map(
          (entry) => PosterRow(
            homeRow: HomeRowKeys.genres,
            key: ValueKey(_genreRowKey(dashboardData.genres, entry.$1, context)),
            contentPadding: padding,
            label: entry.$2.name.label(context.localized),
            onLabelClick: entry.$2.name is Other
                ? () => context.router.push(
                      LibrarySearchRoute().withFilter(
                        LibraryFilterModel(
                          recursive: true,
                          genres: {(entry.$2.name as Other).customLabel: true},
                          types: entry.$2.kinds,
                        ),
                      ),
                    )
                : null,
            posters: entry.$2.posters,
          ),
        ),
      ],
      final key when key.startsWith(HomeRowKeys.label) => [
        if (labels.ids.contains(key.substring(2)))
          LabelRow(key: ValueKey('row-label-${key.substring(2)}'), id: key.substring(2), contentPadding: padding),
      ],
      // Server data, cached from when there was a server. Offline these are
      // posters that cannot be opened, so the row is dropped rather than
      // shown alongside the downloads.
      final key when key.startsWith(HomeRowKeys.library) && !offline => [
        for (final view in dashboardViews)
          if (view.id == key.substring(2) &&
              view.recentlyAdded.isNotEmpty &&
              view.collectionType != CollectionType.livetv)
            PosterRow(
              homeRow: key,
              key: ValueKey('row-recent-${view.id}'),
              contentPadding: padding,
              label: context.localized.dashboardRecentlyAdded(view.name),
              collectionAspectRatio: view.collectionType.aspectRatio,
              onLabelClick: () {
                if (view.collectionType == CollectionType.livetv) {
                  return LiveTvRoute().navigate(context);
                }
                return context.router.push(
                  LibrarySearchRoute(
                    parentId: [view.id],
                    // Shows, not episodes: the row collapses new
                    // episodes to their series, so "see more" lands
                    // on the same thing — series, newest content
                    // first. Flip the type filter to episodes
                    // yourself if that's what you're after.
                    types: switch (view.collectionType) {
                      CollectionType.tvshows => {
                          FladderItemType.series: true,
                        },
                      _ => {},
                    },
                    sortingOptions: switch (view.collectionType) {
                      CollectionType.tvshows ||
                      CollectionType.books ||
                      CollectionType.boxsets ||
                      CollectionType.folders ||
                      CollectionType.music =>
                        SortingOptions.dateLastContentAdded,
                      _ => SortingOptions.dateAdded,
                    },
                    sortOrder: SortingOrder.descending,
                    recursive: true,
                  ),
                );
              },
              posters: view.recentlyAdded,
            ),
      ],
      _ => const [],
    };

    // Whether what stands there has had its answer: a row is drawn once
    // those over it have.
    bool settled(Placed place) => switch (place.key) {
      HomeRowKeys.carryOn => dashboardData.continueLoaded,
      HomeRowKeys.liveTv => true,
      HomeRowKeys.suggestions || HomeRowKeys.genres =>
        offline ||
        dashboardData.browseLoaded ||
        dashboardData.suggestions.isNotEmpty ||
        dashboardData.genres.isNotEmpty,
      final key when key.startsWith(HomeRowKeys.label) => labels.settled,
      _ => viewsLoaded || offline,
    };

    // Labels and libraries that are not known yet have no place to wait at:
    // what is to stand under them waits by where they were put, or usually go.
    final librariesKnown = viewsLoaded || offline;
    final storedRows = ref.watch(televisionProvider) && homeSettings.televisionApart
        ? homeSettings.televisionRows
        : homeSettings.homeRows;
    final there = {for (final place in places) place.key};
    bool awaited(Placed place) {
      final browse = place.key == HomeRowKeys.suggestions || place.key == HomeRowKeys.genres;
      if (!librariesKnown &&
          (awaitsBefore(place.key, storedRows, there, HomeRowKeys.library) || (storedRows.isEmpty && browse))) {
        return true;
      }
      return !labels.settled &&
          (awaitsBefore(place.key, storedRows, there, HomeRowKeys.label) ||
              (storedRows.isEmpty &&
                  place.key != HomeRowKeys.carryOn &&
                  !place.key.startsWith(HomeRowKeys.label)));
    }

    final rows = <Widget>[];
    final drawn = <String>[];
    var everything = _holdOver || bannerSettled;
    for (final place in places) {
      if (!everything) break;
      if (!place.shown) continue;
      if (!_holdOver && awaited(place)) break;
      final its = rowsOf(place);
      if (its.isNotEmpty) drawn.add(place.key);
      rows.addAll(its);
      everything = _holdOver || settled(place);
    }

    return NestedScaffold(
      topScrim: true,
      background: ValueListenableBuilder<ItemBaseModel?>(
        valueListenable: selectedPoster,
        builder: (_, value, _) {
          return BackgroundImage(
            images: (value != null
                    ? [value]
                    : [
                        ...homeCarouselItems,
                        ...dashboardData.nextUp,
                        ...allResume,
                      ])
                .map((e) => e.images)
                .nonNulls
                .toList(),
          );
        },
      ),
      body: PullToRefresh(
        // Never on its own, and never on behalf of what is drawn inside it.
        //
        // Reloading here is what moved the selection about. Coming back from a
        // film this page fetched itself again: its rows emptied for a moment,
        // the scroll offset clamped towards the top because there was briefly
        // nothing to scroll, and the lazy list threw away every row that had
        // gone out of view - the one holding the selection among them. What came
        // back was new rows, scrolled to their first item (see
        // [HorizontalList._measureFirstItem]), and the selection landed wherever
        // that left it. The first load is in [initState]; a pull, F5 or the
        // catch-up on a tab change still refresh.
        refreshOnStart: false,
        contextRefresh: false,
        refreshKey: _refreshIndicatorKey,
        displacement: 80 + MediaQuery.viewPaddingOf(context).top,
        onRefresh: _refreshHome,
        liveUpdates: LiveLibraryUpdates(
          affects: _libraryChangeAffects,
          refresh: _refreshForLibraryChange,
        ),
        child: (context) => PinchPosterZoom(
          scaleDifference: (difference) => ref.read(clientSettingsProvider.notifier).addPosterSize(difference),
          child: CustomScrollView(
            scrollCacheExtent: posterCacheExtent(ref),
            controller: AdaptiveLayout.scrollOf(context, HomeTabs.dashboard),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (bannerType != HomeBanner.detailedBanner) const DefaultSliverTopBadding(),
              if (viewSize == ViewSize.phone)
                NestedSliverAppBar(
                  route: LibrarySearchRoute(),
                  parent: context,
                ),
              if (homeBanner && homeCarouselItems.isNotEmpty) ...{
                SliverToBoxAdapter(
                  child: Padding(
                    padding: AdaptiveLayout.adaptivePadding(
                      context,
                      horizontalPadding: 0,
                    ),
                    child: HomeBannerWidget(
                      posters: homeCarouselItems,
                      label: bannerSource.rowLabel(context),
                      onSelect: (poster) => selectedPoster.value = poster,
                    ),
                  ),
                ),
              },
              if (AdaptiveLayout.of(context).isDesktop)
                const SliverToBoxAdapter(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      PosterSizeWidget(),
                      _ArrangeHomeIcon(),
                    ],
                  ),
                ),
              HomeRowsDrawn(
                keys: drawn,
                child: DashboardRows(
                  autoFocusFirst: homeCarouselItems.isEmpty,
                  // The one section rhythm, as on every page with rows.
                  spacing: sectionSpacing,
                  rows: rows,
                ),
              ),
              if (_holdOver || everything) const SliverToBoxAdapter(child: _ArrangeHome()),
              // Offline the page is built from the downloads, and when none of
              // them is waiting to be watched it had no rows at all: a blank
              // page that looked broken rather than offline.
              if (offline &&
                  homeCarouselItems.isEmpty &&
                  combined.isEmpty &&
                  allResume.isEmpty &&
                  labels.ids.isEmpty &&
                  dashboardData.nextUp.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: OfflineEmptyState(
                    title: context.localized.offlineHomeTitle,
                    body: context.localized.offlineHomeBody,
                  ),
                ),
              const DefaultSliverBottomPadding(),
            ],
          ),
        ),
      ),
    );
  }
}

class _ArrangeHomeIcon extends StatelessWidget {
  const _ArrangeHomeIcon();

  @override
  Widget build(BuildContext context) => LookIconButton(
    icon: const Icon(IconsaxPlusLinear.row_vertical),
    tooltip: context.localized.arrangeHome,
    onTap: () => context.router.push(ArrangeRoute()),
  );
}

/// Under the last row: where all of this is arranged.
class _ArrangeHome extends StatelessWidget {
  const _ArrangeHome();

  @override
  Widget build(BuildContext context) => Padding(
    padding: AdaptiveLayout.adaptivePadding(context, horizontalPadding: 16).copyWith(top: sectionSpacing + 8, bottom: 8),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: LookButton(
        role: LookRole.secondary,
        icon: const Icon(IconsaxPlusLinear.row_vertical),
        onTap: () => context.router.push(ArrangeRoute()),
        onFocusChanged: (focused) {
          if (focused) context.ensureVisible();
        },
        child: Text(context.localized.arrangeHome),
      ),
    ),
  );
}

/// How long the rows of the dashboard wait for the ones above them before
/// they are shown anyway: a slow Next up on a large library is no reason for
/// a blank page under rows that are ready.
const _revealHold = Duration(seconds: 3);

/// What was added last across the libraries on the home page, newest first:
/// what their Recently added rows hold, as one list.
/// The key of the genre row at [index]: by its name, and for a second row of
/// the same name - films and shows can both have a Drama row - its count, so
/// no two rows share a key.
String _genreRowKey(List<RecommendedModel> rows, int index, BuildContext context) {
  final name = rows[index].name.label(context.localized);
  final before = rows.take(index).where((row) => row.name.label(context.localized) == name).length;
  return before == 0 ? 'row-genre-$name' : 'row-genre-$name-$before';
}

List<ItemBaseModel> _recentlyAdded(List<ViewModel> views) {
  final items = views
      .where((view) => view.collectionType != CollectionType.livetv)
      .expand((view) => view.recentlyAdded)
      .toList()
    ..sort((a, b) => (b.overview.dateAdded ?? DateTime(0)).compareTo(a.overview.dateAdded ?? DateTime(0)));
  return items.take(20).toList();
}
