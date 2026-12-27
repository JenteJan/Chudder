import 'dart:async';
import 'dart:developer';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:auto_route/auto_route.dart';
import 'package:chopper/chopper.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/items/folder_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/photo_queue_source.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/boxset_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/library_search/library_sort.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/language_index_provider.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/library_filter_lists.dart';
import 'package:chudder/providers/library_filters_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_entry.dart';
import 'package:chudder/providers/library_cache/library_query.dart';
import 'package:chudder/providers/library_cache/local_pages.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/util/search_relevance.dart';
import 'package:chudder/util/sorted_pages_merge.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:chudder/util/action_site.dart';
final librarySearchProvider =
    StateNotifierProvider.family.autoDispose<LibrarySearchNotifier, LibrarySearchModel, Key>((ref, id) {
  return LibrarySearchNotifier(ref);
});

/// The paging key a Random library pages under: one shuffled list, however
/// many libraries or folders it was made from.
const _randomPagingKey = '__random__';
const _herePagingKey = '__languages__';

/// How many titles of a library Play and shuffle wait for.
const _libraryPlayFirst = 20;
const _libraryMusicInitialQueueLimit = 5;
const _libraryMusicRefillLimit = 100;
const _libraryPhotoFetchLimit = 100;

class LibrarySearchNotifier extends StateNotifier<LibrarySearchModel> {
  LibrarySearchNotifier(this.ref) : super(const LibrarySearchModel()) {
    // Watched somewhere else, or watched from here and the player closed: the
    // grid marks the poster without asking the server for the page again.
    // See [userDataUpdatesProvider].
    ref.listen(userDataUpdatesProvider, (previous, next) {
      if (next == null) return;
      final onScreen = <String, UserData?>{};
      for (final poster in state.posters) {
        final data = next[poster.id];
        if (data != null) onScreen[poster.id] = data;
      }
      if (onScreen.isNotEmpty) updateMultiUserData(onScreen);
    });
  }

  final Ref ref;

  /// Left unset this used to be 500, and the server had to serialise all of
  /// them before the first poster could draw. 0 is no paging: the whole
  /// library in one go.
  int get pageSize => ref.read(clientSettingsProvider).libraryPageSize ?? 100;

  /// How long typing has to pause before the results follow it.
  static const Duration liveSearchDelay = Duration(milliseconds: 250);

  /// The first page of a search typed live: a screen of posters, not the
  /// whole page size, as another letter may follow in a moment. Scrolling
  /// loads the rest a page at a time, as always.
  static const int livePageSize = 48;

  Timer? _liveSearch;

  /// Set when [searchAsTyped] changed the search: the page's refresh for it
  /// is a live one (see [takeLiveRefresh]).
  bool _liveRefreshPending = false;

  /// Whether the search changed by typing, live - for the page, which
  /// refreshes for every change to the filters: a live one quietly and in a
  /// small first page, not with the pull indicator. Asked once per change.
  bool takeLiveRefresh() {
    final live = _liveRefreshPending;
    _liveRefreshPending = false;
    return live;
  }

  /// The first page's size for a live search.
  int get _livePageSize => pageSize > 0 ? math.min(pageSize, livePageSize) : pageSize;

  /// Follows a search field as it is typed into - on every platform, with
  /// any keyboard - once typing pauses for [liveSearchDelay].
  ///
  /// The search already shown, once trimmed, asks nothing. A field emptied by
  /// typing goes back to the page without a search, as the clear button
  /// does. The results on screen stay until the new ones are in, and an
  /// answer a newer search has overtaken is dropped (see [_generation]).
  /// Typed live, a search is not remembered as a recent one; [submitSearch]
  /// remembers it. [stillShown] is asked as the pause ends: a page out of
  /// sight by then asks nothing. The page loads the results, as for any
  /// change to the filters, and [takeLiveRefresh] tells it this one is live.
  void searchAsTyped(String text, {bool Function()? stillShown}) {
    _liveSearch?.cancel();
    final query = text.trim();
    if (query == state.filters.searchQuery.trim()) return;
    // The device has the library: its answer at once, every letter, and the
    // server's once typing pauses (see [_initRefresh]).
    final delay = _localFor(state.filters.copyWith(searchQuery: query)) != null ? Duration.zero : liveSearchDelay;
    _liveSearch = Timer(delay, () {
      if (!mounted || !(stillShown?.call() ?? true)) return;
      if (query == state.filters.searchQuery.trim()) return;
      // Only a page that is set up refreshes for a change; one setting up
      // picks the search up as it loads.
      _liveRefreshPending = state.initialized;
      state = state.copyWith(
        filters: state.filters.copyWith(searchQuery: query),
        // Typed away to nothing, the search is cleared, and what it was for
        // with it.
        searchKind: query.isEmpty ? SearchKind.all : state.searchKind,
      );
    });
  }

  /// What the search is for (see [SearchKind]). Into or out of a kind with no
  /// titles, the page asks for its titles again or lets them go, quietly, as
  /// for a search typed live.
  void setSearchKind(SearchKind kind) {
    if (kind == state.searchKind) return;
    if (kind.showsTitles != state.searchKind.showsTitles) _liveRefreshPending = state.initialized;
    state = state.copyWith(searchKind: kind);
  }

  /// Whether the page asks for the libraries' titles: not while a search is
  /// for another kind of thing, whose own request is the whole answer.
  bool get _titlesWanted => !state.searchesOtherKind;

  /// Stops a search typed live that has not started yet.
  void cancelLiveSearch() => _liveSearch?.cancel();

  /// The search the posters on screen are the answer to, once its first page
  /// is in. See [resultsFor].
  String? _resultsQuery;

  /// The titles the page shows for [text], once they are in: what the
  /// keyboard's suggestions offer, from the results rather than a search of
  /// their own. Empty when the page moves on to another search, or none comes
  /// within [wait] (the page out of sight runs none).
  Future<List<ItemBaseModel>> resultsFor(String text, {Duration wait = const Duration(seconds: 10)}) async {
    final query = text.trim();
    if (query.isEmpty) return const [];
    bool answered() => _resultsQuery == query && !state.loading;
    bool overtaken() => state.filters.searchQuery.trim() != query && !(_liveSearch?.isActive ?? false);
    if (!answered()) {
      try {
        await stream.firstWhere((_) => answered() || overtaken()).timeout(wait);
      } catch (_) {
        return const [];
      }
    }
    if (!mounted || !answered()) return const [];
    return state.posters.hideEmptyChildren(state.filters.hideEmptyShows);
  }

  /// The search as it was given - the field submitted, picked from the
  /// history - remembered as a recent one. Says whether the results have to
  /// be loaded for it: not when typing had got there already.
  bool submitSearch(String query) {
    _liveSearch?.cancel();
    _liveRefreshPending = false;
    final changed = state.filters.searchQuery.trim() != query.trim();
    if (changed) {
      state = state.copyWith(
        filters: state.filters.copyWith(searchQuery: query),
        searchKind: query.trim().isEmpty ? SearchKind.all : state.searchKind,
      );
    }
    ref.read(userProvider.notifier).addSearchQuery(query.trim());
    return changed;
  }

  @override
  void dispose() {
    _liveSearch?.cancel();
    // An answer still on its way to a page that was left is dropped like one
    // a newer refresh has overtaken.
    _generation++;
    super.dispose();
  }

  LibraryFiltersProvider get filterProvider => libraryFiltersProvider(state.currentIds);

  late final JellyService api = ref.read(jellyApiProvider);

  /// Only a change: nothing on screen reads it, and every write rebuilt the
  /// whole page - twice for nothing on every load, where the load and the page
  /// both said it again.
  set loading(bool loading) {
    if (state.loading != loading) state = state.copyWith(loading: loading);
  }

  bool loadedFilters = false;
  bool wasInitialized = false;

  /// The libraries and folders the page was opened on - what their chips'
  /// clear goes back to. Clearing them to nothing showed nothing at all.
  Map<ViewModel, bool> defaultViews = const {};
  Map<ItemBaseModel, bool> defaultFolderOverwrite = const {};

  /// The kinds the libraries now ticked start with: what the type chip's
  /// clear goes back to, the way the page starts out.
  Map<FladderItemType, bool> get defaultTypes {
    final kinds = state.views.included.expand((view) => view.collectionType.defaultTypes);
    return state.filters.types.setAll(false).setKeys(kinds, true);
  }

  /// Bumped by every refresh. A page that was asked for before the refresh
  /// and arrives after it belongs to a list that no longer exists; without
  /// this it was appended to the new one, with the old paging cursor.
  int _generation = 0;

  /// Every item a Random page shows, in the order it shows them - dealt
  /// once when the page loads and paged through from there.
  ///
  /// The server deals a new order for every request, so paging a Random
  /// sort a hundred at a time showed some titles twice and others never.
  List<String>? _randomOrder;

  /// Every item a language filter keeps, in the page's order: the server
  /// cannot filter by language, so the ids it matches are narrowed here and
  /// paged through like a Random order.
  List<String>? _hereOrder;

  /// The pages of several libraries or folders being merged into one order,
  /// with what each has sent but is not shown yet: see handleSourcesLoading
  /// in [loadMore]. Made again for every first page.
  SortedPagesMerge<String, ItemBaseModel>? _merge;

  static LanguageQuery _languageQuery(LibraryFilterModel filters) => LanguageQuery(
        original: filters.originalLanguages.included.toSet(),
        audio: filters.audioLanguages.included.toSet(),
        subtitles: filters.subtitleLanguages.included.toSet(),
      );

  /// The ids of [items], once each, narrowed to what the labels and the
  /// language filters keep (those of [filters], the page's unless given) -
  /// after reading the languages of any of them not known yet. Only
  /// these are read, not the whole server.
  Future<List<String>> _keepHere(Iterable<LanguageWanted> items, {LibraryFilterModel? filters}) async {
    var unique = {for (final item in items) item.id: item}.values.toList();
    final labels = (filters ?? state.filters).labels.included;
    if (labels.isNotEmpty) {
      final inside = await titlesInLabels(ref, labels);
      if (inside != null) unique = unique.where((item) => inside.contains(item.id)).toList();
    }
    final query = _languageQuery(filters ?? state.filters);
    if (query.isEmpty) return unique.map((item) => item.id).toList();
    await ref.read(languageIndexProvider.notifier).ensure(unique);
    final index = ref.read(languageIndexProvider);
    return unique.map((item) => item.id).where((id) => query.matches(index.entryFor(id))).toList();
  }

  static LanguageWanted _languageWanted(ItemBaseModel item) => (id: item.id, series: item is SeriesModel);

  static LanguageWanted _summaryWanted(ItemSummary item) => (id: item.id, series: item.type == BaseItemKind.series);

  ({Object key, Future<List<LanguageWanted>> titles})? _languageScope;

  /// Every title the language filters choose among here: the libraries or
  /// folders as the other filters narrow them, or the search tab's results.
  /// Kept while those stay the same.
  Future<List<LanguageWanted>> languageScope() {
    final searchTab = state.folderOverwrite.isEmpty && !state.views.hasEnabled;
    final Object key = searchTab
        ? state.posters
        : (
            state.filters.asServer,
            state.folderOverwrite.included.map((folder) => folder.id).join(','),
            state.views.included.map((view) => view.id).join(','),
          );
    final scope = _languageScope;
    if (scope != null && scope.key == key) return scope.titles;
    final titles = searchTab
        ? Future.value(state.posters.map(_languageWanted).toList())
        : _loadScopeSummaries(fromDevice: true)
            .then((summaries) => {for (final item in summaries) item.id: _summaryWanted(item)}.values.toList());
    _languageScope = (key: key, titles: titles);
    return titles;
  }

  bool get loading => state.loading;

  /// Loads the page again from its first page. [live] is a search typed
  /// live: a smaller first page, and the filter lists left as they are.
  Future<void> initRefresh({
    required List<String> parentIds,
    LibraryFilterModel? filters,
    bool live = false,
  }) async {
    // Down again however the refresh ends; see [loadMore]. Not by one that a
    // newer refresh has overtaken, which is still loading.
    final refresh = _initRefresh(parentIds: parentIds, filters: filters, live: live);
    final generation = _generation;
    try {
      await refresh;
    } finally {
      if (mounted && generation == _generation) loading = false;
    }
  }

  Future<void> _initRefresh({
    required List<String> parentIds,
    LibraryFilterModel? filters,
    bool live = false,
  }) async {
    loading = true;
    _generation++;
    // Each refresh its own: one overtaken by a newer refresh still ends.
    final livePage = live && wasInitialized;
    // A live search's flag that no refresh took (the page was still setting
    // up) is not this refresh's.
    if (!live) _liveRefreshPending = false;
    _randomOrder = null;
    _hereOrder = null;
    state = state.resetLazyLoad();

    // The views round-trip is only needed once: after initialization the
    // result was thrown away, yet every filter toggle still paid for it
    // before a single poster could refresh.
    Future<Map<ViewModel, bool>>? viewsCheck;
    if (!wasInitialized) {
      // The libraries the app already has, when they settle what this page
      // is, rather than a round trip for the same list before the first
      // poster. The server's own list still comes, alongside the page - see
      // [_matchServerViews].
      final known = _knownViews(parentIds);
      if (known != null) viewsCheck = loadViews(parentIds);
      final views = known ?? await loadViews(parentIds);
      // The page can be closed while its libraries are out; nothing to set
      // up for then.
      if (!mounted) return;

      final isFolder = views.keys.map((e) => e.id).toList().containsAny(parentIds) == false && parentIds.isNotEmpty;

      if (isFolder) {
        await loadFolders(folderId: parentIds);
        if (!mounted) return;
        defaultFolderOverwrite = state.folderOverwrite;
      } else {
        state = state.copyWith(views: views);
      }
      defaultViews = views;
    }

    final firstView = state.views.included.firstWhereOrNull((element) => parentIds.contains(element.id) == true);

    final findFavouriteFilter = ref.read(filterProvider).firstWhereOrNull((element) => element.isFavourite);

    final defaultOrFavourite =
        filters?.isDefault == true && findFavouriteFilter != null ? findFavouriteFilter.filter : filters;
    final activeFilter = defaultOrFavourite ?? firstView?.collectionType.defaultFilters ?? const LibraryFilterModel();

    // Don't hold the posters hostage to the genre/studio/year/tag lists:
    // only the very first load with no explicit types needs the filter
    // payload up front (it seeds the type map the item query uses).
    // Everything else can fetch concurrently — the chips appear when ready.
    Future<void> filtersLoad = Future.value();
    if (firstView != null && state.views.isNotEmpty && !livePage) {
      filtersLoad = loadFilters(activeFilter);
      if (!wasInitialized && activeFilter.types.included.isEmpty && _firstPageNeedsFilterLists(activeFilter)) {
        await filtersLoad;
        if (!mounted) return;
      }
    }

    if (!wasInitialized) {
      wasInitialized = true;
      state = state.copyWith(
        filters: state.filters.loadModel(activeFilter),
        initialized: true,
      );
    }

    // The answer from the library kept on the device, while the server is
    // asked for its own - see [LibraryCache].
    final generation = _generation;
    final shownLocally = _showLocal(live: livePage);
    if (!shownLocally) _showLocalOnceRead(generation, live: livePage);
    if (shownLocally && livePage) {
      // Typed: the server is asked once typing pauses.
      await Future<void>.delayed(liveSearchDelay);
      if (!mounted || generation != _generation) return;
    }

    try {
      await loadMore(init: true, pageSize: livePage ? _livePageSize : null);
      await filtersLoad;
    } finally {
      // Even when the page or a filter list fails: the server's list is only
      // asked for once in the page's life, and a pull would not ask again.
      if (viewsCheck != null) await _matchServerViews(viewsCheck);
    }
  }

  LibraryCache get _cache => ref.read(libraryCacheProvider);

  /// The one library the page lists, where it lists one library's titles and
  /// not a folder's.
  ViewModel? get _singleLibrary {
    if (state.folderOverwrite.isNotEmpty || !_titlesWanted) return null;
    final libraries = state.views.included.toList();
    return libraries.length == 1 ? libraries.single : null;
  }

  /// The library kept on the device and the query, when [filters] can be
  /// answered from it exactly. Null for everything else, which the server
  /// alone answers: see [LocalLibraryQuery.answerable].
  ({ViewModel view, LibraryList list, List<LibraryEntry> entries, LocalLibraryQuery query})? _localFor(
    LibraryFilterModel filters,
  ) {
    final view = _singleLibrary;
    if (view == null) return null;
    final list = _cache.peekList(view.id);
    final query = LocalLibraryQuery(filters);
    final entries = list?.answering(query);
    if (list == null || entries == null) return null;
    return (view: view, list: list, entries: entries, query: query);
  }

  /// How many titles each of [letters] narrows the page to under its other
  /// filters, from the library kept on the device; null where only the server
  /// can say.
  Map<String, int>? letterCounts(List<String> letters) {
    final filters = state.filters.copyWith(nameStartsWith: null, sortingOption: SortingOptions.sortName);
    final local = _localFor(filters);
    if (local == null) return null;
    final kept = _letterCounts;
    if (kept != null &&
        identical(kept.list, local.list) &&
        kept.version == local.list.version &&
        kept.filters == filters) {
      return kept.counts;
    }
    // Those the page leaves out of its posters: see [hideEmptyChildren].
    final shown = filters.hideEmptyShows
        ? local.entries.where((entry) => entry.childCount == null || entry.childCount! > 0)
        : local.entries;
    final counts = local.query.letterCounts(shown, letters);
    _letterCounts = (list: local.list, version: local.list.version, filters: filters, counts: counts);
    return counts;
  }

  /// The letters last counted, and for what: the page asks on every build.
  ({LibraryList list, int version, LibraryFilterModel filters, Map<String, int> counts})? _letterCounts;

  /// Whether a refresh for the filters as they are now shows its answer at
  /// once, from the device: the page then refreshes without the pull
  /// indicator, as nothing waits on the server.
  bool get answersLocally => _localFor(state.filters) != null;

  /// With no paging, how many of a local answer are put on screen before the
  /// server's whole answer is in.
  static const _localUnpagedLimit = 200;

  /// Puts the answer from the device on screen, its first page as the
  /// server's would be: [live] a typed search's smaller one. False when there
  /// is none.
  bool _showLocal({required bool live}) {
    final local = _localFor(state.filters);
    if (local == null) return false;
    final matches = local.query.run(local.entries);
    final size = live ? _livePageSize : pageSize;
    final page = matches.take(size > 0 ? size : _localUnpagedLimit);
    final posters = [for (final entry in page) local.list.modelOf(entry, ref)];
    state = state.copyWith(
      posters: _rankedForSearch(posters),
      libraryItemCounts: {local.view.id: matches.length},
    );
    _localAnswer = (generation: _generation, total: matches.length, ids: {for (final entry in page) entry.id});
    // Not a search by name, each of whose pages is ranked on its own, nor a
    // page without paging: the server's next page is waited for there.
    _localPaging = _rankingSearch || size <= 0
        ? null
        : (
            generation: _generation,
            view: local.view,
            list: local.list,
            query: local.query,
            pages: LocalPages(matches: [for (final entry in matches) entry.id], firstPage: size),
            sent: {},
          );
    return true;
  }

  /// Puts the first page of a shuffled order on screen as the device has it,
  /// until the server's titles are in. Only when it has all of it: a title put
  /// in between later would move the ones after it.
  void _showKept(List<String> ids) {
    final view = _singleLibrary;
    final list = view == null ? null : _cache.peekList(view.id);
    if (list == null || ids.any((id) => list[id] == null)) return;
    state = state.copyWith(posters: list.modelsOf(ids.take(pageSize > 0 ? pageSize : _localUnpagedLimit), ref));
  }

  /// The device's answer the page goes on with as it is scrolled, and what
  /// the server has sent of it.
  _LocalPaging? _localPaging;

  /// [_localPaging], while it is this refresh's.
  _LocalPaging? get _paging => _localPaging?.generation == _generation ? _localPaging : null;

  /// A card for [id] was laid out: from here on it keeps its place.
  void noteSeen(String id) => _paging?.pages.see(id);

  /// Puts the titles [paging] now has on the page, [fresh] ones in the form
  /// the server just sent.
  void _putPages(
    _LocalPaging paging, {
    Map<String, ItemBaseModel> fresh = const {},
    Map<String, int>? lastIndices,
    Map<String, int>? libraryItemCounts,
  }) {
    final shown = {for (final poster in state.posters) poster.id: poster};
    final posters = <ItemBaseModel>[];
    for (final id in paging.pages.order(shown.keys.toList())) {
      // What was taken out of the library since has no entry any more.
      final kept = paging.list[id];
      final poster =
          fresh[id] ?? shown[id] ?? paging.sent[id] ?? (kept == null ? null : paging.list.modelOf(kept, ref));
      if (poster != null) posters.add(poster);
    }
    state = state.copyWith(
      posters: posters,
      lastIndices: lastIndices ?? state.lastIndices,
      libraryItemCounts: libraryItemCounts ?? state.libraryItemCounts,
    );
  }

  /// The next page from the device, at once.
  void _showNextLocal(_LocalPaging paging) {
    final pages = paging.pages;
    // One page past what is up at most, however often it is asked for where
    // the device has no more.
    final wanted = state.posters.length + pageSize;
    if (wanted <= pages.wanted) return;
    pages.wanted = wanted;
    _putPages(paging);
  }

  /// The refresh whose further pages the server is being asked for.
  int? _confirming;

  /// Asks the server for its pages up to where the device's have got, one
  /// after another, behind the page. One that fails leaves the posters up; the
  /// next scroll asks again.
  Future<void> _confirmPages(_LocalPaging paging) async {
    final generation = paging.generation;
    // The first page is still on its way, and goes on with this once in.
    if (loading || _confirming == generation) return;
    _confirming = generation;
    int confirmed() => state.lastIndices[paging.view.id] ?? 0;
    try {
      while (generation == _generation && !state.allDoneFetching && confirmed() < paging.pages.wanted) {
        final before = confirmed();
        await _loadPage(quiet: true);
        if (!mounted || generation != _generation || confirmed() <= before) return;
      }
    } catch (error) {
      log('Further pages not confirmed: $error');
    } finally {
      if (_confirming == generation) _confirming = null;
    }
  }

  /// Which of [ids] the server still has, and the page's filters still keep.
  Future<List<String>> _stillThere(_LocalPaging paging, List<String> ids) async {
    final there = <String>[];
    for (final some in ids.slices(idsPerRequest)) {
      final asked = _cache.heard;
      final answer = await _fetchByIds(some);
      // No answer is no word of them being gone.
      if (answer == null) {
        there.addAll(some);
        continue;
      }
      _cache.confirm(paging.view.id, answer.sources, asked: asked);
      final found = {for (final item in answer.items) item.id};
      there.addAll(
        some.where((id) {
          final entry = paging.list[id];
          return entry != null && found.contains(id) && paging.query.run([entry]).isNotEmpty;
        }),
      );
    }
    return there;
  }

  /// The answer from the device last shown: for which refresh, how many it
  /// found, and the ones it put on screen.
  ({int generation, int total, Set<String> ids})? _localAnswer;

  /// Reads the library off the disk, and shows its answer once it is in -
  /// unless the server has answered, or the page has moved on, by then.
  void _showLocalOnceRead(int generation, {required bool live}) {
    final view = _singleLibrary;
    if (view == null || _cache.peekList(view.id) != null) return;
    _cache.loadList(view).then((list) {
      if (list == null || !mounted || generation != _generation || state.lastIndices.isNotEmpty) return;
      _showLocal(live: live);
    }).ignore();
  }

  /// The server's first page of [view] is in: what it said of the things on
  /// it is kept, and what is kept of the library brought up to date behind
  /// it. [asked]: what the library cache had heard as the server was asked.
  void _confirmLocal(
    ViewModel view,
    Iterable<BaseItemDto> served, {
    required bool firstPage,
    required int asked,
    int? total,
    bool passedOver = false,
  }) {
    _cache.confirm(view.id, served, asked: asked);
    if (!firstPage) {
      // As for the first page: the device is behind the server.
      final list = _paging?.list;
      if (list != null && (passedOver || served.any((item) => item.id != null && list[item.id!] == null))) {
        _cache.opened(view, differs: true);
      }
      return;
    }
    if (LocalLibraryQuery(state.filters).mayFoldCollections && served.any((item) => item.type == BaseItemKind.boxset)) {
      _cache.noteFolding(view.id, true);
    }
    // Put beside the device's own answer to the same query: a count or a
    // thing that differs means the device is behind the server.
    final local = _localAnswer;
    var differs = false;
    if (local != null && local.generation == _generation) {
      final list = _cache.peekList(view.id);
      differs = (total != null && total != local.total) ||
          served.any((item) => item.id != null && list?[item.id!] == null);
    }
    _cache.opened(view, differs: differs);
  }

  /// Whether the first page of [filter] comes out different once the filter
  /// lists are in. Only for three things: no type map at all, which the lists
  /// fill with the libraries' kinds, and a studio or an item filter picked
  /// before the page has the keys to hold it. A genre or favourites link has
  /// none of them, and its posters waited on four lists they never read.
  bool _firstPageNeedsFilterLists(LibraryFilterModel filter) =>
      filter.types.isEmpty ||
      filter.studios.included.isNotEmpty ||
      !filter.itemFilters.included.every(state.filters.itemFilters.containsKey);

  /// The libraries [viewsProvider] already holds, as this page's views, when
  /// they are enough to open it on: online, and either every library (the
  /// Search tab) or holding at least one of [parentIds] - which is also what
  /// tells a library from a folder below. Null when the server has to say.
  Map<ViewModel, bool>? _knownViews(List<String> parentIds) {
    if (ref.read(offlineStateProvider)) return null;
    final known = ref.read(viewsProvider).views;
    if (known.isEmpty) return null;
    if (parentIds.isNotEmpty && !known.any((view) => parentIds.contains(view.id))) return null;
    final selected = known.where((view) => parentIds.contains(view.id)).toSet();
    return {for (final view in known) view: selected.isEmpty || selected.contains(view)};
  }

  /// Brings the libraries the page opened on in line with the server's own
  /// list, once it is in. [viewsProvider] leaves out the kinds of library the
  /// app has no page for while the setting to show them all is off, and can
  /// hold a list remembered from an earlier visit. Nothing changes - and
  /// nothing is asked again - when the two agree, which is nearly always.
  Future<void> _matchServerViews(Future<Map<ViewModel, bool>> fetched) async {
    final server = await fetched;
    if (!mounted || server.isEmpty) return;
    final current = state.views;
    final gone = current.keys.where((view) => !server.containsKey(view)).toSet();
    final missing = {
      for (final entry in server.entries)
        if (!current.containsKey(entry.key)) entry.key: entry.value,
    };
    if (gone.isEmpty && missing.isEmpty) return;
    Map<ViewModel, bool> matched(Map<ViewModel, bool> views) => {
          for (final entry in views.entries)
            if (!gone.contains(entry.key)) entry.key: entry.value,
          ...missing,
        };
    defaultViews = matched(defaultViews);
    state = state.copyWith(views: matched(current));
  }

  /// Asks for the next page if there is one, and says whether it is on its way.
  bool fetchingMore() {
    if (state.allDoneFetching) return false;
    final shown = state.posters.length;
    unawaited(loadMore());
    return loading || _confirming == _generation || state.posters.length > shown;
  }

  /// The next page; [pageSize] in place of the usual one (a live search's
  /// small first page).
  Future<void> loadMore({bool? init, int? pageSize}) async {
    if (init == true) {
      await _loadPage(init: init, pageSize: pageSize);
      // Scrolled on over the device's pages while the first was on its way.
      if (mounted) if (_paging case final paging?) _confirmPages(paging).ignore();
      return;
    }
    final paging = _paging;
    if (paging == null) return _loadPage(pageSize: pageSize);
    // Offline an empty answer is no answer; coming back refreshes the page.
    if (state.allDoneFetching || ref.read(offlineStateProvider)) return;
    _showNextLocal(paging);
    await _confirmPages(paging);
  }

  /// A page from the server. [quiet]: behind pages the device has put up
  /// already, so nothing says it is loading.
  Future<void> _loadPage({bool? init, int? pageSize, bool quiet = false}) async {
    if ((loading && init != true) || state.allDoneFetching) return;
    if (!_titlesWanted) {
      // A search for people, studios or Discover asks for no titles: an empty
      // grid, the answer to the search at once.
      if (init == true) {
        state = state.copyWith(posters: const [], lastIndices: const {}, libraryItemCounts: const {});
        _resultsQuery = state.filters.searchQuery.trim();
      }
      return;
    }
    if (!quiet) loading = true;
    final generation = _generation;
    final pageSizeNow = pageSize ?? this.pageSize;

    final newLastIndices = Map<String, int>.from(state.lastIndices);
    final newLibraryItemCounts = Map<String, int>.from(state.libraryItemCounts);
    final isEmpty = newLastIndices.isEmpty;

    /// The next page of one library or folder.
    ///
    /// Only the first page asks the server to count. The count is what says
    /// when paging is done and what the item chip shows, and it does not
    /// change from page to page - but the server runs a count over the whole
    /// query every time it is asked for one.
    Future<ServerQueryResult?> loadPage(String id, int limit, {ViewModel? viewModel}) async {
      final lastIndex = newLastIndices[id];
      final knownCount = newLibraryItemCounts[id];
      if (knownCount != null && lastIndex != null && knownCount <= lastIndex) return null;

      final isFirstPage = lastIndex == null;
      final result = await _loadLibrary(
        viewModel: viewModel,
        id: viewModel == null ? id : null,
        startIndex: lastIndex,
        limit: limit,
        enableTotalRecordCount: isFirstPage,
      );
      if (result == null) return null;

      final fetched = (lastIndex ?? 0) + result.items.length;
      newLastIndices[id] = fetched;
      // A short page is the end, whatever the first count said: a library can
      // lose items while it is being scrolled, and a count nobody can reach
      // would keep asking for pages that come back empty.
      final reachedEnd = limit <= 0 || result.items.length < limit;
      newLibraryItemCounts[id] =
          reachedEnd ? fetched : (isFirstPage ? (result.totalRecordCount ?? 0) : (knownCount ?? fetched));
      return result;
    }

    bool hasMore(String id) {
      final count = newLibraryItemCounts[id];
      final fetched = newLastIndices[id];
      return count == null || fetched == null || fetched < count;
    }

    /// Takes in the server's next page of what the device has put up already,
    /// asked for at [asked] by the library cache's count.
    Future<void> handleLocalPaging(_LocalPaging paging, ServerQueryResult? result, int asked) async {
      final view = paging.view;
      final pages = paging.pages;
      bool dropped() => !mounted || generation != _generation || ref.read(offlineStateProvider);
      if (result == null || dropped()) return;
      final served = [for (final item in result.items) item.id];
      final last = !hasMore(view.id);
      final doubted = pages.doubted(served, last: last);
      final there = doubted.isEmpty ? const <String>[] : await _stillThere(paging, doubted);
      if (dropped()) return;
      _confirmLocal(
        view,
        result.sources,
        firstPage: isEmpty,
        asked: asked,
        total: newLibraryItemCounts[view.id],
        passedOver: doubted.isNotEmpty,
      );
      final shown = {for (final poster in state.posters) poster.id: poster};
      final fresh = {
        for (final item in result.items)
          // Marked since it was asked for: the mark stands.
          item.id: _cache.toldSince(item.id, asked) && shown[item.id] != null
              ? item.copyWith(userData: shown[item.id]!.userData)
              : item,
      };
      paging.sent.addAll(fresh);
      pages.serve(served, last: last, there: there);
      _putPages(paging, fresh: fresh, lastIndices: newLastIndices, libraryItemCounts: newLibraryItemCounts);
    }

    /// The next page from each library or folder, as one list.
    ///
    /// Several of them are merged into one order, not each new page sorted on
    /// its own and put at the end: every library's next page starts back at
    /// A, so the grid went A to Z, then A to Z again, and looked sorted by
    /// first letter at best. Each library's pages come sorted by the server,
    /// so they are merged as they come (see [SortedPagesMerge]); a library
    /// that runs out of what it sent is asked for its next page before
    /// anything after its last item is shown.
    Future<void> handleSourcesLoading(List<(String, ViewModel?)> sources) async {
      final limit = pageSizeNow ~/ sources.length;
      final merging = !_rankingSearch && sources.length > 1;
      if (!merging) {
        final asked = _cache.heard;
        final results =
            await Future.wait(sources.map((source) => loadPage(source.$1, limit, viewModel: source.$2)));
        if (_paging case final paging? when generation == _generation) {
          return handleLocalPaging(paging, results.single, asked);
        }
        final newPosters = _rankedForSearch(results.nonNulls.expand((element) => element.items).toList());
        if (generation != _generation) return;
        state = state.copyWith(
          posters: isEmpty ? newPosters : [...state.posters, ...newPosters],
          lastIndices: newLastIndices,
          libraryItemCounts: newLibraryItemCounts,
        );
        // One library's page: kept on the device as the server has it now.
        final view = sources.length == 1 ? sources.single.$2 : null;
        if (view != null) {
          _confirmLocal(
            view,
            results.nonNulls.expand((result) => result.sources),
            firstPage: isEmpty,
            asked: asked,
            total: newLibraryItemCounts[view.id],
          );
        }
        return;
      }

      var merge = _merge;
      if (isEmpty || merge == null) {
        final sorter = LibrarySorter(state.filters.sortingOption, state.filters.sortOrder);
        merge = _merge = SortedPagesMerge<String, ItemBaseModel>(sources.map((source) => source.$1), sorter.compare,
            distinct: true);
      }
      final viewOf = {for (final source in sources) source.$1: source.$2};
      final wanted = pageSizeNow > 0 ? pageSizeNow : null;
      final ready = <ItemBaseModel>[];
      while (true) {
        final hungry = merge.hungry.toList();
        if (hungry.isNotEmpty) {
          // What the page still misses, shared by those it waits for: with
          // the titles mostly in one library, that one alone fills the page,
          // and its even share at a time took a round trip for each.
          final each = wanted == null ? limit : math.max(limit, (wanted - ready.length) ~/ hungry.length);
          final results = await Future.wait(hungry.map((id) => loadPage(id, each, viewModel: viewOf[id])));
          if (generation != _generation || !identical(merge, _merge)) return;
          for (var i = 0; i < hungry.length; i++) {
            final items = results[i]?.items ?? const <ItemBaseModel>[];
            merge.add(hungry[i], items, last: items.isEmpty || !hasMore(hungry[i]));
          }
        }
        // Once every library has sent its last page the rest is known, and
        // all of it goes: nothing would ask for another page to show it.
        ready.addAll(merge.take(merge.allFinished ? null : (wanted == null ? null : wanted - ready.length)));
        if (merge.allFinished || (wanted != null && ready.length >= wanted)) break;
      }
      state = state.copyWith(
        posters: isEmpty ? ready : [...state.posters, ...ready],
        lastIndices: newLastIndices,
        libraryItemCounts: newLibraryItemCounts,
      );
    }

    Future<void> handleViewLoading() =>
        handleSourcesLoading([for (final view in state.views.included) (view.id, view)]);

    Future<void> handleFolderLoading() =>
        handleSourcesLoading([for (final folder in state.folderOverwrite.included) (folder.id, null)]);

    /// A page of the one shuffled order, dealing it first when the page is
    /// new: every id the filters match, from each library or folder, mixed
    /// together, then the items for the next stretch of it by id.
    Future<void> handleRandomLoading() async {
      var order = _randomOrder;
      if (isEmpty || order == null) {
        final summaries = await _loadScopeSummaries(fromDevice: true);
        if (generation != _generation) return;
        order = (await _keepHere(summaries.map(_summaryWanted)))..shuffle();
        if (generation != _generation) return;
        _randomOrder = order;
        // No page of this order is the library's own, so nothing else brings
        // what is kept of it up to date - or has it kept.
        if (_singleLibrary case final view?) _cache.opened(view);
      }
      final from = newLastIndices[_randomPagingKey] ?? 0;
      // No paging takes the rest at once.
      final ids = order.skip(from).take(pageSizeNow > 0 ? pageSizeNow : order.length).toList();
      if (isEmpty) _showKept(ids);
      final items = await _loadByIds(ids);
      if (generation != _generation) return;
      newLastIndices[_randomPagingKey] = from + ids.length;
      newLibraryItemCounts[_randomPagingKey] = order.length;
      state = state.copyWith(
        posters: isEmpty ? items : [...state.posters, ...items],
        lastIndices: newLastIndices,
        libraryItemCounts: newLibraryItemCounts,
      );
    }

    /// A page of what the language filters keep, in the order the server
    /// sorts the libraries or folders in.
    Future<void> handleHereLoading() async {
      var order = _hereOrder;
      if (isEmpty || order == null) {
        final summaries = await _loadScopeSummaries();
        if (generation != _generation) return;
        order = await _keepHere(summaries.map(_summaryWanted));
        if (generation != _generation) return;
        _hereOrder = order;
      }
      final from = newLastIndices[_herePagingKey] ?? 0;
      final ids = order.skip(from).take(pageSizeNow > 0 ? pageSizeNow : order.length).toList();
      final items = await _loadByIds(ids);
      if (generation != _generation) return;
      newLastIndices[_herePagingKey] = from + ids.length;
      newLibraryItemCounts[_herePagingKey] = order.length;
      state = state.copyWith(
        posters: isEmpty ? items : [...state.posters, ...items],
        lastIndices: newLastIndices,
        libraryItemCounts: newLibraryItemCounts,
      );
    }

    // The flag comes down however the requests end. A page that failed -
    // offline, or the connection dropping mid-scroll - used to leave it up,
    // and with it a spinner that never stopped and a list that refused to
    // load another page.
    try {
      final random = state.filters.sortingOption == SortingOptions.random &&
          (state.folderOverwrite.isNotEmpty || state.views.hasEnabled);
      final here =
          state.filters.hasLabelFilters ||
          (state.filters.filtersHere && (state.folderOverwrite.isNotEmpty || state.views.hasEnabled));
      if (random) {
        await handleRandomLoading();
      } else if (here) {
        await handleHereLoading();
      } else if (state.folderOverwrite.isNotEmpty) {
        await handleFolderLoading();
      } else if (!state.views.hasEnabled) {
        if (state.filters.searchQuery.isEmpty && state.filters.favourites != true) {
          state = state.copyWith(posters: []);
        } else {
          final response = await _loadLibrary(recursive: true);
          var found = response?.items ?? const <ItemBaseModel>[];
          // The search tab's one page: narrowed by language as it comes.
          if (state.filters.filtersHere) {
            final keep = (await _keepHere(found.map(_languageWanted))).toSet();
            found = found.where((item) => keep.contains(item.id)).toList();
          }
          if (generation != _generation) return;
          state = state.copyWith(posters: _rankedForSearch(found));
        }
      } else {
        await handleViewLoading();
      }
    } finally {
      if (mounted && generation == _generation) {
        // A first page in: the answer to the search now, for [resultsFor],
        // which hears the flag come down.
        if (init == true) _resultsQuery = state.filters.searchQuery.trim();
        if (!quiet) loading = false;
      }
    }
  }

  Future<Map<ViewModel, bool>> loadViews(
    List<String>? viewModelId,
  ) async {
    try {
      final response = await api.usersUserIdViewsGet(includeHidden: false);
      final createdViews = response.body?.items?.map((e) => ViewModel.fromBodyDto(e, ref));

      Map<ViewModel, bool> mappedModels =
          createdViews?.isNotEmpty ?? false ? {for (var element in createdViews!) element: false} : {};

      final selectedModels = mappedModels.keys.where((element) => viewModelId?.contains(element.id) ?? false).toList();

      // No explicit library requested (e.g. a genre chip opening a whole-library
      // search): enable them all — an all-deselected picker just shows an empty
      // result list.
      final views = selectedModels.isEmpty && mappedModels.isNotEmpty
          ? mappedModels.setAll(true)
          : mappedModels.setKeys(selectedModels, true);

      return views;
    } catch (e) {
      log("Error loading views: $e");
      return {};
    }
  }

  Future<void> loadFolders({List<String>? folderId}) async {
    final response = await api.itemsGet(
      ids: folderId ?? state.folderOverwrite.keys.map((e) => e.id).toList(),
      sortBy: state.filters.sortingOption.toSortBy,
      sortOrder: [state.filters.sortOrder.sortOrder],
      fields: [
        ItemFields.parentid,
        ItemFields.primaryimageaspectratio,
      ],
    );

    state = state.copyWith(
      folderOverwrite: response.body?.items.toList().asMap().map((key, value) => MapEntry(value, true)) ?? {},
    );
  }

  Future<void> loadFilters(LibraryFilterModel filters) async {
    if (loadedFilters == true) return;
    loadedFilters = true;

    final disabledYearTypes = {
      FladderItemType.photo,
      FladderItemType.photoAlbum,
      FladderItemType.video,
    };

    final itemIds = state.currentIds;

    final enabledCollections = state.views.included.map((e) => e.collectionType.itemKinds).expand((element) => element);
    final disableYearFetching =
        state.folderOverwrite.isNotEmpty || enabledCollections.any((e) => disabledYearTypes.contains(e));

    // The chips for these keep their place in the row until they are in.
    state = state.copyWith(pendingFilterLists: {
      FilterList.genres,
      FilterList.studios,
      if (!disableYearFetching) FilterList.years,
    });

    final List<List<String>> tagsRaw;
    final List<List<Studio>> studiosRaw;
    final List<List<GenreItems>> genresRaw;
    final List<List<int>> yearsRaw;
    try {
      final tagsFuture = Future.wait(itemIds.map((id) => _loadTags(id)));
      final studiosFuture = Future.wait(itemIds.map((id) => _loadStudios(id)));
      final genresFuture = Future.wait(itemIds.map((id) => _loadGenres(id)));
      final yearsFuture =
          disableYearFetching ? Future.value(<List<int>>[]) : Future.wait(itemIds.map((id) => _loadYears(id)));

      tagsRaw = await tagsFuture;
      studiosRaw = await studiosFuture;
      genresRaw = await genresFuture;
      yearsRaw = await yearsFuture;
    } catch (_) {
      // Their places given up: no chips are coming for them.
      if (mounted) state = state.copyWith(pendingFilterLists: const {});
      rethrow;
    }
    if (!mounted) return;

    final studios = studiosRaw.expand((element) => element).toSet().toList();
    final genres = genresRaw.expand((element) => element).toSet().toList();
    final years = yearsRaw.expand((element) => element).toSet().toList();

    final tags = tagsRaw
        .expand((element) => element)
        .sorted((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    var tempState = state.copyWith();
    var tempFilters = tempState.filters;

    // The lists and the end of their wait in one change, so a chip goes
    // straight from holding its place to filled.
    tempState = tempState.copyWith(
      pendingFilterLists: const {},
      filters: tempFilters.copyWith(
        searchQuery: filters.searchQuery,
        types: filters.types.isEmpty
            ? tempFilters.types
                .setAll(false)
                .setKeys(state.views.included.expand((view) => view.collectionType.defaultTypes), true)
            : tempFilters.types.replaceMap(filters.types),
        // Union: an incoming selection (genre chip) must survive even when
        // this view's own genre list doesn't contain it.
        genres: {for (var element in genres) element.name: false, ...filters.genres},
        studios: {for (var element in studios) element: false}.replaceMap(filters.studios),
        itemFilters: {
          for (var element in {
            ItemFilter.isplayed,
            ItemFilter.isunplayed,
            ItemFilter.isresumable,
          })
            element: false
        }.replaceMap(filters.itemFilters),
        years: {for (var element in years) element: false}.replaceMap(filters.years),
        tags: {for (var element in tags) element: false}.replaceMap(filters.tags),
      ),
    );

    state = tempState;
  }

  LibraryFilterLists get _filterLists => ref.read(libraryFilterListsProvider);

  Future<List<String>> _loadTags(String id) => _filterLists.get(
        'tags',
        id,
        ask: () => api.itemsFilters2Get(parentId: id),
        read: (body) => body?.tags ?? const <String>[],
      );

  Future<List<Studio>> _loadStudios(String id) => _filterLists.get(
        'studios',
        id,
        // Names are all the chip needs; the default response carries full DTOs
        // with image and user data for every studio in the library.
        ask: () => api.studiosGet(parentId: id, enableImages: false, enableUserData: false),
        read: (body) => body?.items?.map((e) => Studio(id: e.id ?? "", name: e.name ?? "")).toList() ?? [],
      );

  Future<List<GenreItems>> _loadGenres(String id) => _filterLists.get(
        'genres',
        id,
        ask: () => api.genresGet(parentId: id),
        read: (body) => body?.items?.map((e) => GenreItems(id: e.id ?? "", name: e.name ?? "")).toList() ?? [],
      );

  Future<List<int>> _loadYears(String id) => _filterLists.get(
        'years',
        id,
        ask: () => api.yearsGet(parentId: id),
        read: (body) => body?.items?.map((e) => int.tryParse(e.name.toString())).whereType<int>().toList() ?? [],
      );

  /// While a search is running the user's sort choice is a tie-breaker at best -
  /// what they asked for is the thing they typed. Only the default sort gets
  /// reordered; picking a sort explicitly is the user asking for that order.
  bool get _rankingSearch =>
      state.filters.searchQuery.trim().isNotEmpty && state.filters.sortingOption == SortingOptions.sortName;

  List<ItemBaseModel> _rankedForSearch(List<ItemBaseModel> items) =>
      _rankingSearch ? items.rankedFor(state.filters.searchQuery) : items;

  Future<ServerQueryResult?> _loadLibrary(
      {ViewModel? viewModel,
      bool? recursive,
      bool? shuffle,
      String? id,
      int? limit,
      int? startIndex,
      String? searchTerm,
      List<BaseItemKind>? types,
      LibraryFilterModel? from,
      bool enableTotalRecordCount = true}) async {
    final filters = from ?? state.filters;
    final searchString = searchTerm ?? (filters.searchQuery.isNotEmpty ? filters.searchQuery : null);
    // The letter strip: one letter narrows to titles starting with it, and
    // '#' to everything the server sorts ahead of A - digits and symbols.
    final letter = searchTerm == null ? filters.nameStartsWith : null;
    final query = _filterQuery(types: types, filters: filters);
    final response = await api.itemsGet(
      enableTotalRecordCount: enableTotalRecordCount,
      // One of each kind is all a poster can use. Left to the default, every
      // item carries every backdrop it has, each with its tag and blurhash.
      imageTypeLimit: 1,
      enableImageTypes: _posterImageTypes,
      parentId: viewModel?.id ?? id,
      searchTerm: searchString,
      nameStartsWith: letter != null && letter != '#' ? letter : null,
      nameLessThan: letter == '#' ? 'A' : null,
      genres: query.genres,
      tags: query.tags,
      recursive: searchString?.isNotEmpty == true ? true : recursive ?? filters.recursive,
      officialRatings: query.officialRatings,
      years: query.years,
      minCommunityRating: query.minCommunityRating,
      minCriticRating: query.minCriticRating,
      isMissing: false,
      limit: (limit ?? 0) > 0 ? limit : null,
      startIndex: (limit ?? 0) > 0 ? startIndex : null,
      collapseBoxSetItems: query.collapseBoxSetItems,
      studioIds: query.studioIds,
      sortBy: shuffle == true ? [ItemSortBy.random] : query.sortBy,
      sortOrder: query.sortOrder,
      fields: _posterFields(childCount: viewModel?.collectionType == CollectionType.tvshows),
      isFavorite: query.isFavorite,
      filters: query.filters,
      includeItemTypes: query.includeItemTypes,
    );
    return response.body;
  }

  /// What the filters ask the server for, in one place for every request
  /// that lists the library - the page, the summaries a Random order and the
  /// language filters choose among, the search suggestions - so none of them
  /// can come to match other items than the rest. [types] in place of the
  /// ticked kinds, [filters] in place of the page's as they are now.
  ({
    List<String> genres,
    List<String> tags,
    List<String> officialRatings,
    List<int> years,
    double? minCommunityRating,
    double? minCriticRating,
    bool? collapseBoxSetItems,
    List<String> studioIds,
    List<ItemSortBy> sortBy,
    List<SortOrder> sortOrder,
    bool? isFavorite,
    List<ItemFilter> filters,
    List<BaseItemKind> includeItemTypes,
  }) _filterQuery({List<BaseItemKind>? types, LibraryFilterModel? filters}) {
    filters ??= state.filters;
    return (
      genres: filters.genres.included,
      tags: filters.tags.included,
      officialRatings: filters.officialRatings.included,
      years: filters.years.included,
      minCommunityRating: filters.minCommunityRating,
      minCriticRating: filters.minCriticRating,
      // Collections ticked: the server shows each collection in place of the
      // films it holds, which is the only way it lists collections among
      // films at all - asked not to fold them, it leaves the collections out.
      collapseBoxSetItems: filters.types[FladderItemType.boxset] == true ? null : false,
      studioIds: filters.studios.included.map((e) => e.id).toList(),
      sortBy: filters.sortingOption.toSortBy,
      sortOrder: [filters.sortOrder.sortOrder],
      isFavorite: filters.favourites,
      filters: filters.itemFilters.included,
      includeItemTypes: types ?? filters.types.included.map((e) => e.dtoKind).expand((e) => e).toList(),
    );
  }

  /// Every item the filters match in the libraries or folders shown, as
  /// summaries: what a Random order is dealt from and the language filters
  /// choose among. No page - all of them - so decoded off the UI thread.
  ///
  /// [fromDevice]: a library kept on the device answers for itself, where it
  /// can, rather than be downloaded for its ids. For what does not mind being
  /// a sync behind.
  Future<List<ItemSummary>> _loadScopeSummaries({bool fromDevice = false}) async {
    // The Search tab, with a label ticked: everything there is in it.
    if (state.folderOverwrite.isEmpty && !state.views.hasEnabled) return _loadLibrarySummaries();
    final results = state.folderOverwrite.isNotEmpty
        ? await Future.wait(state.folderOverwrite.included.map((folder) => _loadLibrarySummaries(parentId: folder.id)))
        : await Future.wait(state.views.included.map(
            (view) async =>
                (fromDevice ? await _keptSummaries(view) : null) ?? await _loadLibrarySummaries(parentId: view.id),
          ));
    return [for (final result in results) ...result];
  }

  /// What the filters match in [view], from the library kept on the device;
  /// null where only the server can say. The language filters are left out of
  /// it, as they are of what the server is asked. So is anything the account
  /// did with the titles: another app may have marked them since.
  Future<List<ItemSummary>?> _keptSummaries(ViewModel view) async {
    final filters = state.filters;
    if (filters.favourites != null || filters.itemFilters.included.isNotEmpty) return null;
    final query = LocalLibraryQuery(filters.asServer.copyWith(
      // Any order will do for a shuffle.
      sortingOption: filters.sortingOption == SortingOptions.random ? SortingOptions.sortName : filters.sortingOption,
    ));
    final entries = (await _cache.loadList(view))?.answering(query);
    if (entries == null) return null;
    return [
      for (final entry in query.run(entries))
        ItemSummary(id: entry.id, name: entry.name, type: baseItemKindNullableFromJson(entry.type)),
    ];
  }

  /// [_loadLibrary]'s filters, for every match under [parentId], or every
  /// film and show there is.
  Future<List<ItemSummary>> _loadLibrarySummaries({String? parentId}) {
    final searchString = state.filters.searchQuery.isNotEmpty ? state.filters.searchQuery : null;
    final letter = state.filters.nameStartsWith;
    final query = _filterQuery();
    return api.itemSummariesGet(
      parentId: parentId,
      searchTerm: searchString,
      nameStartsWith: letter != null && letter != '#' ? letter : null,
      nameLessThan: letter == '#' ? 'A' : null,
      genres: query.genres,
      tags: query.tags,
      recursive: parentId == null || searchString?.isNotEmpty == true ? true : state.filters.recursive,
      officialRatings: query.officialRatings,
      years: query.years,
      minCommunityRating: query.minCommunityRating,
      minCriticRating: query.minCriticRating,
      isMissing: false,
      collapseBoxSetItems: query.collapseBoxSetItems,
      studioIds: query.studioIds,
      sortBy: query.sortBy,
      sortOrder: query.sortOrder,
      isFavorite: query.isFavorite,
      filters: query.filters,
      includeItemTypes: parentId == null && query.includeItemTypes.isEmpty
          ? const [BaseItemKind.movie, BaseItemKind.series]
          : query.includeItemTypes,
    );
  }

  static const _posterImageTypes = [ImageType.primary, ImageType.thumb, ImageType.backdrop, ImageType.logo];

  /// What a poster in the grid shows, and the count of episodes a show
  /// needs for its badge. And the sort name: the server leaves it out unless
  /// asked, and pages from several libraries are merged by it.
  static List<ItemFields> _posterFields({required bool childCount}) => [
        ItemFields.genres,
        ItemFields.parentid,
        ItemFields.tags,
        ItemFields.sortname,
        ItemFields.datecreated,
        ItemFields.datelastmediaadded,
        ItemFields.overview,
        ItemFields.originaltitle,
        ItemFields.customrating,
        ItemFields.primaryimageaspectratio,
        if (childCount) ItemFields.childcount,
      ];

  /// The items for [ids], as posters, in the order of [ids] - the server
  /// returns them in an order of its own.
  Future<List<ItemBaseModel>> _loadByIds(List<String> ids, {bool? childCount}) async {
    if (ids.isEmpty) return const [];
    // A page can be 500, or everything there is.
    final answers =
        await ids.slices(idsPerRequest).mapConcurrent(3, (some) => _fetchByIds(some, childCount: childCount));
    final byId = {
      for (final answer in answers) for (final item in answer?.items ?? const <ItemBaseModel>[]) item.id: item,
    };
    return ids.map((id) => byId[id]).nonNulls.toList();
  }

  Future<ServerQueryResult?> _fetchByIds(List<String> ids, {bool? childCount}) async {
    final response = await api.itemsGet(
      ids: ids,
      imageTypeLimit: 1,
      enableImageTypes: _posterImageTypes,
      enableTotalRecordCount: false,
      fields: _posterFields(
        childCount: childCount ?? state.views.included.any((view) => view.collectionType == CollectionType.tvshows),
      ),
    );
    return response.body;
  }

  Future<ServerQueryResult?> _loadPlaylistItems({ViewModel? viewModel, String? id, int? startIndex, int? limit}) async {
    final response = await api.playlistsPlaylistIdItemsGet(
      playlistId: viewModel?.id ?? id,
      limit: (limit ?? 0) > 0 ? limit : null,
      startIndex: (limit ?? 0) > 0 ? startIndex : null,
      fields: {
        ItemFields.genres,
        ItemFields.parentid,
        ItemFields.tags,
        ItemFields.datecreated,
        ItemFields.datelastmediaadded,
        ItemFields.overview,
        ItemFields.originaltitle,
        ItemFields.customrating,
        ItemFields.primaryimageaspectratio,
        if (viewModel?.collectionType == CollectionType.tvshows) ItemFields.childcount,
      }.toList(),
    );
    return response.body;
  }

  void setFavourites(bool? value) => state = state.copyWith(filters: state.filters.copyWith(favourites: value));
  void toggleRecursive() =>
      state = state.copyWith(filters: state.filters.copyWith(recursive: state.filters.recursive == false));
  void toggleType(FladderItemType type) =>
      state = state.copyWith(filters: state.filters.copyWith(types: state.filters.types.toggleKey(type)));
  void toggleView(ViewModel view) => state = state.copyWith(views: state.views.toggleKey(view));
  void toggleGenre(String genre) =>
      state = state.copyWith(filters: state.filters.copyWith(genres: state.filters.genres.toggleKey(genre)));
  void toggleStudio(Studio studio) =>
      state = state.copyWith(filters: state.filters.copyWith(studios: state.filters.studios.toggleKey(studio)));
  void toggleTag(String tag) =>
      state = state.copyWith(filters: state.filters.copyWith(tags: state.filters.tags.toggleKey(tag)));
  void toggleRatings(String officialRatings) => state = state.copyWith(
      filters: state.filters.copyWith(officialRatings: state.filters.officialRatings.toggleKey(officialRatings)));
  void toggleYears(int year) =>
      state = state.copyWith(filters: state.filters.copyWith(years: state.filters.years.toggleKey(year)));
  void toggleFilters(ItemFilter filter) =>
      state = state.copyWith(filters: state.filters.copyWith(itemFilters: state.filters.itemFilters.toggleKey(filter)));

  void setViews(Map<ViewModel, bool> views) {
    loadedFilters = false;
    state = state.copyWith(views: views);
  }

  void setGenres(Map<String, bool> genres) => state = state.copyWith(filters: state.filters.copyWith(genres: genres));
  void setStudios(Map<Studio, bool> studios) =>
      state = state.copyWith(filters: state.filters.copyWith(studios: studios));
  void setTags(Map<String, bool> tags) => state = state.copyWith(filters: state.filters.copyWith(tags: tags));
  void setTypes(Map<FladderItemType, bool> types) =>
      state = state.copyWith(filters: state.filters.copyWith(types: types));
  void setRatings(Map<String, bool> officialRatings) =>
      state = state.copyWith(filters: state.filters.copyWith(officialRatings: officialRatings));
  void setLanguages({Map<String, bool>? original, Map<String, bool>? audio, Map<String, bool>? subtitles}) =>
      state = state.copyWith(
        filters: state.filters.copyWith(
          originalLanguages: original ?? state.filters.originalLanguages,
          audioLanguages: audio ?? state.filters.audioLanguages,
          subtitleLanguages: subtitles ?? state.filters.subtitleLanguages,
        ),
      );
  void setLabels(Map<String, bool> labels) => state = state.copyWith(filters: state.filters.copyWith(labels: labels));
  void setScores({required double? audience, required double? critics}) => state =
      state.copyWith(filters: state.filters.copyWith(minCommunityRating: audience, minCriticRating: critics));
  void setYears(Map<int, bool> years) => state = state.copyWith(filters: state.filters.copyWith(years: years));
  void setFilters(Map<ItemFilter, bool> filters) =>
      state = state.copyWith(filters: state.filters.copyWith(itemFilters: filters));

  void setSortBy(SortingOptions e) => state = state.copyWith(filters: state.filters.copyWith(sortingOption: e));

  void setNameStartsWith(String? letter) =>
      state = state.copyWith(filters: state.filters.copyWith(nameStartsWith: letter));

  void setSortOrder(SortingOrder e) => state = state.copyWith(filters: state.filters.copyWith(sortOrder: e));

  void toggleEmptyShows() =>
      state = state.copyWith(filters: state.filters.copyWith(hideEmptyShows: !state.filters.hideEmptyShows));
  void setGroupBy(GroupBy groupBy) => state = state.copyWith(filters: state.filters.copyWith(groupBy: groupBy));

  void clearAllFilters() {
    state = state.copyWith(
      filters: state.filters.clear(),
    );
  }

  void toggleSelectMode() =>
      state = state.copyWith(selecteMode: !state.selecteMode, selectedPosters: !state.selecteMode == false ? [] : []);

  void toggleSelection(ItemBaseModel item) {
    if (state.selectedPosters.contains(item)) {
      state = state.copyWith(selectedPosters: state.selectedPosters.where((element) => element != item).toList());
    } else {
      state = state.copyWith(selectedPosters: [...state.selectedPosters, item]);
    }
  }

  /// Those the page shows: not the empty series it leaves out.
  LibrarySearchModel selectAll(bool select) => state = state.copyWith(
      selectedPosters: select ? state.posters.hideEmptyChildren(state.filters.hideEmptyShows) : []);

  Future<void> setSelectedAsFavorite(bool favourite) =>
      _markSelected((id) => ref.read(userProvider.notifier).setAsFavorite(favourite, id));

  Future<void> setSelectedAsWatched(bool watched) =>
      _markSelected((id) => ref.read(userProvider.notifier).markAsPlayed(watched, id));

  /// Marks at the same time: enough that a large selection is not one round
  /// trip after another, few enough for a small server's database to write.
  static const _marksAtOnce = 4;

  /// Runs [mark] for everything selected. One that fails does not stop the
  /// rest, and what did succeed is on the cards before the failure is thrown.
  Future<void> _markSelected(Future<Response<UserData>?> Function(String id) mark) async {
    final Map<String, UserData> updateInfo = {};
    final ids = {for (final poster in state.selectedPosters) poster.id};
    Object? failure;
    StackTrace? failedAt;
    await ids.mapConcurrent(_marksAtOnce, (id) async {
      try {
        final userData = (await mark(id))?.bodyOrThrow;
        if (userData != null) updateInfo[id] = userData;
      } catch (error, stackTrace) {
        failure ??= error;
        failedAt ??= stackTrace;
      }
    });
    if (mounted) updateMultiUserData(updateInfo);
    if (failure case final error?) Error.throwWithStackTrace(error, failedAt ?? StackTrace.current);
  }

  Future<Response> removeSelectedFromCollection() => removeFromCollection(items: state.selectedPosters);

  Future<Response> removeSelectedFromPlaylist() => removeFromPlaylist(items: state.selectedPosters);

  Future<Response> removeFromCollection({required List<ItemBaseModel> items}) async {
    final response = await api.collectionsCollectionIdItemsDelete(
        collectionId: state.folderOverwrite.included.firstOrNull?.id, ids: items.map((e) => e.id).toList());
    if (response.isSuccessful && mounted) {
      removeFromPosters(items.map((e) => e.id).toList());
    }
    return response;
  }

  /// By entry, not by title: a playlist can hold a title twice, and only the
  /// entry that was picked goes. A page listed as a folder is not told the
  /// entries; the title's own id stands for its entry then, as in the
  /// playlist dialog.
  Future<Response> removeFromPlaylist({required List<ItemBaseModel> items}) async {
    String entryOf(ItemBaseModel item) => item.playlistId ?? item.id;
    final entries = items.map(entryOf).toSet();
    final response = await api.playlistsPlaylistIdItemsDelete(
        playlistId: state.folderOverwrite.included.firstOrNull?.id, entryIds: entries.toList());
    if (response.isSuccessful && mounted) {
      _dropPosters((poster) => entries.contains(entryOf(poster)));
    }
    return response;
  }

  /// One pass and one state change for the lot. Marking fifty items on a
  /// library of two thousand used to be fifty copies of the list, each with a
  /// scan by id and then a scan by deep equality to find the same item again,
  /// and fifty rebuilds of the grid.
  Future<void> updateMultiUserData(Map<String, UserData?> newData) async {
    if (newData.isEmpty) return;
    var changed = false;
    final currentItems = state.posters.map((item) {
      if (!newData.containsKey(item.id)) return item;
      changed = true;
      return item.copyWith(userData: newData[item.id]);
    }).toList();
    if (changed) state = state.copyWith(posters: currentItems);
  }

  Future<void> updateUserData(String id, UserData? newData) => updateMultiUserData({id: newData});

  void updateUserDataMain(UserData? userData) {
    state = state.copyWith(
      folderOverwrite: state.folderOverwrite.map((key, value) {
        if (value == true) {
          return MapEntry(key.copyWith(userData: userData), value);
        }
        return MapEntry(key, value);
      }),
    );
  }

  void updateParentItem(ItemBaseModel item) {
    state = state.copyWith(folderOverwrite: state.folderOverwrite.map((key, value) {
      if (value == true) {
        return MapEntry(item, value);
      }
      return MapEntry(key, value);
    }));
  }

  /// Takes [ids] out of the grid and out of what is selected. A new list, and
  /// no state change at all when none of them is in the grid: the old one
  /// was emptied in place - under everything still holding it - and set
  /// again whether or not anything was in it.
  void removeFromPosters(Iterable<String> ids) {
    final gone = ids is Set<String> ? ids : ids.toSet();
    if (gone.isEmpty) return;
    _dropFromPaging(gone);
    _dropPosters((poster) => gone.contains(poster.id));
  }

  /// [gone] is in no page still to come either, and the server's next one
  /// starts as much earlier as it has fewer titles ahead of it.
  void _dropFromPaging(Set<String> gone) {
    final paging = _paging;
    if (paging == null) return;
    final known = gone.where(paging.pages.knows).toList();
    if (known.isEmpty) return;
    final served = known.where(paging.pages.remove).length;
    final id = paging.view.id;
    final from = state.lastIndices[id];
    final count = state.libraryItemCounts[id];
    state = state.copyWith(
      lastIndices: from == null ? state.lastIndices : {...state.lastIndices, id: from - served},
      libraryItemCounts: count == null
          ? state.libraryItemCounts
          : {...state.libraryItemCounts, id: math.max(count - known.length, (from ?? 0) - served)},
    );
  }

  void _dropPosters(bool Function(ItemBaseModel poster) gone) {
    if (!state.posters.any(gone)) return;
    state = state.copyWith(
      posters: state.posters.whereNot(gone).toList(),
      selectedPosters: state.selectedPosters.whereNot(gone).toList(),
    );
  }

  /// The libraries or folders the grid is made of; none on the Search tab.
  Iterable<String> get sourceIds => state.folderOverwrite.isNotEmpty
      ? state.folderOverwrite.included.map((folder) => folder.id)
      : state.views.included.map((view) => view.id);

  /// Whether the server's [change] adds to or changes what the grid shows.
  /// What it removes is taken out without asking ([removeFromPosters]).
  bool libraryChangeAffects(LibraryChange change) {
    if (!wasInitialized) return false;
    final sources = sourceIds.toList();
    return change.addedTo(sources) ||
        change.updatedAny([...sources, ...state.posters.map((poster) => poster.id)]);
  }

  /// The grid fetched again where it stands, for something the server says
  /// was added or changed: the posters stay up until the new ones are in, and
  /// the filter lists are not asked for again.
  ///
  /// Not while somebody is choosing posters, not in a shuffled order - it
  /// would be dealt again - and not once the grid has paged past its first
  /// page: it would shrink back to one under the reader. A pull still does.
  Future<void> refreshInPlace() async {
    if (!wasInitialized || loading || state.selecteMode || !_titlesWanted) return;
    if (state.filters.sortingOption == SortingOptions.random) return;
    if (pageSize > 0 && state.posters.length > pageSize) return;
    _generation++;
    _randomOrder = null;
    _hereOrder = null;
    state = state.resetLazyLoad();
    await loadMore(init: true);
  }

  void updateItems(List<ItemBaseModel> items) {}

  void updateItem(ItemBaseModel item) {
    state = state.copyWith(posters: state.posters.replace(item));
  }

  /// One item at random from what the page is made of, picked by the server:
  /// the whole of a large folder is not sent for one title.
  Future<ItemBaseModel?> loadRandomItem() async {
    final searching = state.filters.searchQuery.isNotEmpty;

    /// One of what [load] pages through, asked for by its place. For what the
    /// server will not shuffle: a playlist, which keeps its own order, and a
    /// search, which it answers best match first whatever it is asked.
    Future<ItemBaseModel?> byPlace(Future<ServerQueryResult?> Function(int from) load) async {
      final first = await load(0);
      final count = first?.totalRecordCount ?? 0;
      final place = count > 1 ? math.Random().nextInt(count) : 0;
      final picked = place == 0 ? first : await load(place);
      // Fewer there by now than were counted: the first will do.
      return _anyOf(picked) ?? _anyOf(first);
    }

    Future<ItemBaseModel?> oneOf({ViewModel? viewModel, String? id, bool? recursive}) async {
      if (searching) {
        return byPlace((from) =>
            _loadLibrary(viewModel: viewModel, id: id, recursive: recursive, startIndex: from, limit: 1));
      }
      return _anyOf(
          await _loadLibrary(viewModel: viewModel, id: id, recursive: recursive, shuffle: true, limit: 1));
    }

    Future<ItemBaseModel?> oneOfAny(Iterable<Future<ItemBaseModel?>> sources) async =>
        (await Future.wait(sources)).nonNulls.toList().random().firstOrNull;

    if (state.folderOverwrite.isNotEmpty) {
      return oneOfAny(state.folderOverwrite.included.map((folder) => switch (folder) {
            PlaylistModel(:final id) => byPlace((from) => _inPlaylistOrder(state)
                ? _loadPlaylistItems(id: id, startIndex: from, limit: 1)
                : _loadLibrary(id: id, startIndex: from, limit: 1)),
            ItemBaseModel(:final id) => oneOf(id: id),
          }));
    }
    if (state.views.hasEnabled) return oneOfAny(state.views.included.map((viewModel) => oneOf(viewModel: viewModel)));
    if (!searching && state.filters.favourites == false) return null;
    return oneOf(recursive: true);
  }

  /// The one item asked for, or any of them: offline the downloads are
  /// answered whole and in order, whatever was asked.
  static ItemBaseModel? _anyOf(ServerQueryResult? result) => result?.items.random().firstOrNull;

  /// Whether [page] is one playlist as it is, for its own endpoint: that keeps
  /// the playlist's order and the titles it holds twice, but cannot leave any
  /// out.
  static bool _inPlaylistOrder(LibrarySearchModel page) =>
      page.folderOverwrite.included.singleOrNull is PlaylistModel && !page.filters.narrows;

  /// What the page lists, and whether that is [all] of it: with [limit] only
  /// the first of each library, enough to start playing. [from] the page as it
  /// was then, for a list finished once somebody may have filtered it anew.
  ///
  /// With a language ticked always all of it: the server cannot say which
  /// titles are in one, so the list is narrowed here, as the page's is.
  Future<({List<ItemBaseModel> items, bool all})> _loadAllItems({
    bool shuffle = false,
    int? limit,
    LibrarySearchModel? from,
  }) async {
    final state = from ?? this.state;
    final here = state.filters.filtersHere;
    if (here) limit = null;
    List<ItemBaseModel> itemsToPlay = [];
    var all = true;
    bool isAll(ServerQueryResult? result) => limit == null || (result?.items.length ?? 0) < limit;

    /// Several libraries or folders as the one list the page shows of them.
    List<ItemBaseModel> joined(List<ServerQueryResult?> results, bool Function(ServerQueryResult? result) whole) {
      if (results.length > 1 && !shuffle && state.filters.sortingOption != SortingOptions.random) {
        // Each whole and in the server's order: merged, not sorted.
        final sorter = LibrarySorter(state.filters.sortingOption, state.filters.sortOrder);
        final merge = SortedPagesMerge<int, ItemBaseModel>(Iterable.generate(results.length), sorter.compare,
            distinct: true);
        for (final (index, result) in results.indexed) {
          merge.add(index, result?.items ?? const [], last: whole(result));
        }
        return merge.take();
      }
      final items = results.nonNulls.expand((element) => element.items).toList();
      return results.length > 1 ? items.random() : items;
    }

    Future<void> handleFolderLoading() async {
      final folders = state.folderOverwrite.included;
      final results = _inPlaylistOrder(state)
          ? [await _loadPlaylistItems(id: folders.single.id)]
          : await Future.wait(folders.map((folder) => _loadLibrary(id: folder.id, from: state.filters)));
      itemsToPlay = joined(results, (_) => true);
    }

    Future<void> handleViewLoading() async {
      final results = await Future.wait(
        state.views.included.map((viewModel) async {
          final libraryItems = await _loadLibrary(
            shuffle: shuffle,
            viewModel: viewModel,
            limit: limit,
            from: state.filters,
          );
          return libraryItems;
        }).nonNulls,
      );
      all = results.every(isAll);
      itemsToPlay = joined(results, isAll);
    }

    if (state.folderOverwrite.isNotEmpty) {
      await handleFolderLoading();
    } else if (state.views.hasEnabled) {
      await handleViewLoading();
    } else {
      if (state.filters.searchQuery.isEmpty && state.filters.favourites == false) {
        itemsToPlay = [];
      } else {
        final response = await _loadLibrary(recursive: true, shuffle: shuffle, limit: limit, from: state.filters);
        itemsToPlay = response?.items ?? [];
        all = isAll(response);
      }
    }

    if (here) {
      final keep = (await _keepHere(itemsToPlay.map(_languageWanted), filters: state.filters)).toSet();
      itemsToPlay = itemsToPlay.where((item) => keep.contains(item.id)).toList();
    }

    return (items: itemsToPlay, all: all);
  }

  Future<void> playLibraryItems(BuildContext context, WidgetRef ref, {bool shuffle = false}) async {
    final site = ActionSite.of(context);
    List<ItemBaseModel> itemsToPlay = [];
    Future<List<ItemBaseModel>> Function()? loadAll;

    //Only try to load video items
    List<ItemBaseModel> playable(List<ItemBaseModel> items) =>
        items.where((element) => FladderItemType.playable.contains(element.type)).toList();

    if (state.selectedPosters.isNotEmpty) {
      itemsToPlay = playable(shuffle ? state.selectedPosters.random() : state.selectedPosters);
    } else {
      final page = state;
      // Every title of a large library takes seconds to arrive, and playing
      // needs one. A group or a cast is handed the whole queue as it starts.
      final needsAll = ref.read(isSyncPlayActiveProvider) || ref.read(videoPlayerProvider).isCasting;
      Future<({List<ItemBaseModel> items, bool all})> load() async {
        final first = await _loadAllItems(shuffle: shuffle, limit: needsAll ? null : _libraryPlayFirst, from: page);
        if (first.all || playable(first.items).isNotEmpty) return first;
        return _loadAllItems(shuffle: shuffle, from: page);
      }

      final loaded = await showLoadingOverlay(context, callBack: load());
      // Cancelled: nothing to say.
      if (loaded == null) return;
      final first = itemsToPlay = playable(loaded.items);
      if (!loaded.all) {
        // Those it starts with stay ahead: in Random order the server mixes
        // the library anew.
        loadAll = () async {
          final all = playable((await _loadAllItems(shuffle: shuffle, from: page)).items);
          final byId = {for (final item in all) item.id: item};
          return [for (final item in first) byId.remove(item.id) ?? item, ...byId.values];
        };
      }
    }

    if (itemsToPlay.isNotEmpty) {
      // A collection's or playlist's own page: languages remembered there apply.
      final parent = state.folderOverwrite.included.firstOrNull;
      final origin = switch (parent) {
        BoxSetModel() => LanguageScope(id: parent.id, name: parent.name, kind: LanguageScopeKind.collection),
        PlaylistModel() => LanguageScope(id: parent.id, name: parent.name, kind: LanguageScopeKind.playlist),
        _ => null,
      };
      await itemsToPlay.playLibraryItems(site.context, ref, shuffle: shuffle, origin: origin, loadAll: loadAll);
    } else {
      site.snack(site.l10n.libraryFetchNoItemsFound);
    }
  }

  Future<void> playMusicItems(BuildContext context, WidgetRef ref, {bool shuffle = false}) async {
    final site = ActionSite.of(context);
    if (state.selectedPosters.isEmpty) {
      final queueSource = _createMusicQueueSource(shuffle: shuffle);
      if (queueSource == null || !await _playMusicFromQueueSource(site, queueSource)) {
        site.snack(site.l10n.libraryFetchNoItemsFound);
      }
    } else {
      List<ItemBaseModel> itemsToPlay = [];

      if (state.selectedPosters.isNotEmpty) {
        itemsToPlay = shuffle ? state.selectedPosters.random() : state.selectedPosters;
      } else {
        final loaded = await showLoadingOverlay(context, callBack: _loadAllItems(shuffle: shuffle));
        if (loaded == null) return;
        itemsToPlay = loaded.items;
      }

      itemsToPlay = itemsToPlay.where((element) => FladderItemType.musicPlayable.contains(element.type)).toList();

      if (itemsToPlay.isNotEmpty) {
        await itemsToPlay.playMusicItems(site.context, ref, shuffle: shuffle);
      } else {
        site.snack(site.l10n.libraryFetchNoItemsFound);
      }
    }
  }

  PlaybackQueueSource? _createMusicQueueSource({required bool shuffle}) {
    if (state.folderOverwrite.isNotEmpty) {
      final currentItem = state.folderOverwrite.keys.last;
      if (currentItem is PlaylistModel) {
        return PlaylistAudioQueueSource(
          playlistId: currentItem.id,
          limit: _libraryMusicRefillLimit,
          shuffle: shuffle,
        );
      }

      return _buildLibraryMusicQueueSource(
        parentId: state.folderOverwrite.keys.map((e) => e.id).toList(),
        recursive: true,
        shuffle: shuffle,
      );
    }

    if (state.views.hasEnabled) {
      return _buildLibraryMusicQueueSource(
        parentId: state.views.included.map((e) => e.id).toList(),
        recursive: true,
        shuffle: shuffle,
      );
    }

    if (state.filters.searchQuery.isEmpty && state.filters.favourites != true) return null;

    // What was searched for, or the favourites, of all libraries at once.
    return _buildLibraryMusicQueueSource(
      parentId: [null],
      recursive: true,
      shuffle: shuffle,
    );
  }

  LibraryMusicQueueSource _buildLibraryMusicQueueSource({
    required List<String?> parentId,
    required bool? recursive,
    required bool shuffle,
  }) {
    return LibraryMusicQueueSource(
      libraryState: state,
      parentId: parentId,
      recursive: recursive,
      shuffle: shuffle,
      limit: _libraryMusicRefillLimit,
    );
  }

  /// The photos the page lists, or with [inside] those in the albums and
  /// folders it lists, however deep.
  PhotoQueueSource? createPhotoQueueSource({required bool shuffle, bool inside = false}) {
    final recursive = inside || state.filters.searchQuery.isNotEmpty ? true : state.filters.recursive;
    final page = inside
        ? state.copyWith(
            filters: state.filters.copyWith(types: {for (final type in FladderItemType.galleryItem) type: true}))
        : state;

    if (state.folderOverwrite.isNotEmpty) {
      return _buildPhotoQueueSource(
        page,
        parentId: state.folderOverwrite.included.map((e) => e.id).toList(),
        recursive: recursive,
        shuffle: shuffle,
      );
    }

    if (state.views.hasEnabled) {
      return _buildPhotoQueueSource(
        page,
        parentId: state.views.included.map((e) => e.id).toList(),
        recursive: recursive,
        shuffle: shuffle,
      );
    }

    if (state.filters.searchQuery.isEmpty && state.filters.favourites == false) {
      return null;
    }

    return _buildPhotoQueueSource(
      page,
      parentId: null,
      recursive: true,
      shuffle: shuffle,
    );
  }

  /// Everything in the picked [albums]: what narrows the page picked them, not
  /// the photos in them.
  PhotoQueueSource _photosInAlbums(Iterable<ItemBaseModel> albums, {required bool shuffle}) => _buildPhotoQueueSource(
        state.copyWith(
          filters: LibraryFilterModel(
            types: {for (final type in FladderItemType.galleryItem) type: true},
            sortingOption: state.filters.sortingOption,
            sortOrder: state.filters.sortOrder,
          ),
        ),
        parentId: albums.map((album) => album.id).toList(),
        recursive: true,
        shuffle: shuffle,
      );

  PhotoQueueSource _buildPhotoQueueSource(
    LibrarySearchModel page, {
    required List<String>? parentId,
    required bool? recursive,
    required bool shuffle,
  }) {
    return PhotoQueueSource(
      libraryState: page,
      parentIds: parentId,
      recursive: recursive,
      shuffle: shuffle,
      limit: _libraryPhotoFetchLimit,
    );
  }

  Future<bool> _playMusicFromQueueSource(ActionSite site, PlaybackQueueSource queueSource) async {
    await site.read(videoPlayerProvider.notifier).init();

    var cancelled = false;
    final result = await showLoadingOverlay(
      site.context,
      onCancel: () => cancelled = true,
      callBack: Future(() async {
        final initialQueue = await queueSource.fetchQueue(
          site.read,
          limit: _libraryMusicInitialQueueLimit,
          startIndex: 0,
        );

        if (initialQueue.isEmpty) return null;

        final model = await site.read(playbackModelHelper).createPlaybackModel(
              site.context,
              initialQueue.firstOrNull,
              libraryQueue: initialQueue,
              queueSource: queueSource,
            );
        if (model == null) return null;

        return (model, initialQueue);
      }),
    );

    if (result == null) {
      // Cancelled is not "nothing found": the caller says nothing then.
      return cancelled;
    }

    final model = result.$1;
    final queue = result.$2;
    final currentIndex = queue.indexWhere((element) => element.id == model.item.id).clamp(0, queue.length - 1);
    final actualStartPosition = await model.startDuration() ?? Duration.zero;

    await site.read(videoPlayerProvider.notifier).loadAudioPlaybackItem(
          model,
          queue,
          currentIndex,
          actualStartPosition,
        );
    return true;
  }

  Future<void> viewGallery(BuildContext context, WidgetRef ref, {PhotoModel? selected, bool shuffle = false}) async {
    List<PhotoModel> allItems = state.activePosters.whereType<PhotoModel>().toList();
    final albums = state.activePosters.where((item) => item is PhotoAlbumModel || item is FolderModel);
    final router = context.router;
    if (allItems.isEmpty && albums.isNotEmpty) {
      // Albums or folders: the photos in them.
      final site = ActionSite.of(context);
      final photoSource = state.selectedPosters.isEmpty
          ? createPhotoQueueSource(shuffle: shuffle, inside: true)
          : _photosInAlbums(albums, shuffle: shuffle);
      final loaded = await showLoadingOverlay(
        context,
        callBack: Future(() async => (await photoSource?.fetchPhotos(site.read))?.items ?? const <PhotoModel>[]),
      );
      // Cancelled: nothing to say.
      if (loaded == null) return;
      if (loaded.isEmpty) {
        site.snack(site.l10n.libraryFetchNoItemsFound);
        return;
      }
      await router.push(PhotoViewerRoute(items: loaded, photoQueueSource: photoSource));
    } else if (allItems.isNotEmpty) {
      final newItemList = shuffle ? allItems.shuffled() : allItems;
      final photoSource = state.selectedPosters.isEmpty ? createPhotoQueueSource(shuffle: shuffle) : null;
      final loadPhotos =
          shuffle && photoSource != null ? (await photoSource.fetchPhotos(ref.read)).items : newItemList;
      await router.push(
        PhotoViewerRoute(
          items: loadPhotos,
          selected: selected?.id,
          photoQueueSource: photoSource,
        ),
      );
    } else {
      FladderSnack.show(context.localized.libraryFetchNoItemsFound, context: context);
    }
  }

  /// Runs [callBack] under a small "fetching" panel the viewer can cancel.
  /// Null when they did: the work is let go, [onCancel] told and the panel
  /// closed.
  Future<T?> showLoadingOverlay<T>(
    BuildContext context, {
    required Future<T> callBack,
    VoidCallback? onCancel,
  }) async {
    state = state.copyWith(fetchingItems: true);
    BuildContext? dialogContext;
    final cancelAble = CancelableOperation<T>.fromFuture(callBack);
    void cancel() {
      if (cancelAble.isCompleted || cancelAble.isCanceled) return;
      onCancel?.call();
      cancelAble.cancel();
    }

    var finished = false;
    // By its route: once back has closed the panel, a pop would take the
    // page under it.
    void closeShown() {
      final shown = dialogContext;
      final route = shown != null && shown.mounted ? ModalRoute.of(shown) : null;
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    }

    showTvDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        dialogContext = context;
        // Work that was done before the panel was first built.
        if (finished) WidgetsBinding.instance.addPostFrameCallback((_) => closeShown());
        // The app's panel and its one close. A cancelled operation's value
        // never completes, so the close only cancels: the wait below then
        // ends and closes the panel once - closing it here too popped the
        // page under it.
        return PopScope(
          // Back is the close.
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) cancel();
          },
          child: Center(
            child: LookPanel(
              padding: const EdgeInsetsDirectional.fromSTEB(24, 12, 12, 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 16,
                children: [
                  const SizedBox.square(dimension: 24, child: LookSpinner()),
                  Text(context.localized.fetchingLibrary, style: Theme.of(context).textTheme.titleMedium),
                  LookCloseButton(
                    autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                    onTap: cancel,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    try {
      return await cancelAble.valueOrCancellation();
    } finally {
      finished = true;
      state = state.copyWith(fetchingItems: false);
      closeShown();
    }
  }

  Future<void> openRandom(BuildContext context) async {
    final item = await loadRandomItem();
    // Opened from a page that has gone: there is nowhere to open it from.
    if (!context.mounted) return;
    item?.navigateTo(context);
  }

  void updateEverything() {
    state = state.copyWith();
  }

  void loadModel(LibraryFiltersModel model) {
    state = state.copyWith(
      filters: state.filters.allOff.loadModel(model.filter),
    );
  }

  void saveFilter(LibraryFiltersModel model) => ref.read(filterProvider.notifier).saveFilter(
        model.copyWith(
          viewNames: state.folderOverwrite.isNotEmpty
              ? state.folderOverwrite.included.map((e) => e.name).toList()
              : state.views.included.map((e) => e.name).toList(),
        ),
      );

  void saveFiltersNew(String newName) => ref.read(filterProvider.notifier).saveFilter(
        LibraryFiltersModel.fromLibrarySearch(
          newName,
          state,
        ),
      );

  void updateFilterName(LibraryFiltersModel model) {
    ref.read(filterProvider.notifier).saveFilter(model);
  }

  void updateFilter(LibraryFiltersModel model) {
    ref.read(filterProvider.notifier).saveFilter(
          LibraryFiltersModel.fromLibrarySearch(
            model.name,
            state,
            isFavourite: model.isFavourite,
            id: model.id,
            showInSideBar: model.showInSideBar,
            viewNames: state.folderOverwrite.isNotEmpty
                ? state.folderOverwrite.included.map((e) => e.name).toList()
                : state.views.included.map((e) => e.name).toList(),
          ),
        );
  }

  void setYearsRange(int? first, int? last) {
    state = state.copyWith(
      filters: state.filters.copyWith(
        years: state.filters.years.replaceMap(
          {for (var i = first ?? 0; i <= (last ?? 0); i++) i: true},
        ),
      ),
    );
  }

  void setFolderOverwrite(Map<ItemBaseModel, bool> value) async {
    loadedFilters = false;
    state = state.copyWith(folderOverwrite: value);
  }
}

/// A library's grid paged from the device: see [LocalPages]. [sent] is the
/// server's form of what it has sent, for what is not on the page yet.
typedef _LocalPaging = ({
  int generation,
  ViewModel view,
  LibraryList list,
  LocalLibraryQuery query,
  LocalPages pages,
  Map<String, ItemBaseModel> sent,
});

extension SimpleSorter on List<ItemBaseModel> {
  List<ItemBaseModel> hideEmptyChildren(bool hide) {
    if (hide) {
      return where((element) {
        if (element.childCount == null) {
          return true;
        }
        return (element.childCount ?? 0) > 0;
      }).toList();
    } else {
      return this;
    }
  }
}
