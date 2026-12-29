import 'package:chopper/chopper.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' show RecommendationDto, RecommendationType;
import 'package:chudder/jellyfin/row_item_fields.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/util/hidden_series.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/recent_cache.dart';
import 'package:chudder/util/row_limits.dart';

part 'library_screen_provider.freezed.dart';
part 'library_screen_provider.g.dart';

@Freezed(fromJson: false, toJson: false, copyWith: true)
abstract class LibraryScreenModel with _$LibraryScreenModel {
  factory LibraryScreenModel({
    @Default([]) List<ViewModel> views,
    ViewModel? selectedViewModel,
    @Default([]) List<RecommendedModel> recommendations,
    @Default([]) List<RecommendedModel> genres,
    @Default([]) List<ItemBaseModel> favourites,

    /// The rows the device makes of a library kept whole, which the server
    /// has none of: what was played last, what is like the show finished
    /// last, what is rated highly and not watched yet. See [LibraryCache].
    @Default([]) List<RecommendedModel> storeRows,
  }) = _LibraryScreenModel;
}

@Riverpod(keepAlive: true)
class LibraryScreen extends _$LibraryScreen {
  late final JellyService api = ref.read(jellyApiProvider);

  @override
  LibraryScreenModel build() {
    // Something watched or marked here or elsewhere: the rows the device
    // makes - what was played last, the genres watched most - follow it.
    // After the library cache has taken it in, which listens too.
    ref.listen(userDataUpdatesProvider, (_, next) {
      if (next == null) return;
      Future.microtask(() {
        final view = state.selectedViewModel;
        final list = view == null ? null : _snapshots.peekList(view.id);
        if (view != null && list != null && _rowsShownFor == view.id) _showStoreRows(view, list);
      });
    });
    // A row back on the page that was not asked for while it was off it.
    ref.listen(homeSettingsProvider.select((settings) => settings.libraryRows), (_, _) {
      final view = state.selectedViewModel;
      if (view == null || !(_leftOut[view.id]?.any((key) => _wanted(view, key)) ?? false)) return;
      Future.microtask(() {
        if (ref.mounted && !_pickedOtherThan(view)) _settled(loadLibrary(view)).ignore();
      });
    });
    return LibraryScreenModel();
  }

  /// The library whose rows were last asked for online, so a refresh can tell
  /// another library picked from the row from somebody asking for this one
  /// again.
  String? _rowsLoadedFor;

  /// The rows not asked for, by library, because they are off its page.
  final Map<String, Set<String>> _leftOut = {};

  bool _wanted(ViewModel view, String key) =>
      !isPutAway(ref.read(homeSettingsProvider).libraryRows[view.id], key);

  /// Whether to ask the server for the row [key] of [view]: not for one that
  /// is off the page, which is remembered for when it is back.
  bool _asksFor(ViewModel view, String key) {
    final wanted = _wanted(view, key);
    final leftOut = _leftOut[view.id] ??= {};
    wanted ? leftOut.remove(key) : leftOut.add(key);
    return wanted;
  }

  /// What [peek] made last: a card for everything in those rows.
  (String, LibraryScreenModel)? _peeked;

  /// What is known of the rows of [libraryId], on screen or not.
  LibraryScreenModel peek(String libraryId) {
    if (_rowsShownFor == libraryId) return state;
    if (_peeked case (final id, final model) when id == libraryId) return model;
    final rows = _remembered.peek(libraryId) ?? _keptRows(libraryId);
    if (rows == null) return LibraryScreenModel();
    final model = LibraryScreenModel(
      recommendations: rows.recommendations,
      favourites: rows.favourites,
      genres: rows.genres,
      storeRows: rows.store,
    );
    _peeked = (libraryId, model);
    return model;
  }

  /// The libraries, then the rows of the one selected.
  ///
  /// [reuseKnownViews] takes the libraries the app already fetched at start -
  /// the dashboard and the sidebar use the same list - instead of asking for
  /// them, and every library's newest items, all over again before the first
  /// row could be asked for.
  Future<void> fetchAllLibraries({bool reuseKnownViews = false}) async {
    // The library is a list of server-side views, so offline there is nothing
    // to list and the screen came up blank. Stand in views built from what is
    // downloaded instead, so the tab still leads somewhere.
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      _rowsLoadedFor = null;
      await _fetchOfflineLibraries();
      return;
    }

    // Another library picked from the row on screen: its rows are what
    // changed, not the list of libraries. Refetching that list - and the
    // newest items of every library with it - held the new rows back on
    // every switch. Asking again for the library already shown still does.
    final selected = state.selectedViewModel;
    if (_rowsLoadedFor != null && selected != null && selected.id != _rowsLoadedFor && state.views.contains(selected)) {
      if (_rowsShownFor != selected.id) _showKeptRows(selected);
      _loadStoreRows(selected);
      await loadLibrary(selected);
      return;
    }

    final known = reuseKnownViews ? ref.read(viewsProvider).views : const <ViewModel>[];
    final views = known.isNotEmpty ? known : (await ref.read(viewsProvider.notifier).fetchViews())?.views;
    // The account was switched on the way: the next one has its own.
    if (views == null) return;
    state = state.copyWith(
      views: views.toList(),
    );
    if (state.views.isEmpty) return;
    final viewModel = state.selectedViewModel ?? _defaultView(state.views);
    if (viewModel == null) return;
    selectLibrary(viewModel);
    // Not in memory yet: last time's rows come off the disk while the server
    // is asked, and the other libraries' after them, so picking one shows its
    // rows at once - and so does its grid.
    if (_rowsShownFor != viewModel.id) _showKeptRows(viewModel);
    // And its whole library, so its grid opens on it - and the rows it makes
    // of itself go up as soon as it is read.
    _loadStoreRows(viewModel);
    _snapshots.warmRows([viewModel.id, ...state.views.map((view) => view.id)]).ignore();
    await loadLibrary(viewModel);
  }

  LibraryCache get _snapshots => ref.read(libraryCacheProvider);

  /// [viewModel]'s rows as they were the last time the server answered, if
  /// they are in memory. See [LibraryCache].
  _LibraryRows? _keptRows(String libraryId) => _snapshots.peekRows(libraryId)?.rowModels(ref);

  /// Reads [view]'s whole library, and puts the rows it makes of itself up
  /// once it is read.
  void _loadStoreRows(ViewModel view) {
    _snapshots.loadList(view).then((list) {
      if (list != null) _showStoreRows(view, list);
    }).ignore();
  }

  /// Which of a library's rows the server has answered for this session:
  /// those the device has a guess for are not put back over its answer.
  final Map<String, Set<_ServerPart>> _serverAnswered = {};

  /// The rows [list] - [view]'s library, kept whole - makes of itself, put
  /// on screen: its own rows, its genre rows, and the server's rows it can
  /// answer for - Latest, the favourites, and for films Continue - where the
  /// server has not answered for them yet this session. The server's answer
  /// replaces those when it comes. Nothing for a library not kept whole: its
  /// rows stay the server's, as they always were.
  void _showStoreRows(ViewModel view, LibraryList list) {
    if (!list.complete || _pickedOtherThan(view)) return;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
    final rows = list.storeRows(view.collectionType);
    List<ItemBaseModel> models(List<String> ids) => list.modelsOf(ids, ref);
    final answered = _serverAnswered[view.id] ?? const <_ServerPart>{};
    final shown = _rowsOf(view);

    final store = <RecommendedModel>[
      if (rows.recentlyPlayed.isNotEmpty)
        RecommendedModel(name: const RecentlyPlayed(), posters: models(rows.recentlyPlayed)),
      if (rows.similarSource case final source?)
        if (list[source] case final entry?)
          RecommendedModel(
            name: Other(entry.name),
            posters: models(rows.similar),
            type: RecommendationType.similartorecentlyplayed,
          ),
      if (rows.highlyRated.isNotEmpty) RecommendedModel(name: const HighlyRated(), posters: models(rows.highlyRated)),
    ];
    final genres = [
      for (final row in rows.genres) RecommendedModel(name: Other(row.genre), posters: models(row.ids)),
    ];
    final recommendations = answered.contains(_ServerPart.recommendations)
        ? null
        : _withStoreTopRows(
            shown.recommendations,
            latest: models(rows.latest),
            resume: view.collectionType == CollectionType.movies ? models(rows.resume) : null,
          );
    final favourites = answered.contains(_ServerPart.favourites) ? null : models(rows.favourites);

    if (_rowsShownFor == view.id &&
        _sameRows(store, shown.store) &&
        _sameRows(genres, shown.genres) &&
        (recommendations == null || _sameRows(recommendations, shown.recommendations)) &&
        (favourites == null || _sameItems(favourites, shown.favourites))) {
      return;
    }
    _show(view, recommendations: recommendations, favourites: favourites, genres: genres, store: store);
  }

  /// [rows] with Latest - and for films Continue - as the device has them.
  /// The server's other rows (Next up, its suggestions) stay as they are.
  static List<RecommendedModel> _withStoreTopRows(
    List<RecommendedModel> rows, {
    required List<ItemBaseModel> latest,
    List<ItemBaseModel>? resume,
  }) {
    RecommendedModel? row(NameSwitch name, List<ItemBaseModel> posters) =>
        posters.isEmpty ? null : RecommendedModel(name: name, posters: posters);
    final continued = resume == null
        ? rows.firstWhereOrNull((row) => row.name is Continue)
        : row(const Continue(), resume);
    final nextUp = rows.firstWhereOrNull((row) => row.name is NextUp);
    final newest = row(const Latest(), latest) ?? rows.firstWhereOrNull((row) => row.name is Latest);
    return [
      ?continued,
      ?nextUp,
      ?newest,
      ...rows.where((row) => row.name is! Continue && row.name is! NextUp && row.name is! Latest),
    ];
  }

  /// The rows on screen for [view], or the ones it had when last shown.
  _LibraryRows _rowsOf(ViewModel view) => _rowsShownFor == view.id
      ? (
          recommendations: state.recommendations,
          favourites: state.favourites,
          genres: state.genres,
          store: state.storeRows,
        )
      : _remembered.peek(view.id) ?? (recommendations: const [], favourites: const [], genres: const [], store: const []);

  /// Whether two sets of rows show the same things under the same names.
  static bool _sameRows(List<RecommendedModel> a, List<RecommendedModel> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index].name.runtimeType != b[index].name.runtimeType || a[index].type != b[index].type) return false;
      if (a[index].name case Other(:final customLabel) when customLabel != (b[index].name as Other).customLabel) {
        return false;
      }
      if (!_sameItems(a[index].posters, b[index].posters)) return false;
    }
    return true;
  }

  static bool _sameItems(List<ItemBaseModel> a, List<ItemBaseModel> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index].id != b[index].id || a[index].userData != b[index].userData) return false;
    }
    return true;
  }

  /// Puts [viewModel]'s rows from last time on screen once they are read,
  /// unless the server has answered for it first or another library has been
  /// picked meanwhile.
  void _showKeptRows(ViewModel viewModel) {
    _snapshots.readRows(viewModel.id).then((snapshot) {
      final rows = snapshot?.rowModels(ref);
      if (rows == null || _rowsShownFor == viewModel.id || state.selectedViewModel?.id != viewModel.id) return;
      if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
      _remember(viewModel.id, rows);
      state = state.copyWith(
        recommendations: rows.recommendations,
        favourites: rows.favourites,
        genres: rows.genres,
        storeRows: rows.store,
      );
      _rowsShownFor = viewModel.id;
      // Read while the library itself was: what it makes of itself now goes
      // over last time's.
      if (_snapshots.peekList(viewModel.id) case final list?) _showStoreRows(viewModel, list);
    }).ignore();
  }

  /// The libraries that say least about what there is to watch, so the tab
  /// does not open on one of them.
  static const _lastResortTypes = {CollectionType.boxsets, CollectionType.playlists};

  /// Which library the tab opens on before anything has been chosen.
  ///
  /// It was the first of the server's own order, and that order puts
  /// Collections first often enough: a wall of boxsets is the least useful
  /// thing to land on, since it says nothing about what there is to watch.
  /// Prefer the first library that holds media of its own, and fall back to
  /// the server's order when every one of them is a collection.
  ViewModel? _defaultView(List<ViewModel> views) =>
      views.firstWhereOrNull((view) => !_lastResortTypes.contains(view.collectionType)) ?? views.firstOrNull;

  /// The library as the download folder sees it: one view per kind of thing
  /// actually on disk, each holding only what can be played right now.
  Future<void> _fetchOfflineLibraries() async {
    final downloaded = await ref.read(syncProvider.notifier).allDownloadedItems();

    ViewModel? viewFor(CollectionType type, String name, List<ItemBaseModel> items) {
      if (items.isEmpty) return null;
      return ViewModel(
        name: name,
        id: 'offline-${type.name}',
        serverId: '',
        dateCreated: DateTime.now(),
        canDelete: false,
        canDownload: false,
        parentId: '',
        collectionType: type,
        playAccess: PlayAccess.full,
        recentlyAdded: items,
        imageData: null,
        childCount: items.length,
        path: null,
      );
    }

    final episodes = downloaded.whereType<EpisodeModel>().cast<ItemBaseModel>().toList();
    final movies = downloaded.whereType<MovieModel>().cast<ItemBaseModel>().toList();
    final audio = downloaded.whereType<AudioModel>().cast<ItemBaseModel>().toList();
    final books = downloaded.whereType<BookModel>().cast<ItemBaseModel>().toList();

    final views = [
      viewFor(CollectionType.tvshows, 'Shows', episodes),
      viewFor(CollectionType.movies, 'Movies', movies),
      viewFor(CollectionType.music, 'Music', audio),
      viewFor(CollectionType.books, 'Books', books),
    ].nonNulls.toList();

    // Keep the chosen library across a connectivity change where it still
    // exists, so going offline does not silently jump the user elsewhere.
    final previous = state.selectedViewModel;
    final selected = views.firstWhereOrNull((view) => view.id == previous?.id) ?? views.firstOrNull;

    state = state.copyWith(views: views, selectedViewModel: selected, genres: [], storeRows: []);

    if (selected == null) {
      state = state.copyWith(recommendations: [], favourites: []);
      return;
    }

    _buildOfflineRows(selected);
  }

  /// Rows for one offline view, from the items it already holds.
  void _buildOfflineRows(ViewModel view) {
    _rowsShownFor = null;
    final items = view.recentlyAdded;
    bool started(ItemBaseModel item) => item.userData.progress > 0 && !item.userData.played;

    state = state.copyWith(
      recommendations: [
        RecommendedModel(name: const Continue(), posters: items.where(started).toList()),
        RecommendedModel(
          name: const Latest(),
          posters: items.where((item) => !started(item)).toList(),
        ),
      ]..removeWhere((element) => element.posters.isEmpty),
      favourites: items.where((item) => item.userData.isFavourite).toList(),
      genres: [],
      storeRows: [],
    );
  }

  /// Picks [viewModel]. Its rows from the last time it was shown come with
  /// it, where there are some; see [remembers].
  Future<void> selectLibrary(ViewModel viewModel) async {
    final remembered = _rowsShownFor == viewModel.id ? null : _remembered.peek(viewModel.id) ?? _keptRows(viewModel.id);
    if (remembered == null) {
      state = state.copyWith(selectedViewModel: viewModel);
    } else {
      state = state.copyWith(
        selectedViewModel: viewModel,
        recommendations: remembered.recommendations,
        favourites: remembered.favourites,
        genres: remembered.genres,
        storeRows: remembered.store,
      );
      _rowsShownFor = viewModel.id;
      _remember(viewModel.id, remembered);
    }
    // Its whole library already in memory: the rows it makes of itself, on
    // the same frame.
    if (_snapshots.peekList(viewModel.id) case final list?) _showStoreRows(viewModel, list);
  }

  /// [viewModel] opened from the side bar, which shows it on the Library tab:
  /// it is the library the tab is on from now, its card the one marked, and
  /// Back from it lands on its rows rather than another library's.
  ///
  /// Not one the tab lists (a filter, Live TV): the tab is left as it was.
  void pickFromShortcut(ViewModel viewModel) {
    if (state.selectedViewModel == viewModel) return;
    // Before the tab has been opened its first load picks this one.
    if (state.views.isEmpty) {
      state = state.copyWith(selectedViewModel: viewModel);
      return;
    }
    if (!state.views.contains(viewModel)) return;
    selectLibrary(viewModel);
    // Its rows come in behind the library's own page, which is on top.
    fetchAllLibraries().ignore();
  }

  /// Whether picking [viewModel] shows rows straight away: the ones it had
  /// the last time it was on screen this session, to be asked for again
  /// behind them.
  ///
  /// Every switch used to start from nothing: the rows of the library left
  /// behind stayed on screen, dimmed under a spinner, until the server had
  /// answered for the new one - going back and forth between two libraries
  /// waited the whole round trip every time, and dealt their genre rows anew.
  ///
  /// Or the ones it had the last time the server answered for it, in an
  /// earlier session, once they have been read (see [LibraryCache]).
  bool remembers(ViewModel viewModel) =>
      _remembered.containsKey(viewModel.id) ||
      (_snapshots.peekRows(viewModel.id) != null) ||
      (_snapshots.peekList(viewModel.id)?.complete ?? false);

  /// Whether the rows on screen are [viewModel]'s: its own from this
  /// session, from last time, or fresh.
  bool showsRowsOf(ViewModel viewModel) => _rowsShownFor == viewModel.id;

  /// The libraries whose genre rows have been dealt by the server this
  /// session. Last session's, shown from the snapshot, are dealt again.
  final Set<String> _genresDealt = {};

  /// The genres of a library whose rows are not on screen yet: they come
  /// under the ones there as the page nears its end. See [moreGenres].
  final Map<String, List<GenreItems>> _genresToCome = {};

  /// The libraries [moreGenres] is out for.
  final Set<String> _dealingMore = {};

  /// The rows of the libraries shown this session, the most recent last.
  final _remembered = RecentCache<String, _LibraryRows>(_rememberedLibraries);

  /// The library whose rows are the ones in state, if they are one library's.
  String? _rowsShownFor;

  void _remember(String libraryId, _LibraryRows rows) => _remembered[libraryId] = rows;

  /// Puts what came back for [view] on screen, over the rows it already has
  /// there - or, when another library's rows are still showing, over its own
  /// from last time or none: one library's rows never sit beside another's.
  ///
  /// [fromServer]: the server's answer, which the device's guess at the same
  /// rows does not go back over (see [_showStoreRows]).
  void _show(
    ViewModel view, {
    List<RecommendedModel>? recommendations,
    List<ItemBaseModel>? favourites,
    List<RecommendedModel>? genres,
    List<RecommendedModel>? store,
    bool fromServer = false,
  }) {
    if (_pickedOtherThan(view)) return;
    final base = _rowsOf(view);
    final _LibraryRows rows = (
      recommendations: recommendations ?? base.recommendations,
      favourites: favourites ?? base.favourites,
      genres: genres ?? base.genres,
      store: store ?? base.store,
    );
    state = state.copyWith(
      recommendations: rows.recommendations,
      favourites: rows.favourites,
      genres: rows.genres,
      storeRows: rows.store,
    );
    _rowsShownFor = view.id;
    _peeked = null;
    _remember(view.id, rows);
    if (genres != null) {
      _genresDealt.add(view.id);
      _genresToCome.remove(view.id);
    }
    if (fromServer) {
      final answered = _serverAnswered[view.id] ??= {};
      if (recommendations != null) answered.add(_ServerPart.recommendations);
      if (favourites != null) answered.add(_ServerPart.favourites);
    }
    // A fresh answer among them: kept for next time.
    _snapshots.saveRows(
      view.id,
      recommendations: rows.recommendations,
      favourites: rows.favourites,
      genres: rows.genres,
      store: rows.store,
    );
  }

  Future<Response?> loadLibrary(ViewModel viewModel) async {
    // Offline the views already carry their items in memory, so the rows are
    // rebuilt from those rather than going back to the database - re-reading
    // it here doubled the cost of every library switch.
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      _buildOfflineRows(viewModel);
      return null;
    }
    _rowsLoadedFor = viewModel.id;
    // All asked for at once, so none waits for another to go out, and put on
    // screen from the top down: the favourites are often back before the
    // recommendations, and a row that landed first was pushed down the page
    // by the ones arriving over it.
    final recommendations = _settled(_recommendationsOf(viewModel));
    final favourites = _settled(_favouritesOf(viewModel));
    final genres = _settled(_genresOf(viewModel));

    // One part failing is that part missing; the failure is still the load's.
    (Object, StackTrace)? failure;
    T? take<T>((T?, Object?, StackTrace?) result) {
      final (value, error, stackTrace) = result;
      if (error != null) failure ??= (error, stackTrace ?? StackTrace.current);
      return value;
    }

    _show(viewModel, recommendations: take(await recommendations), fromServer: true);
    _show(viewModel, favourites: take(await favourites), fromServer: true);
    // Not waited for. The genre rows are the slowest part by far - a request
    // per genre, six at a time - and the bottom of the page. Waiting for them
    // kept the spinner up and the page dimmed for seconds after the rows
    // above were in, and another library could not be picked until then.
    // They arrive under what is there, and a missing one is a row missing.
    genres.then((result) {
      // Unless the rows have been let go of meanwhile (signed out), or the
      // library deals its own (see [_genresOf]).
      final dealt = result.$1;
      if (_rowsLoadedFor == null || dealt == null || _pickedOtherThan(viewModel)) return;
      _show(viewModel, genres: dealt.rows);
      _genresToCome[viewModel.id] = dealt.rest;
    }).ignore();
    if (failure case (final error, final stackTrace)) Error.throwWithStackTrace(error, stackTrace);
    return null;
  }

  /// Settles with the answer or the failure, so that a request failing while
  /// the ones above it are still awaited is not reported as unhandled.
  static Future<(T?, Object?, StackTrace?)> _settled<T>(Future<T> request) => request.then(
        (value) => (value, null, null),
        onError: (Object error, StackTrace stackTrace) => (null, error, stackTrace),
      );

  Future<void> loadResume(ViewModel viewModel) async {}

  /// Whether rows asked for [viewModel] came in after another library was
  /// picked. A switch starts the new library's rows at once, so the old
  /// library's slowest row can land after them and show under the new name.
  bool _pickedOtherThan(ViewModel viewModel) {
    final selected = state.selectedViewModel;
    return selected != null && selected.id != viewModel.id;
  }

  Future<List<RecommendedModel>> _recommendationsOf(ViewModel viewModel) async {
    RecommendedModel continueRecommendations = RecommendedModel(name: const Continue(), posters: []);
    RecommendedModel nextUpRecommendations = RecommendedModel(name: const NextUp(), posters: []);
    RecommendedModel latestRecommendations = RecommendedModel(name: const Latest(), posters: []);
    List<RecommendedModel> otherRecommendations = [];

    // All four started before any is waited for, so they overlap instead
    // of queueing behind one another.
    final resumeRequest = api.usersUserIdItemsResumeGet(
      parentId: viewModel.id,
      limit: kRowItemLimit,
      enableUserData: true,
      // The same shape the dashboard's rows hand over: with streams (inside
      // MediaSources), so the page an episode opens has its language pickers
      // on the first frame instead of a request later. See [DashboardNotifier].
      fields: rowItemFields(),
      enableImageTypes: [
        ImageType.primary,
        ImageType.banner,
        ImageType.screenshot,
        // A film on a wide card shows its landscape art, or failing that its
        // backdrop.
        ImageType.backdrop,
        ImageType.thumb,
      ],
      mediaTypes: [MediaType.video],
      enableTotalRecordCount: false,
    );
    final suggests =
        viewModel.collectionType == CollectionType.movies && _asksFor(viewModel, LibraryRowKeys.suggestions);
    final moviesRequest = suggests
        ? api.moviesRecommendationsGet(
            parentId: viewModel.id,
            categoryLimit: 6,
            fields: [
              ItemFields.overview,
              ItemFields.primaryimageaspectratio,
            ],
            itemLimit: kCategoryRowItemLimit,
          )
        : null;
    // Waited for last: another failing first is the failure.
    moviesRequest?.ignore();
    final nextUpRequest = api.showsNextUpGet(
      parentId: viewModel.id,
      limit: kRowItemLimit,
      imageTypeLimit: 1,
      // As above: the same shape as the dashboard's next-up row.
      fields: rowItemFields(),
      // One episode per show, the one you are part-way through where there is
      // one - what the combined row is built from, as on the dashboard. Shown
      // as a row of its own, the ones Continue already has are left out.
      enableResumable: true,
    );
    final latestRequest = api.usersUserIdItemsGet(
      parentId: viewModel.id,
      sortBy: [ItemSortBy.datelastcontentadded, ItemSortBy.datecreated, ItemSortBy.sortname],
      sortOrder: [SortOrder.descending],
      limit: kRowItemLimit,
      imageTypeLimit: 1,
      enableTotalRecordCount: false,
      includeItemTypes: viewModel.collectionType.itemKinds.expand((e) => e.dtoKind).toList(),
    );

    // The shows hidden from Next up are left out here as on the home page,
    // through the same filter.
    final hidden = ref.read(hiddenSeriesIdsProvider);
    final resume = await resumeRequest;
    _snapshots.remember(resume.body?.items);
    final resumed = resume.body?.items?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList() ?? [];
    continueRecommendations = RecommendedModel(
      name: const Continue(),
      posters: withoutHiddenSeries(resumed, hidden),
      type: null,
    );

    final nextUp = await nextUpRequest;
    final latest = await latestRequest;
    _snapshots
      ..remember(nextUp.body?.items)
      ..remember(latest.body?.items);
    latestRecommendations = RecommendedModel(
      name: const Latest(),
      posters: latest.body?.items?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList() ?? [],
      type: null,
    );

    final next = nextUp.body?.items?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList() ?? [];
    if (hidden.isNotEmpty) {
      ref.read(hiddenSeriesProvider.notifier).bringBackNewEpisodes([...resumed, ...next]).ignore();
    }
    nextUpRecommendations = RecommendedModel(
      name: const NextUp(),
      posters: withoutHiddenSeries(next, hidden),
      type: null,
    );

    final top = [
      continueRecommendations,
      nextUpRecommendations,
      latestRecommendations,
    ]..removeWhere((element) => element.posters.isEmpty);
    if (moviesRequest == null) return top;

    // The server takes its time over what it recommends from a large library.
    // Where there is nothing on screen yet, the rows above it go first.
    if (top.isNotEmpty && _rowsLoadedFor == viewModel.id && _rowsOf(viewModel).recommendations.isEmpty) {
      _show(viewModel, recommendations: top);
    }
    final response = await moviesRequest;
    for (final recommendation in response.body ?? const <RecommendationDto>[]) {
      _snapshots.remember(recommendation.items);
    }
    otherRecommendations = (response.body?.map(
              (e) => RecommendedModel.fromBaseDto(e, ref),
            ) ??
            [])
        .toList();

    return [
      ...top,
      ...otherRecommendations.where((element) => element.posters.isNotEmpty),
    ];
  }

  /// What a card in these rows asks for: its poster, and one backdrop and the
  /// logo for the page it opens. Only the poster, and the page opened with no
  /// artwork and the name written out, and then turned the name into the logo
  /// and the blank into a backdrop when its own request came back.
  static const _cardImageTypes = [ImageType.primary, ImageType.backdrop, ImageType.logo];

  Future<List<ItemBaseModel>> _favouritesOf(ViewModel viewModel) async {
    final response = await api.itemsGet(
      parentId: viewModel.id,
      isFavorite: true,
      recursive: true,
      limit: kRowItemLimit,
      includeItemTypes: viewModel.collectionType.itemKinds.expand((e) => e.dtoKind).toList(),
      enableImageTypes: _cardImageTypes,
      imageTypeLimit: 1,
      fields: [
        ItemFields.mediasourcecount,
        ItemFields.primaryimageaspectratio,
        ItemFields.overview,
      ],
      enableTotalRecordCount: false,
    );
    _snapshots.remember(response.body?.sources);

    return response.body?.items ?? [];
  }

  /// The page is near the last of its rows: the next genres' go under them.
  ///
  /// A library can have forty genres of sixty titles each, of which a page
  /// just opened shows two or three.
  Future<void> moreGenres() async {
    final view = state.selectedViewModel;
    final rest = view == null ? null : _genresToCome[view.id];
    if (view == null || rest == null || rest.isEmpty || _rowsShownFor != view.id || !_dealingMore.add(view.id)) return;
    try {
      final dealt = await _dealGenres(view, rest);
      // Dealt anew meanwhile, or another library picked: then they are still
      // to come when this one is back.
      if (!identical(_genresToCome[view.id], rest) || _rowsShownFor != view.id || _pickedOtherThan(view)) return;
      _show(view, genres: [..._rowsOf(view).genres, ...dealt.rows]);
      _genresToCome[view.id] = dealt.rest;
    } catch (_) {
      // Still to come: asked for again the next time the page gets there.
    } finally {
      _dealingMore.remove(view.id);
    }
  }

  /// The genre rows of [viewModel] and the genres left for [moreGenres], or
  /// null to keep the ones it has.
  Future<_DealtGenres?> _genresOf(ViewModel viewModel) async {
    if (!_asksFor(viewModel, LibraryRowKeys.genres)) return null;
    // These rows are asked for `sortBy: random`, so asking again deals a new
    // hand: a refresh meant only to catch up on what has been watched replaced
    // every genre row with a different set of films, which reads as the page
    // having been swapped for someone else's. It is also the most expensive
    // thing here - one request per genre, and a library can have forty. Once
    // per library and session - going back to a library keeps its hand too.
    if (_genresDealt.contains(viewModel.id) && (_remembered.peek(viewModel.id)?.genres.isNotEmpty ?? false)) {
      return null;
    }
    // A library kept whole deals its own, from what has been watched most:
    // no request per genre. See [_showStoreRows].
    if ((await _snapshots.loadList(viewModel))?.complete ?? false) return null;

    _genresToCome.remove(viewModel.id);
    final genres = await api.genresGet(
      sortBy: [ItemSortBy.sortname],
      sortOrder: [SortOrder.ascending],
      includeItemTypes:
          viewModel.collectionType == CollectionType.movies ? [BaseItemKind.movie] : [BaseItemKind.series],
      parentId: viewModel.id,
    );

    final filteredGenres = (genres.body?.items?.map(
              (item) => GenreItems(id: item.id ?? "", name: item.name ?? ""),
            ) ??
            [])
        .toList();

    // Rows from last time are on screen, and may be scrolled to: all of them
    // are replaced together, so the page does not end sooner than it did.
    return _dealGenres(viewModel, filteredGenres, all: _rowsOf(viewModel).genres.isNotEmpty);
  }

  /// The rows of the first of [genres] that have anything in them, or of
  /// [all], and the genres after those.
  Future<_DealtGenres> _dealGenres(ViewModel viewModel, List<GenreItems> genres, {bool all = false}) async {
    final rows = <RecommendedModel>[];
    var rest = genres;
    while (rest.isNotEmpty && (all || rows.isEmpty)) {
      rows.addAll(await _genreRowsOf(viewModel, rest.take(_genresAtOnce).toList()));
      rest = rest.skip(_genresAtOnce).toList();
    }
    return (rows: rows, rest: rest);
  }

  Future<List<RecommendedModel>> _genreRowsOf(ViewModel viewModel, List<GenreItems> genres) async {
    // A few at a time. A library can have forty genres, and forty requests
    // at once starved the rows above these of the connections they needed.
    final results = await genres.mapConcurrent(_genresAtOnce, (genre) async {
      final response = await api.itemsGet(
        parentId: viewModel.id,
        genreIds: [genre.id],
        limit: kCategoryRowItemLimit,
        recursive: true,
        includeItemTypes: viewModel.collectionType.itemKinds.expand((e) => e.dtoKind).toList(),
        enableImageTypes: _cardImageTypes,
        fields: [
          ItemFields.mediasourcecount,
          ItemFields.primaryimageaspectratio,
          ItemFields.overview,
        ],
        sortBy: [ItemSortBy.random],
        enableTotalRecordCount: false,
        imageTypeLimit: 1,
        sortOrder: [SortOrder.ascending],
      );
      final items = response.body?.items;
      _snapshots.remember(response.body?.sources);
      return items != null && items.isNotEmpty ? RecommendedModel(name: Other(genre.name), posters: items) : null;
    });

    return results.whereType<RecommendedModel>().toList();
  }

  void clear() {
    state = LibraryScreenModel();
    _remembered.clear();
    _genresDealt.clear();
    _genresToCome.clear();
    _serverAnswered.clear();
    _leftOut.clear();
    _peeked = null;
    _rowsShownFor = null;
    _rowsLoadedFor = null;
  }
}

/// Which of [LibraryRowKeys] one of the server's rows or the device's own is.
String libraryRowKeyOf(RecommendedModel row) => switch (row.name) {
  Continue() || NextUp() => LibraryRowKeys.carryOn,
  Latest() => LibraryRowKeys.latest,
  RecentlyPlayed() => LibraryRowKeys.played,
  HighlyRated() => LibraryRowKeys.rated,
  Other() => LibraryRowKeys.suggestions,
};

/// A library's rows, as [LibraryScreen] keeps them between visits.
typedef _LibraryRows = ({
  List<RecommendedModel> recommendations,
  List<ItemBaseModel> favourites,
  List<RecommendedModel> genres,
  List<RecommendedModel> store,
});

/// Genre rows, and the genres whose rows have not been asked for.
typedef _DealtGenres = ({List<RecommendedModel> rows, List<GenreItems> rest});

/// The parts of a library's rows the server answers for in one go.
enum _ServerPart { recommendations, favourites }

/// How many genres' rows are asked for at the same time.
const _genresAtOnce = 6;

/// How many libraries' rows are kept. Genre rows are the bulk of it - a row
/// per genre, sixty items each - so not every library of a large server.
const _rememberedLibraries = 4;
