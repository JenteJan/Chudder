import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/library_view_type.dart';
import 'package:chudder/widgets/shared/adjusted_media_query.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/screens/shared/media/people_row.dart';
import 'package:chudder/providers/search_extras_provider.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/boxset_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/saved_library_filters_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/collections/collection_add_titles.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/collections/add_to_collection.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/library_search/widgets/alphabet_scrubber.dart';
import 'package:chudder/screens/library_search/widgets/library_filter_chips.dart';
import 'package:chudder/screens/library_search/widgets/library_play_options_.dart';
import 'package:chudder/screens/library_search/widgets/library_saved_filters.dart';
import 'package:chudder/screens/library_search/widgets/library_sort_dialogue.dart';
import 'package:chudder/screens/library_search/widgets/library_views.dart';
import 'package:chudder/screens/library_search/widgets/search_kind_grid.dart';
import 'package:chudder/screens/library_search/widgets/suggestion_search_bar.dart';
import 'package:chudder/screens/playlists/add_to_playlists.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/nested_scaffold.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/debouncer.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/providers/discover_search_provider.dart';
import 'package:chudder/screens/seerr/widgets/seerr_poster_row.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/util/position_provider.dart';
import 'package:chudder/util/refresh_again.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/router_extension.dart';
import 'package:chudder/widgets/navigation_scaffold/components/background_image.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/settings_user_icon.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_utils.dart';
import 'package:chudder/widgets/shared/bottom_menu_bar.dart';
import 'package:chudder/widgets/shared/fladder_scrollbar.dart';
import 'package:chudder/widgets/shared/hide_on_scroll.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/screens/labels/label_picker.dart';
import 'package:chudder/screens/library_search/widgets/search_labels.dart';
import 'package:chudder/models/title_goal.dart';
import 'package:chudder/screens/shared/add_titles/title_pick_bar.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/pinch_poster_zoom.dart';
import 'package:chudder/widgets/shared/poster_size_slider.dart';
import 'package:chudder/widgets/shared/offline_empty_state.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
import 'package:chudder/widgets/shared/scroll_position.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/sticky_heading.dart';
import 'package:chudder/widgets/shared/size_select.dart';

@RoutePage()
class LibrarySearchScreen extends ConsumerStatefulWidget {
  final String? query;
  final List<String>? parentId;
  final bool? favourites;
  final SortingOrder? sortOrder;
  final SortingOptions? sortingOptions;
  final Map<FladderItemType, bool>? types;
  final Map<String, bool>? genres;
  final Map<Studio, bool>? studios;
  final Map<ItemFilter, bool>? itemFilters;
  final Map<String, bool>? tags;
  final Map<int, bool>? years;
  final bool? recursive;
  final bool? isDefault;

  /// Opened from a collection's or a label's "add titles": the library to pick
  /// from, with every filter, and a bar that adds what is selected to it.
  final TitleGoal? pickFor;

  /// Opened by pressing a search - the library's search pill on the Library
  /// tab: the field takes the selection once the page is there.
  final bool focusSearch;
  const LibrarySearchScreen({
    @QueryParam("query") this.query,
    @QueryParam("parentId") this.parentId,
    @QueryParam("favourites") this.favourites,
    @QueryParam("sortOrder") this.sortOrder,
    @QueryParam("sortOptions") this.sortingOptions,
    @QueryParam("itemTypes") this.types,
    @QueryParam("genres") this.genres,
    @QueryParam("studios") this.studios,
    @QueryParam("itemFilters") this.itemFilters,
    @QueryParam("tags") this.tags,
    @QueryParam("years") this.years,
    @QueryParam("recursive") this.recursive,
    @QueryParam("isDefault") this.isDefault,
    this.pickFor,
    this.focusSearch = false,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _LibrarySearchScreenState();
}

class _LibrarySearchScreenState extends ConsumerState<LibrarySearchScreen> {
  final Debouncer debouncer = Debouncer(const Duration(seconds: 1));
  final GlobalKey<RefreshIndicatorState> refreshKey = GlobalKey<RefreshIndicatorState>();
  final ScrollController scrollController = ScrollController();
  late double lastScale = 0;

  bool loadOnStart = false;

  /// The Search tab's own page: no library, no favourites, just the field.
  bool get isEmptySearchScreen => widget.parentId == null && widget.favourites == null;

  /// Asks the search field to take the selection - see [_onSearchTabShown].
  final TextFieldFocusTrigger _fieldFocus = TextFieldFocusTrigger();

  /// Around the results - the grid and Discover's row after it - for a remote
  /// leaving the keyboard to the right. Never focused itself.
  final FocusNode _resultsFocus = FocusNode(debugLabel: 'Search results', canRequestFocus: false, skipTraversal: true);

  /// The first result, top left, takes the selection. False when there is
  /// nothing on screen to take it.
  bool _focusFirstResult() {
    final candidates = _resultsFocus.traversalDescendants
        .where((node) => node.canRequestFocus && !isFocusGroup(node) && isLiveFocusNode(node))
        .toList();
    if (candidates.isEmpty) return false;
    Rect rectOf(FocusNode node) => node.rect;
    candidates.sort((a, b) {
      final ra = rectOf(a), rb = rectOf(b);
      // One row while the tops are within a few pixels of each other.
      if ((ra.top - rb.top).abs() > 8) return ra.top.compareTo(rb.top);
      return ra.left.compareTo(rb.left);
    });
    candidates.first.requestFocus();
    return true;
  }

  /// A parent-less push that still carries its own filter - a genre or
  /// studio chip on a detail page, say. Without a parentId to key on it
  /// would otherwise share the persistent Search tab's own parent-less
  /// provider, which - once that tab has initialized once - silently kept
  /// the tab's state and dropped the filter this push asked to open on.
  bool get _hasRouteFilters =>
      widget.favourites != null ||
      widget.sortOrder != null ||
      widget.sortingOptions != null ||
      widget.types != null ||
      widget.genres != null ||
      widget.itemFilters != null ||
      widget.studios != null ||
      widget.years != null ||
      widget.tags != null ||
      widget.recursive != null ||
      widget.query != null;

  // Once. It was a getter, so every read - six a build and one per scroll
  // frame from the listener below - joined the ids and made a new key.
  late final Key uniqueKey = widget.parentId != null
      ? Key(widget.parentId!.join(','))
      : (_hasRouteFilters ? UniqueKey() : const Key("EmptySearch"));
  StateNotifierProvider<LibrarySearchNotifier, LibrarySearchModel> get providerKey =>
      librarySearchProvider(uniqueKey);
  LibrarySearchNotifier get libraryProvider => ref.read(librarySearchProvider(uniqueKey).notifier);

  @override
  void didUpdateWidget(covariant LibrarySearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (kIsWeb && ref.read(librarySearchProvider(uniqueKey)).posters.isEmpty) {
      initLibrary();
    }
  }

  @override
  void initState() {
    super.initState();
    // Added once, here, rather than in [initLibrary]: on web that runs again
    // from didUpdateWidget, and each run stacked another listener that was
    // never removed - each asking for the next page on every scroll frame.
    scrollController.addListener(scrollPosition);
    if (isEmptySearchScreen) searchTabShown.addListener(_onSearchTabShown);
    WidgetsBinding.instance.addPostFrameCallback((value) {
      if (widget.focusSearch) _focusFieldOnceArrived();
      initLibrary();
      // Picking titles for something is selecting from the start.
      if (widget.pickFor != null && !ref.read(providerKey).selecteMode) {
        libraryProvider.toggleSelectMode();
      }
    });
  }

  @override
  void dispose() {
    searchTabShown.removeListener(_onSearchTabShown);
    _fieldFocus.dispose();
    _resultsFocus.dispose();
    scrollController.removeListener(scrollPosition);
    scrollController.dispose();
    super.dispose();
  }

  /// The Search tab was pressed: if this is its page, and the page on top of
  /// the tab, the field takes the selection. Pressing the tab is asking to
  /// type. An empty search opened anywhere else - on another tab, or under a
  /// film on this one - is not the page that was asked for.
  void _onSearchTabShown() {
    if (!mounted) return;
    final tabs = TabsRouterScope.of(context)?.controller;
    if (tabs == null || tabs.activeIndex != HomeTabs.search.index) return;
    if (ModalRoute.isCurrentOf(context) == false) return;
    _fieldFocus.request();
  }

  /// The field takes the selection once the page has finished arriving.
  ///
  /// Not before: a field focused while its page was still opening lost the
  /// selection again. So once the page's opening is over, a frame later.
  void _focusFieldOnceArrived() {
    final animation = ModalRoute.of(context)?.animation;
    void request() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.isCurrentOf(context) != false) _fieldFocus.request();
      });
      WidgetsBinding.instance.scheduleFrame();
    }

    if (animation == null || animation.isCompleted) return request();
    void arrived(AnimationStatus status) {
      if (status.isAnimating) return;
      animation.removeStatusListener(arrived);
      if (mounted && status.isCompleted) request();
    }

    animation.addStatusListener(arrived);
  }

  Future<void> initLibrary() async {
    // Started now rather than after the indicator's snap, and without the
    // spinner unless it takes a while - see [RefreshIndicatorLoad.load] - and
    // none over the posters the device had, shown while the server is asked.
    await refreshKey.load(indicatorWanted: () => mounted && ref.read(providerKey).posters.isEmpty);
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: [],
    );
  }

  /// Within a couple of screens of the end. Measured from the end rather than
  /// as a fraction of the whole: at two thousand items, two thirds of the way
  /// down was still seven hundred rows from the bottom, and from there every
  /// scroll frame asked for more.
  void scrollPosition() {
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    if (position.extentAfter < position.viewportDimension * 2) {
      // A search for studios or Discover pages its own grid.
      final page = ref.read(providerKey);
      if (page.searchKind.ownGrid && page.filters.searchQuery.trim().isNotEmpty) {
        ref.read(searchKindResultsProvider((kind: page.searchKind, query: page.filters.searchQuery)).notifier).loadMore();
      } else {
        libraryProvider.loadMore();
      }
    }
  }

  /// Refreshes for a change to the filters, even during another refresh -
  /// see [RefreshAgain].
  final RefreshAgain _refreshAgain = RefreshAgain();

  /// A search typed live: the results already on screen stay until the new
  /// ones are in, with no pull indicator over them, and an answer a newer
  /// search has overtaken is dropped by the provider.
  Future<void> liveRefresh() async {
    await libraryProvider.initRefresh(parentIds: widget.parentId ?? [], live: true);
    if (!mounted || !scrollController.hasClients) return;
    scrollController.jumpTo(0);
  }

  /// A change to the filters. Answered from the library kept on the device
  /// (see [LibrarySearchNotifier.answersLocally]) the new posters are there
  /// at once, so the server is asked behind them without the pull indicator.
  /// So it is while a refresh still runs: the indicator is up already, and
  /// that one's answer is for the filters before.
  Future<void> refreshSearch() async {
    if (libraryProvider.answersLocally || (_refreshAgain.running && libraryProvider.wasInitialized)) {
      final refresh = libraryProvider.initRefresh(parentIds: widget.parentId ?? []);
      if (scrollController.hasClients) scrollController.jumpTo(0);
      await refresh;
      return;
    }
    await _refreshAgain.show(() => refreshKey.currentState, mounted: () => mounted);
    if (!mounted) return;
    scrollController.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final librarySearchResults = ref.watch(providerKey);
    final postersList = librarySearchResults.posters.hideEmptyChildren(librarySearchResults.filters.hideEmptyShows);
    final resultsState = contentStateOf(
      isEmpty: postersList.isEmpty,
      loading: librarySearchResults.loading || !librarySearchResults.initialized,
    );
    final libraryViewType = ref.watch(libraryViewTypeProvider);

    final floatingAppBar = AdaptiveLayout.layoutModeOf(context) != LayoutMode.single;

    // The field's own height with its icon, and the squares beside it match
    // it: at 55 the whole row read as chunky.
    final toolbarHeight = 48.0;

    ref.listen(
      providerKey,
      (previous, next) {
        if (previous?.shouldRefresh(next) == true) {
          if (libraryProvider.takeLiveRefresh()) {
            liveRefresh();
          } else {
            refreshSearch();
          }
        }
      },
    );

    // What a search here can be for: only the kinds whose row the page has.
    final searchQuery = librarySearchResults.filters.searchQuery;
    final SearchKindScope searchScope = (
      people: librarySearchResults.filters.types.included.isEmpty,
      studios: isEmptySearchScreen,
      labels: isEmptySearchScreen,
      discover: ref.watch(userProvider.select((user) => user?.seerrCredentials?.isConfigured ?? false)),
    );
    final searchKinds = searchKindsFor(searchScope);
    // A kind the page no longer has a row for - a type ticked since - is
    // everything again.
    if (!searchKinds.contains(librarySearchResults.searchKind)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) libraryProvider.setSearchKind(SearchKind.all);
      });
    }
    final searchKind = searchKinds.contains(librarySearchResults.searchKind) ? librarySearchResults.searchKind : SearchKind.all;
    final kindGrid = searchKind.ownGrid && (searchKind.showsWithoutQuery || searchQuery.trim().isNotEmpty);

    final adaptiveLayout = AdaptiveLayout.of(context);
    final isPhone = adaptiveLayout.viewSize == ViewSize.phone;

    final padding = MediaQuery.paddingOf(context);
    // The rows under the grid start where its posters do.
    final sectionPadding = EdgeInsets.only(left: padding.left, right: padding.right)
        .add(EdgeInsetsDirectional.only(start: adaptiveLayout.sideBarWidth))
        .add(const EdgeInsets.symmetric(horizontal: 16))
        .resolve(Directionality.of(context));

    // The letter strip: for a list long enough to need it, or one a letter
    // already narrows. Five shows under a strip of 27 letters was all strip.
    final inputDevice = AdaptiveLayout.inputDeviceOf(context);
    final showLetters =
        librarySearchResults.totalItemCount >= 30 || librarySearchResults.filters.nameStartsWith != null;
    final lettersRight = inputDevice == InputDevice.touch ? 18.0 : 8.0;
    // Where the strip stays up (everywhere but a phone, where it only shows
    // while the grid moves) the grid ends before it rather than under it.
    final lettersGutter = showLetters && !(isPhone && inputDevice == InputDevice.touch)
        ? lettersRight + AlphabetScrubber.stripWidth + 8
        : 0.0;

    // The mini player bar's share of the page's bottom padding (see
    // NavigationScaffold), which [BottomMenuBar] makes room for itself.
    final playerBarShare = ref.watch(mediaPlaybackProvider.select((value) => value.state)) ==
                VideoPlayerState.minimized &&
            !useFloatingVideoWindow(context, ref)
        ? floatingPlayerHeight(context) + 12
        : 0.0;

    List<ItemAction>? itemActions = librarySearchResults.folderOverwrite.included.firstOrNull?.generateActions(
      context,
      ref,
      exclude: {
        ItemActions.details,
        ItemActions.markPlayed,
        ItemActions.markUnplayed,
      },
      onItemUpdated: (item) {
        libraryProvider.updateParentItem(item);
      },
      onUserDataChanged: (userData) {
        libraryProvider.updateUserDataMain(userData);
      },
    );

    List<ItemAction> menuActions = [
      ItemActionButton(
        label: Text(context.localized.itemCount(librarySearchResults.totalItemCount)),
        icon: const Icon(IconsaxPlusBold.document_1),
      ),
      ItemActionButton(
        label: Text(context.localized.forceRefresh),
        action: () => refreshKey.currentState?.show(),
        icon: const Icon(IconsaxPlusLinear.refresh),
      ),
      ItemActionButton(
        label: Text(context.localized.filter(2)),
        action: () => showSavedFilters(context, uniqueKey),
        icon: const Icon(IconsaxPlusLinear.filter_edit),
      ),
      ItemActionButton(
        label: Text(context.localized.labelsMine),
        action: () => context.pushRoute(const LabelsRoute()),
        icon: const Icon(IconsaxPlusLinear.tag),
      ),
      if (ref.watch(userProvider.select((user) => user?.seerrCredentials?.isConfigured ?? false)))
        ItemActionButton(
          label: Text(context.localized.searchDiscover),
          action: () => context.pushRoute(SeerrSearchRoute(mode: SeerrSearchMode.search)),
          icon: const Icon(IconsaxPlusLinear.discover),
        ),
      ItemActionButton(
        label: Text(context.localized.selectViewType),
        icon: Icon(libraryViewType.icon),
        action: () {
          // By the menu's button with a pointer; the dialog (showTvDialog's,
          // which keeps a remote inside it) otherwise.
          showAnchoredDialog(
            context: context,
            // The look's dialog and rows: the current type in the look's
            // selected fill, the remote landing on it (a pointer does not
            // need the focus mark on top of the fill).
            builder: (context) => LookAlertDialog(
              title: Text(context.localized.selectViewType),
              contentPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              content: Consumer(
                builder: (context, ref, child) {
                  final currentType = ref.watch(libraryViewTypeProvider);
                  final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final e in LibraryViewTypes.values)
                        Padding(
                          padding: LookRowMetrics.inset,
                          child: LookButton(
                            role: LookRole.row,
                            selected: e == currentType,
                            autofocus: dPad && e == currentType,
                            height: null,
                            padding: LookRowMetrics.padding,
                            onTap: () {
                              pickLibraryViewType(ref, e);
                            },
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: LookRowMetrics.minHeight),
                              child: Row(
                                spacing: LookRowMetrics.gap,
                                children: [
                                  Icon(e.icon, size: LookRowMetrics.iconSize),
                                  Expanded(child: Text(e.label(context))),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
      // On a phone the toolbar has no room for SyncPlay and Cast beside the
      // field - four squares left it a third of the width - so they live in
      // this menu there, the way the phone's other tabs keep them in their
      // app bar.
      if (isPhone) ...[
        ItemActionDivider(),
        syncPlayMenuAction(context),
        castMenuAction(context, ref),
      ],
      if (itemActions?.isNotEmpty == true) ItemActionDivider(),
      ...?itemActions,
    ];

    void disableFilters(LibrarySearchNotifier libraryProvider) {
      libraryProvider.clearAllFilters();
      refreshKey.currentState?.show();
    }

    Future<void> playLibrary(bool shuffle) async {
      if (librarySearchResults.showGalleryButtons &&
          !librarySearchResults.showPlayButtons &&
          !librarySearchResults.showMusicButtons) {
        libraryProvider.viewGallery(context, ref, shuffle: shuffle);
        return;
      } else if (!librarySearchResults.showGalleryButtons &&
          librarySearchResults.showPlayButtons &&
          !librarySearchResults.showMusicButtons) {
        libraryProvider.playLibraryItems(context, ref, shuffle: shuffle);
        return;
      } else if (!librarySearchResults.showGalleryButtons &&
          !librarySearchResults.showPlayButtons &&
          librarySearchResults.showMusicButtons) {
        libraryProvider.playMusicItems(context, ref, shuffle: shuffle);
        return;
      }

      await showLibraryPlayOptions(
        context,
        context.localized.libraryShuffleAndPlayItems,
        playVideos: librarySearchResults.showPlayButtons
            ? () => libraryProvider.playLibraryItems(context, ref, shuffle: shuffle)
            : null,
        playMusic: librarySearchResults.showMusicButtons
            ? () => libraryProvider.playMusicItems(context, ref, shuffle: shuffle)
            : null,
        viewGallery: librarySearchResults.showGalleryButtons
            ? () => libraryProvider.viewGallery(context, ref, shuffle: shuffle)
            : null,
      );
    }

    // Play and shuffle only with something to play: on an empty list they
    // offered to play nothing.
    final canPlay = postersList.isNotEmpty;

    List<ItemAction> generateQuickActions(
      bool inlinedPlayButtons,
    ) {
      final isSelectMode = librarySearchResults.selecteMode;
      final selectedCount = librarySearchResults.selectedPosters.length;

      final playButton = ItemActionButton(
        action: () => playLibrary(false),
        label: Text(context.localized.libraryPlayItems),
        icon: const ChudderPlayIcon(),
      );
      final shuffleButton = ItemActionButton(
        action: () => playLibrary(true),
        label: Text(context.localized.libraryShuffleAndPlayItems),
        icon: const Icon(IconsaxPlusBold.shuffle),
      );

      final hasSelection = librarySearchResults.selectedPosters.isNotEmpty;

      final selectedPostersId = librarySearchResults.selectedPosters.map((e) => e.id).toList();

      if (isSelectMode) {
        return [
          if (inlinedPlayButtons && canPlay) playButton,
          if (canPlay) shuffleButton,
          if (librarySearchResults.showOpenMultiple)
            ItemActionButton(
              action: () {
                LibrarySearchRoute(
                  parentId: selectedPostersId,
                  key: Key(selectedPostersId.join(',')),
                ).push(context);
              },
              label: Text(context.localized.openSelected),
              icon: const Icon(IconsaxPlusLinear.folder_open),
            ),
          ItemActionDivider(),
          ItemActionButton(
            action: () {
              libraryProvider.toggleSelectMode();
            },
            label: Text(context.localized.stopSelection(selectedCount)),
            icon: selectedCount != 0
                ? Badge(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    label: Text(
                      selectedCount.toString(),
                      style: Theme.of(context)
                          .textTheme
                          .labelMedium
                          ?.copyWith(color: Theme.of(context).colorScheme.onPrimary),
                    ),
                    child: const Icon(IconsaxPlusLinear.category_2),
                  )
                : const Icon(IconsaxPlusLinear.category_2),
          ),
          ItemActionDivider(),
          ItemActionButton(
            action: () => libraryProvider.selectAll(true),
            label: Text(librarySearchResults.hasMoreToLoad
                ? context.localized.selectAllLoaded
                : context.localized.selectAll),
            icon: const Icon(IconsaxPlusLinear.tick_square),
          ),
          ItemActionButton(
            action: () => libraryProvider.selectAll(false),
            label: Text(context.localized.clearSelection),
            icon: const Icon(IconsaxPlusLinear.minus_square),
          ),
          ItemActionDivider(),
          ItemActionButton(
            action: hasSelection
                ? () async {
                    await libraryProvider.setSelectedAsFavorite(true);
                    if (context.mounted) context.refreshData();
                  }
                : null,
            label: Text(context.localized.addAsFavorite),
            icon: const Icon(IconsaxPlusLinear.heart_add),
          ),
          ItemActionButton(
            action: hasSelection
                ? () async {
                    await libraryProvider.setSelectedAsFavorite(false);
                    if (context.mounted) context.refreshData();
                  }
                : null,
            label: Text(context.localized.removeAsFavorite),
            icon: const Icon(IconsaxPlusLinear.heart_remove),
          ),
          ItemActionButton(
            action: hasSelection
                ? () async {
                    await libraryProvider.setSelectedAsWatched(true);
                    if (context.mounted) context.refreshData();
                  }
                : null,
            label: Text(context.localized.markAsWatched),
            icon: const Icon(IconsaxPlusLinear.eye),
          ),
          ItemActionButton(
            action: hasSelection
                ? () async {
                    await libraryProvider.setSelectedAsWatched(false);
                    if (context.mounted) context.refreshData();
                  }
                : null,
            label: Text(context.localized.markAsUnwatched),
            icon: const Icon(IconsaxPlusLinear.eye_slash),
          ),
          ItemActionButton(
            action: hasSelection
                ? () => showLabelPickerFor(
                      context,
                      // Of the episodes of a show, the show once.
                      {
                        for (final target in librarySearchResults.selectedPosters.map(LabelTarget.of).nonNulls)
                          target.id: target,
                      }.values.toList(),
                    )
                : null,
            label: Text(context.localized.labelsTitle),
            icon: const Icon(IconsaxPlusLinear.tag),
          ),
          if (librarySearchResults.folderOverwrite.included.firstOrNull is BoxSetModel && canManageCollections(ref))
            ItemActionButton(
                action: hasSelection
                    ? () => afterRemoval(context, libraryProvider.removeSelectedFromCollection())
                    : null,
                label: Text(context.localized.removeFromCollection),
                icon: Container(
                  decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.onPrimary, borderRadius: BorderRadius.circular(6)),
                  child: const Padding(
                    padding: EdgeInsets.all(3.0),
                    child: Icon(IconsaxPlusLinear.save_remove, size: 20),
                  ),
                )),
          if (librarySearchResults.folderOverwrite.included.firstOrNull is PlaylistModel)
            ItemActionButton(
              action: hasSelection
                  ? () => afterRemoval(context, libraryProvider.removeSelectedFromPlaylist())
                  : null,
              label: Text(context.localized.removeFromPlaylist),
              icon: const Icon(IconsaxPlusLinear.save_remove),
            ),
          if (canManageCollections(ref))
            ItemActionButton(
              action: hasSelection
                  ? () async {
                      await addItemToCollection(context, librarySearchResults.selectedPosters);
                      if (context.mounted) context.refreshData();
                    }
                  : null,
              label: Text(context.localized.addToCollection),
              icon: const Icon(
                IconsaxPlusLinear.save_add,
                size: 20,
              ),
            ),
          ItemActionButton(
            action: hasSelection
                ? () async {
                    await addItemToPlaylist(context, librarySearchResults.selectedPosters);
                    if (context.mounted) context.refreshData();
                  }
                : null,
            label: Text(context.localized.addToPlaylist),
            icon: const Icon(IconsaxPlusLinear.save_add),
          ),
        ];
      } else {
        return [
          if (inlinedPlayButtons && canPlay) playButton,
          if (canPlay) ...[shuffleButton, ItemActionDivider()],
          ItemActionButton(
            action: () {
              libraryProvider.toggleSelectMode();
            },
            label: Text(context.localized.select),
            icon: const Icon(IconsaxPlusLinear.category_2),
          ),
          ItemActionDivider(),
          ItemActionButton(
            action: () async {
              final newOptions = await openSortByDialogue(
                context,
                libraryProvider: libraryProvider,
                uniqueKey: uniqueKey,
                options: (librarySearchResults.filters.sortingOption, librarySearchResults.filters.sortOrder),
              );
              if (newOptions != null) {
                if (newOptions.$1 != null) {
                  libraryProvider.setSortBy(newOptions.$1!);
                }
                if (newOptions.$2 != null) {
                  libraryProvider.setSortOrder(newOptions.$2!);
                }
              }
            },
            label: Text(context.localized.sortBy),
            icon: const Icon(IconsaxPlusLinear.sort),
            kind: _QuickAction.sort,
          ),
          if (librarySearchResults.hasActiveFilters) ...{
            ItemActionButton(
              action: () {
                disableFilters(libraryProvider);
              },
              label: Text(context.localized.disableFilters),
              icon: const Icon(IconsaxPlusLinear.filter_remove),
            ),
          },
          if (librarySearchResults.activePosters.isNotEmpty)
            ItemActionButton(
              action: () {
                return libraryProvider.openRandom(context);
              },
              label: Text(context.localized.selectRandom),
              icon: const Icon(
                IconsaxPlusBold.slider_vertical,
              ),
            ),
        ];
      }
    }

    LibraryFilterModel? incomingFilter() {
      // Opened from the side bar: the saved filter whole. The route carries
      // only part of one - no language, no grouping. The letter is no part of
      // a saved filter.
      final saved = ref.read(userLibraryFilters).openedBy(widget.parentId ?? const []);
      if (saved != null) return saved.filter.copyWith(nameStartsWith: null, isDefault: false);
      if (widget.favourites != null ||
          widget.sortOrder != null ||
          widget.sortingOptions != null ||
          widget.types != null ||
          widget.genres != null ||
          widget.itemFilters != null ||
          widget.studios != null ||
          widget.years != null ||
          widget.tags != null ||
          widget.recursive != null ||
          widget.query != null) {
        final defaultFilter = const LibraryFilterModel();

        return defaultFilter.copyWith(
          searchQuery: widget.query ?? "",
          favourites: widget.favourites,
          sortOrder: widget.sortOrder ?? defaultFilter.sortOrder,
          sortingOption: widget.sortingOptions ?? defaultFilter.sortingOption,
          types: widget.types ?? {},
          genres: widget.genres ?? {},
          itemFilters: widget.itemFilters ?? {},
          studios: widget.studios ?? {},
          years: widget.years ?? {},
          tags: widget.tags ?? {},
          recursive: widget.recursive,
          isDefault: widget.isDefault ?? false,
        );
      } else {
        return null;
      }
    }

    return AdjustedMediaQuery(
      padding: (padding) => padding.copyWith(top: padding.top + adaptiveLayout.topBarHeight),
      viewPadding: (viewPadding) => viewPadding.copyWith(top: viewPadding.top + adaptiveLayout.topBarHeight),
      child: PopScope(
        key: uniqueKey,
        // Picking titles for something, the selection is the page: back leaves.
        canPop: !librarySearchResults.selecteMode || widget.pickFor != null,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          if (librarySearchResults.selecteMode) {
            libraryProvider.toggleSelectMode();
          }
        },
        child: NestedScaffold(
          // A handful is enough to pick one from. Handing over every poster
          // meant a list of thousands built, compared and shuffled on each
          // rebuild - three times per page that arrived - to choose one.
          background: BackgroundImage(images: postersList.take(24).map((e) => e.images).nonNulls.toList()),
          // The same traversal Home's pages get, so a remote can go up from
          // the grid to the search row and across to the bar.
          body: FocusTraversalGroup(
            policy: GlobalFallbackTraversalPolicy(),
            child: Scaffold(
              extendBody: true,
              backgroundColor: Colors.transparent,
              extendBodyBehindAppBar: true,
              bottomNavigationBar: widget.pickFor != null
                  ? TitlePickBar(
                      goal: widget.pickFor!,
                      selected: librarySearchResults.selectedPosters,
                      onClear: () => libraryProvider.selectAll(false),
                    )
                  : AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad
                  ? HideOnScroll(
                      controller: scrollController,
                      visibleBuilder: (visible) => AdjustedMediaQuery(
                        // Above the phone's bottom bar, not under it: the
                        // bar's height is in the page's padding, which the
                        // menu bar does not read. Less the mini player's
                        // share, which the menu bar adds itself.
                        viewPadding: (viewPadding) => viewPadding.copyWith(
                          bottom: math.max(0.0, padding.bottom - playerBarShare),
                        ),
                        child: BottomMenuBar(
                          actions: generateQuickActions(false),
                          combined: true,
                          extended: visible,
                          sticky: librarySearchResults.selecteMode,
                          fabAction: !canPlay
                              ? null
                              : FloatingActionButton(
                                  onPressed: () => playLibrary(false),
                                  tooltip: context.localized.libraryPlayItems,
                                  // Round in the bar's 48px square, with the look's
                                  // ring when focused: it had no mark at all.
                                  shape: lookFabShape(context, radius: 24),
                                  child: const ChudderPlayIcon(),
                                ),
                        ),
                      ),
                    )
                  : null,
              body: Stack(
                fit: StackFit.expand,
                children: [
                  PinchPosterZoom(
                    // The library's grid has a size of its own to scale.
                    scaleDifference: (difference) =>
                        ref.read(clientSettingsProvider.notifier).addGridPosterSize(difference),
                    child: FladderScrollbar(
                      visible: AdaptiveLayout.inputDeviceOf(context) != InputDevice.pointer,
                      controller: scrollController,
                      child: PullToRefresh(
                        refreshKey: refreshKey,
                        autoFocus: false,
                        contextRefresh: false,
                        onRefresh: () => _refreshAgain.run(() async {
                          final filter = incomingFilter();
                          if (libraryProvider.mounted) {
                            return libraryProvider.initRefresh(
                              parentIds: widget.parentId ?? [],
                              filters: filter,
                            );
                          }
                        }),
                        refreshOnStart: false,
                        liveUpdates: LiveLibraryUpdates(
                          applyNow: (change) {
                            if (libraryProvider.mounted) libraryProvider.removeFromPosters(change.removed);
                          },
                          affects: (change) => libraryProvider.mounted && libraryProvider.libraryChangeAffects(change),
                          refresh: (_) async {
                            if (libraryProvider.mounted) await libraryProvider.refreshInPlace();
                          },
                        ),
                        child: (context) {
                          return CustomScrollView(
                            scrollCacheExtent: posterCacheExtent(ref),
                            controller: scrollController,
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              PinnedHeaderSliver(
                                child: HideOnScroll(
                                  controller: scrollController,
                                  visibleBuilder: (visible) => AnimatedSlide(
                                    duration: const Duration(milliseconds: 250),
                                    offset: visible || floatingAppBar ? Offset.zero : const Offset(0, -1),
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        // Only the light fade at the very top
                                        // (see [ChromeVeil.top]): the field,
                                        // the chips and the buttons carry their
                                        // own panes, and the posters show
                                        // between them. An opaque fade - with
                                        // the page's blurred art in it - ran
                                        // down past a phone's taller bar and
                                        // read as a slab over the grid.
                                        const Positioned(top: 0, left: 0, right: 0, child: ChromeVeil.top()),
                                        ChromeOverArt(
                                          child: LibraryAppBar(
                                            toolbarHeight: toolbarHeight,
                                            menuActions: menuActions,
                                            librarySearchResults: librarySearchResults,
                                            quickActions: generateQuickActions(true),
                                            isEmptySearchScreen: isEmptySearchScreen,
                                            searchScope: searchScope,
                                            // On the Search tab from the start; in a
                                            // library once something is searched.
                                            searchKinds: isEmptySearchScreen || searchQuery.trim().isNotEmpty
                                                ? searchKinds
                                                : const [],
                                            fieldFocus: _fieldFocus,
                                            onKeyboardUpToPage: _focusFirstResult,
                                            refreshKey: refreshKey,
                                            uniqueKey: uniqueKey,
                                            libraryProvider: libraryProvider,
                                            scrollController: scrollController,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (AdaptiveLayout.of(context).isDesktop)
                                const SliverToBoxAdapter(
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      PosterSizeWidget(grid: true),
                                    ],
                                  ),
                                ),
                              // Without its semantics a Focus has no render
                              // object of its own, so it can stand round slivers.
                              Focus(
                                focusNode: _resultsFocus,
                                includeSemantics: false,
                                child: SliverMainAxisGroup(
                                  slivers: [
                                    // A search for one kind: that kind's grid
                                    // is the page's results, and no titles
                                    // were asked for.
                                    if (kindGrid)
                                      SliverPadding(
                                        padding: sectionPadding.copyWith(
                                          right: sectionPadding.right + lettersGutter,
                                          top: 8,
                                        ),
                                        sliver: SliverSearchKindGrid(
                                          search: (kind: searchKind, query: searchQuery),
                                        ),
                                      ),
                                    // Labels called what is typed, above the
                                    // titles; with nothing typed on the Search
                                    // tab, all of them.
                                    if (searchKind == SearchKind.all && isEmptySearchScreen && widget.pickFor == null)
                                      SliverToBoxAdapter(
                                        child: SearchLabelChips(query: searchQuery, padding: sectionPadding),
                                      ),
                                    if (!kindGrid && postersList.isNotEmpty)
                                      SliverPadding(
                                        padding: EdgeInsets.only(
                                          left: padding.left,
                                          right: padding.right,
                                        ).add(
                                          EdgeInsetsDirectional.only(
                                              start: adaptiveLayout.sideBarWidth, end: lettersGutter),
                                        ),
                                        sliver: LibraryViews(
                                          key: uniqueKey,
                                          items: postersList,
                                          groupByType: librarySearchResults.filters.groupBy,
                                        ),
                                      ),
                                    // Not before the first page is in: "no items"
                                    // flashed up for the moment before the page
                                    // had even asked for any.
                                    if (!kindGrid && resultsState == ContentState.empty)
                                      SliverToBoxAdapter(
                                        // Offline only the downloads can be searched,
                                        // and "no items" alone read as the library
                                        // being gone.
                                        child: ref.watch(offlineStateProvider)
                                            ? OfflineEmptyState(
                                                title: context.localized.offlineSearchTitle,
                                                body: context.localized.offlineSearchBody,
                                              )
                                            // What was searched for, and the way
                                            // out of the filters when they are on.
                                            : Padding(
                                                padding: const EdgeInsets.only(top: 24)
                                                    .add(EdgeInsetsDirectional.only(start: adaptiveLayout.sideBarWidth)),
                                                child: librarySearchResults.filters.searchQuery.trim().isEmpty &&
                                                        !librarySearchResults.hasActiveFilters
                                                    ? EmptyState(
                                                        icon: IconsaxPlusLinear.folder_2,
                                                        title: context.localized.noItemsToShow,
                                                      )
                                                    : noResultsState(
                                                        context,
                                                        query: librarySearchResults.filters.searchQuery,
                                                        onClearFilters: librarySearchResults.hasActiveFilters
                                                            ? () => disableFilters(libraryProvider)
                                                            : null,
                                                      ),
                                              ),
                                      ),
                                    // Under the titles, everything else the
                                    // search turns up, a row each and only
                                    // with something in it: the people
                                    // (and on the Search tab the studios),
                                    // which the server keeps out of the
                                    // libraries and so out of the grid;
                                    // for a search nothing matches, the
                                    // titles it may have meant; and last
                                    // what Seerr can find that the server
                                    // has not got. Only searching for
                                    // everything: a search for one kind
                                    // is that kind alone.
                                    if (searchKind == SearchKind.all &&
                                        (isEmptySearchScreen || librarySearchResults.filters.types.included.isEmpty))
                                      SliverToBoxAdapter(
                                        child: _SearchExtrasRows(
                                          query: librarySearchResults.filters.searchQuery,
                                          studios: isEmptySearchScreen,
                                          people: librarySearchResults.filters.types.included.isEmpty,
                                          contentPadding: sectionPadding,
                                        ),
                                      ),
                                    if (searchKind.showsTitles)
                                      SliverToBoxAdapter(
                                        child: _CloseMatches(
                                          query: librarySearchResults.filters.searchQuery,
                                          active: resultsState == ContentState.empty,
                                          contentPadding: sectionPadding,
                                        ),
                                      ),
                                    if (searchKind == SearchKind.all)
                                      SliverToBoxAdapter(
                                        child: _DiscoverResults(
                                          query: librarySearchResults.filters.searchQuery,
                                          contentPadding: sectionPadding,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              // The window's height read down here, not in this
                              // builder: that rebuilt the whole grid on every
                              // step of a window resize.
                              MediaSizeSelect<double>(
                                select: (size) => size.height * 0.20,
                                builder: (context, gap) =>
                                    SliverPadding(padding: EdgeInsets.only(bottom: gap + padding.bottom)),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  // The letter strip down the right edge, clear of the filter
                  // row above and the bottom bar below. It reads the same
                  // scroll controller as the grid, so on a phone it can show
                  // itself only while the grid is moving.
                  if (showLetters)
                  Positioned(
                    top: padding.top + toolbarHeight + 110,
                    bottom: padding.bottom +
                        (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad ? 24 : 96),
                    right: lettersRight,
                    child: AlphabetScrubber(
                      selected: librarySearchResults.filters.nameStartsWith,
                      counts: libraryProvider.letterCounts(AlphabetScrubber.letters),
                      scrollController: scrollController,
                      onSelected: (letter) {
                        libraryProvider.setNameStartsWith(letter);
                      },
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
}

class LibraryAppBar extends ConsumerStatefulWidget {
  final double toolbarHeight;
  final List<ItemAction> menuActions;
  final LibrarySearchModel librarySearchResults;
  final List<ItemAction> quickActions;
  final bool isEmptySearchScreen;

  /// The rows the page has under its titles (see [SearchKindScope]).
  final SearchKindScope searchScope;

  /// What a search here can be for, for the filter row's chip; none for no
  /// chip.
  final List<SearchKind> searchKinds;

  /// Fires to give the search field the selection. See [OutlinedTextField.focusTrigger].
  final Listenable? fieldFocus;

  /// See [SuggestionSearchBar.onKeyboardUpToPage].
  final bool Function()? onKeyboardUpToPage;
  final GlobalKey<RefreshIndicatorState> refreshKey;
  final Key uniqueKey;
  final LibrarySearchNotifier libraryProvider;
  final ScrollController scrollController;

  const LibraryAppBar({
    required this.toolbarHeight,
    required this.menuActions,
    required this.librarySearchResults,
    this.quickActions = const [],
    required this.isEmptySearchScreen,
    this.searchScope = (people: false, studios: false, labels: false, discover: false),
    this.searchKinds = const [],
    this.fieldFocus,
    this.onKeyboardUpToPage,
    required this.refreshKey,
    required this.uniqueKey,
    required this.libraryProvider,
    required this.scrollController,
    super.key,
  });

  @override
  ConsumerState<LibraryAppBar> createState() => _LibraryAppBarState();
}

class _LibraryAppBarState extends ConsumerState<LibraryAppBar> {
  /// Set while the search field has focus. Typing is the one time the row's
  /// other buttons are worth less than the space they take.
  bool _searching = false;

  @override
  Widget build(BuildContext context) {
    // Whether the window is narrow, and not its width: read here as a width,
    // the whole bar was built again on every step of a window resize while
    // a search was being typed.
    return MediaSizeSelect<bool>(
      select: (size) => size.width < 700,
      builder: _buildBar,
    );
  }

  Widget _buildBar(BuildContext context, bool narrow) {
    // Typing in a narrow row: the field needs the width more than its
    // neighbours do, and they are all one tap away again once it is done.
    final hideExtras = _searching && narrow;
    // SyncPlay and Cast are in the menu on a phone - see the screen's
    // menuActions - where the field had a third of the row left to it.
    final cornerPairInRow = AdaptiveLayout.viewSizeOf(context) != ViewSize.phone;
    return Padding(
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top,
        left: AdaptiveLayout.adaptivePadding(context).left,
        bottom: 16,
      ),
      child: Column(
        children: [
          IntrinsicHeight(
            child: Padding(
              padding: EdgeInsets.only(
                right: AdaptiveLayout.adaptivePadding(context).right,
              ),
              child: Row(
                // Apart, each in its own shape: the field is drawn the way
                // every field is, and the buttons the way the look draws a
                // tonal icon button. Welded into one strip, the strip's
                // corners were its own and matched neither.
                spacing: 8,
                children: [
                  // Nothing to go back to on Search's own page - a tab, now -
                  // and an empty square where the arrow would be looks broken.
                  if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad)
                    if (context.router.backButton() case final backButton?)
                      SizedBox.square(
                        dimension: widget.toolbarHeight,
                        child: _ToolbarCell(
                          child: Container(
                            decoration: BoxDecoration(
                              color: chromeOverArtFill(context),
                            ),
                            child: backButton,
                          ),
                        ),
                      ),
                  Expanded(
                    // The field is the one thing in the row that must outlive
                    // the others coming and going: the back arrow before it
                    // shows only while there is a page to go back to, and the
                    // buttons after it step aside while typing. Unkeyed, any
                    // change to those built a new field - one that ran its
                    // first-build focus again, so the keyboard came up on the
                    // way back to the search - and dropped its suggestions.
                    key: const ValueKey('library-search-field'),
                    child: Focus(
                      // Fires for the field inside too, so this is "the search
                      // field has focus" rather than "this Focus node does".
                      // A listener only, never a stop: with a node of its own
                      // in the running, a pad's press up from the chips could
                      // land on it - the same rectangle as the field, and
                      // nothing to show for it.
                      canRequestFocus: false,
                      skipTraversal: true,
                      onFocusChange: (value) {
                        if (_searching != value) setState(() => _searching = value);
                      },
                      // The field draws its own box, the way every field does,
                      // in the pane chrome over artwork wears: its usual box
                      // is see-through, and the titles of posters scrolled up
                      // under it read through its words. A soft shade round
                      // it instead darkened the whole bar on a phone.
                      child: SuggestionSearchBar(
                        fillColor: chromeOverArtFill(context),
                        autoFocus: widget.isEmptySearchScreen,
                        focusTrigger: widget.fieldFocus,
                        onKeyboardUpToPage: widget.onKeyboardUpToPage,
                        scope: widget.searchScope,
                        key: widget.uniqueKey,
                        title: widget.librarySearchResults.searchBarTitle(context),
                        onSubmited: (value) async {
                          if (widget.libraryProvider.submitSearch(value)) {
                            widget.refreshKey.currentState?.show();
                          }
                        },
                      ),
                    ),
                  ),
                  if (!hideExtras)
                    SizedBox.square(
                      dimension: widget.toolbarHeight,
                      child: _ToolbarCell(
                        child: Container(
                          decoration: BoxDecoration(
                            color: chromeOverArtFill(context),
                          ),
                          // The look's menu button, bare in the cell like the
                          // others: a menu under it with a mouse, the app's
                          // sheet with a finger or a remote.
                          child: LookMenuButton(
                            role: LookRole.plain,
                            size: widget.toolbarHeight,
                            tooltip: widget.librarySearchResults.folderOverwrite.included.firstOrNull?.type
                                    .label(context.localized) ??
                                context.localized.library(1),
                            items: (_) => widget.menuActions.toList(),
                            content: widget.librarySearchResults.folderOverwrite.included.firstOrNull?.userData
                                        .isFavourite ==
                                    true
                                ? Theme.of(context).colorScheme.primary
                                : null,
                            icon: Icon(
                              widget.librarySearchResults.folderOverwrite.included.firstOrNull?.type.icon ??
                                  IconsaxPlusLinear.document,
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Last cells before the profile, the same square the rest of
                  // this row uses. The sticky corner pair is for the overview
                  // screens; here it would land on top of this row.
                  if (!hideExtras) ...[
                    if (cornerPairInRow) ...[
                      SizedBox.square(
                        dimension: widget.toolbarHeight,
                        child: _ToolbarCell(
                          child: Container(
                            decoration: BoxDecoration(
                              color: chromeOverArtFill(context),
                            ),
                            child: const SyncPlayButton(),
                          ),
                        ),
                      ),
                      // No casting from a television: no square for it.
                      if (!ref.watch(argumentsStateProvider.select((value) => value.leanBackMode)))
                        SizedBox.square(
                          dimension: widget.toolbarHeight,
                          child: _ToolbarCell(
                            child: Container(
                              decoration: BoxDecoration(
                                color: chromeOverArtFill(context),
                              ),
                              child: const CastButton(),
                            ),
                          ),
                        ),
                    ],
                    // Only where no side bar carries it: on a tablet the
                    // avatar showed twice, in the rail and here.
                    if (AdaptiveLayout.of(context).sideBarWidth == 0)
                      SizedBox.square(
                        dimension: widget.toolbarHeight,
                        child: const _ToolbarCell(
                          child: SettingsUserIcon(),
                        ),
                      ),
                  ],
                ].withPositionProvider(),
              ),
            ),
          ),
          Row(
            spacing: 6,
            children: [
              if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad)
                ScrollStatePosition(
                  controller: widget.scrollController,
                  positionBuilder: (state) => AnimatedFadeSize(
                    child: state != ScrollState.top
                        // A chip's height, in line with the chips: at a
                        // button's it stood taller than the row and crowded
                        // the sort chip beside it.
                        ? LookIconButton(
                            role: LookRole.primary,
                            size: lookChipHeight,
                            iconSize: 16,
                            tooltip: context.localized.scrollToTop,
                            onTap: () => widget.scrollController.animateTo(0,
                                duration: const Duration(milliseconds: 500), curve: Curves.easeInOutCubic),
                            icon: const Icon(
                              IconsaxPlusLinear.arrow_up,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              Flexible(
                // The row's own sideways scroll stays its own. Bubbling up, it
                // reached the page's scroll bar as though the grid had moved,
                // and on a grid too short to scroll that bar had no extent to
                // divide by: a remote walking along the chips crashed it.
                child: NotificationListener<ScrollNotification>(
                  onNotification: (notification) => notification.metrics.axis == Axis.horizontal,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 8).add(EdgeInsets.only(
                      right: AdaptiveLayout.adaptivePadding(context).right,
                    )),
                    scrollDirection: Axis.horizontal,
                    child: LibraryFilterChips(
                      key: widget.uniqueKey,
                      searchKinds: widget.searchKinds,
                    ),
                  ),
                ),
              ),
            ],
          ),
          // A remote's way to the page's actions, which a pointer finds in
          // the bar at the bottom: named chips rather than bare icons, so
          // each says what it does from across the room, play first in the
          // look's main colour.
          if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad)
            Container(
              alignment: AlignmentDirectional.centerStart,
              padding: EdgeInsets.only(
                right: AdaptiveLayout.adaptivePadding(context).right,
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  // Sort is already the first of the filter chips above;
                  // twice in two rows read as a mistake. The actions are the
                  // look's buttons, not its chips, so the row of things that
                  // do something stands apart from the row that filters.
                  for (final (index, action) in widget.quickActions
                      .whereType<ItemActionButton>()
                      .where((action) => action.kind != _QuickAction.sort)
                      .indexed)
                    LookButton(
                      role: index == 0 ? LookRole.primary : LookRole.secondary,
                      height: lookChipHeight,
                      padding: lookChipPadding,
                      onTap: action.action == null ? null : () => action.action!(),
                      child: lookChipContent(
                        context,
                        icon: action.icon,
                        label: action.label ?? const SizedBox.shrink(),
                      ),
                    ),
                ],
              ),
            )
        ],
      ),
    );
  }
}

/// A search's row that stays as it is until the next search's answer is in,
/// rather than gone for the moment between them, and goes with the search
/// ([active] false). Only this row is built again as its answer comes: the
/// grid above it is not.
class _HeldAnswer<T> extends ConsumerStatefulWidget {
  const _HeldAnswer({required this.answer, required this.active, required this.builder});

  final ProviderListenable<AsyncValue<T>> answer;
  final bool active;
  final Widget Function(BuildContext context, T value) builder;

  @override
  ConsumerState<_HeldAnswer<T>> createState() => _HeldAnswerState<T>();
}

class _HeldAnswerState<T> extends ConsumerState<_HeldAnswer<T>> {
  T? _held;

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      _held = null;
      return const SizedBox.shrink();
    }
    final now = ref.watch(widget.answer).value;
    if (now != null) _held = now;
    final held = _held;
    return held == null ? const SizedBox.shrink() : widget.builder(context, held);
  }
}

/// The people a search matches - actors, directors, anyone credited - and on
/// the Search tab the studios, a row each; nothing at all for a half with
/// nothing in it. A person opens their page, as from a film's cast.
class _SearchExtrasRows extends StatelessWidget {
  const _SearchExtrasRows({
    required this.query,
    required this.people,
    required this.studios,
    required this.contentPadding,
  });

  final String query;
  final bool people;
  final bool studios;
  final EdgeInsets contentPadding;

  @override
  Widget build(BuildContext context) {
    return _HeldAnswer<SearchExtras>(
      answer: searchExtrasProvider((query: query, studios: studios)),
      active: query.trim().isNotEmpty,
      builder: (context, extras) {
        final shownPeople = people ? extras.people : const <Person>[];
        final shownStudios = studios ? extras.studios : const <ItemBaseModel>[];
        if (shownPeople.isEmpty && shownStudios.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (shownPeople.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: PeopleRow(
                  key: const Key('search-people'),
                  people: shownPeople,
                  label: context.localized.searchPeople,
                  contentPadding: contentPadding,
                ),
              ),
            if (shownStudios.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                // A studio seldom has a picture: a row of names, each opening
                // the studio's page.
                child: HorizontalList<ItemBaseModel>(
                  label: context.localized.studio(shownStudios.length),
                  height: 56,
                  contentPadding: contentPadding,
                  items: shownStudios,
                  itemBuilder: (context, index) {
                    final studio = shownStudios[index];
                    return Center(
                      child: LookButton(
                        role: LookRole.chip,
                        onTap: () => studio.navigateTo(context),
                        child: Text(studio.name),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

/// For a search that found no titles: the titles it may have meant, spelled
/// another way (see [searchCloseMatchesProvider]). Nothing while the grid has
/// titles, and nothing asked for then.
class _CloseMatches extends StatelessWidget {
  const _CloseMatches({required this.query, required this.active, required this.contentPadding});

  final String query;
  final bool active;
  final EdgeInsets contentPadding;

  @override
  Widget build(BuildContext context) {
    return _HeldAnswer<List<ItemBaseModel>>(
      answer: searchCloseMatchesProvider(query),
      active: active && query.trim().isNotEmpty,
      builder: (context, items) {
        if (items.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 24),
          child: PosterRow(
            key: const Key('search-close-matches'),
            label: context.localized.searchCloseMatches,
            posters: items,
            contentPadding: contentPadding,
          ),
        );
      },
    );
  }
}

/// The tail of a search: what Seerr can find that the server has not got,
/// each opening its Discover page.
///
/// Draws nothing at all - no heading, no gap - when there is nothing to say,
/// which is every search on a setup without Seerr.
class _DiscoverResults extends StatelessWidget {
  const _DiscoverResults({required this.query, required this.contentPadding});

  final String query;
  final EdgeInsets contentPadding;

  @override
  Widget build(BuildContext context) {
    return _HeldAnswer<List<SeerrDashboardPosterModel>>(
      answer: discoverSearchProvider(query),
      active: query.trim().isNotEmpty,
      builder: (context, posters) {
        if (posters.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 24),
          child: SeerrPosterRow(
            key: const Key('search-discover'),
            posters: posters,
            label: context.localized.discover,
            contentPadding: contentPadding,
          ),
        );
      },
    );
  }
}

/// A button cell in the library toolbar, in the look's button corners with
/// glass's hairline over it - the same shape as the app bar's other tonal
/// icon buttons.
class _ToolbarCell extends StatelessWidget {
  const _ToolbarCell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final radius = look.radiusFor(LookRole.secondary);
    return ClipRRect(
      borderRadius: radius,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: look.secondaryBorder == null ? null : Border.all(color: look.secondaryBorder!),
        ),
        child: child,
      ),
    );
  }
}

/// The library's own quick actions, told apart where one is shown elsewhere.
enum _QuickAction { sort }
