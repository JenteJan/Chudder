import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/jellyfin/row_item_fields.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/models/views_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/row_limits.dart';

//Known supported collection types
const enableCollectionTypes = {
  CollectionType.movies,
  CollectionType.books,
  CollectionType.tvshows,
  CollectionType.homevideos,
  CollectionType.boxsets,
  CollectionType.playlists,
  CollectionType.photos,
  CollectionType.livetv,
  CollectionType.folders,
  CollectionType.music,
  CollectionType.musicvideos,
};

final viewsProvider = StateNotifierProvider<ViewsNotifier, ViewsModel>((ref) {
  return ViewsNotifier(ref);
});

/// A library, as far as asking for its rows goes.
typedef LibraryKey = ({String id, CollectionType type});

extension ViewModelLibraryKey on ViewModel {
  LibraryKey get libraryKey => (id: id, type: collectionType);
}

/// A library's Latest row, or why there is none.
typedef _LatestResult = (List<ItemBaseModel>? items, Object? error);

class ViewsNotifier extends StateNotifier<ViewsModel> {
  ViewsNotifier(this.ref) : super(ViewsModel()) {
    // The views can be written before a refresh of the account lands - when
    // the list came back first and no refresh was under way yet to wait for.
    // The order of the libraries and which of them have a row on the
    // dashboard come with that refresh, so they are applied again when it
    // changes them, from what is already here.
    ref.listen(
      userProvider.select((user) => (user?.userConfiguration?.orderedViews, user?.latestItemsExcludes)),
      (previous, next) {
        if (previous == null || state.views.isEmpty) return;
        if (listEquals(previous.$1, next.$1) && listEquals(previous.$2, next.$2)) return;
        final views = _applyLibraryOrdering(state.views);
        state = state.copyWith(views: views, dashboardViews: _dashboardViewsOf(views));
      },
    );
    ref.listen(clientSettingsProvider.select((value) => value.showAllCollectionTypes), (_, _) {
      // Nothing asked for yet: the first fetch reads it.
      if (_answered || _inFlight != null) _fetchAnew().ignore();
    });
  }

  /// Everything, asked for from now: one under way was asked for before what
  /// calls for this.
  Future<void> _fetchAnew() {
    final running = _inFlight;
    return running == null ? fetchViews() : running.then((_) => fetchViews());
  }

  /// Offline, every request answers "nothing" at once. A fetch that saw the
  /// app go offline or come back on its way holds some of those answers, so
  /// it is not written (see [_fetchViews]); one written while offline is asked
  /// for again once the server is back. Listened to from the first fetch on,
  /// which needs the connectivity state anyway.
  void _followConnectivity() {
    if (_followingConnectivity) return;
    _followingConnectivity = true;
    ref.listen(connectivityStatusProvider.select((value) => value == ConnectionState.offline), (_, offline) {
      _connectivityChanges++;
      if (offline || !_writtenOffline) return;
      // Not the fetch under way: it saw the change, and is not written.
      _fetchAnew().ignore();
    });
  }

  bool _followingConnectivity = false;

  /// Moves on whenever the app goes offline or comes back.
  int _connectivityChanges = 0;

  /// Whether the libraries on hand were written while offline.
  bool _writtenOffline = false;

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  HomeSnapshotStore get _snapshot => ref.read(homeSnapshotProvider);

  /// Whether the server has listed the libraries this session.
  bool _answered = false;

  /// Last session's libraries and their Latest rows, until the server has
  /// answered for this one's - see [DashboardNotifier.refresh], which reads
  /// the snapshot and hands this its part. [made] shares the models of things
  /// that are in more than one row.
  void applySnapshot(HomeSnapshot snapshot, Map<String, ItemBaseModel> made) {
    // Not over the server's answer; over a failed one, yes.
    if (_answered || snapshot.views.isEmpty) return;
    final byId = <String, ViewModel>{};
    for (final id in snapshot.views) {
      final dto = snapshot.items[id];
      if (dto == null) continue;
      byId[id] = ViewModel.fromBodyDto(dto, ref).copyWith(
        recentlyAdded: snapshot.models(snapshot.latest[id] ?? const [], made, ref),
      );
    }
    state = state.copyWith(
      views: [for (final id in snapshot.views) ?byId[id]],
      dashboardViews: [for (final id in snapshot.dashboardViews) ?byId[id]],
      // As the server's answer would: what waits for the Latest rows does
      // not wait for the server's.
      loaded: true,
      fromSnapshot: true,
    );
  }

  /// The Latest endpoint returns a mix for TV libraries: a multi-episode drop
  /// groups into its series or season, but a single new episode comes back as
  /// that episode. A "recently added" row on a shows library should show
  /// SHOWS — collapse every episode and season entry to its series, hydrated
  /// with the real series poster, keeping the recency order and deduping
  /// repeats.
  Future<List<ItemBaseModel>> _collapseEpisodesToSeries(List<ItemBaseModel> items) async {
    String? seriesIdOf(ItemBaseModel item) => switch (item) {
          EpisodeModel episode => episode.parentId,
          SeasonModel season => season.showId,
          _ => null,
        };
    final orderedIds = <String>[];
    // The set is only to ask whether the list already holds an id: `contains`
    // on the list is a scan, once per item, and these rows are longer now.
    final seen = <String>{};
    final bySeriesId = <String, ItemBaseModel>{};
    final seriesToFetch = <String>{};
    for (final item in items) {
      final seriesId = seriesIdOf(item);
      final id = seriesId ?? item.id;
      if (seen.add(id)) orderedIds.add(id);
      if (seriesId != null) {
        seriesToFetch.add(seriesId);
      } else {
        bySeriesId.putIfAbsent(id, () => item);
      }
    }
    if (seriesToFetch.isNotEmpty) {
      try {
        final response = await api.itemsGet(
          ids: seriesToFetch.toList(),
          imageTypeLimit: 1,
          enableTotalRecordCount: false,
          fields: [
            ItemFields.parentid,
            ItemFields.primaryimageaspectratio,
            ItemFields.overview,
          ],
        );
        for (final model in response.body?.items ?? <ItemBaseModel>[]) {
          bySeriesId[model.id] = model;
        }
        _snapshot.remember(response.body?.sources);
      } catch (_) {
        // Hydration failing shouldn't empty the row — fall through to
        // whatever entries resolved.
      }
    }
    return orderedIds.map((id) => bySeriesId[id]).nonNulls.toList();
  }

  /// The fetch that is under way, if one is.
  ///
  /// Three things ask for the views on the first frame - the scaffold, the
  /// drawer and the dashboard's own refresh - and each used to get its own
  /// round of requests: the views, then the latest items of every library,
  /// three times over. The `loading` flag was meant to stop that, but nothing
  /// ever set it. One fetch now serves every caller that arrives while it is
  /// in flight.
  Future<ViewsModel?>? _inFlight;

  ///
  /// Null when the account was switched on the way.
  Future<ViewsModel?> fetchViews() {
    final running = _inFlight;
    if (running != null) return running;
    late final Future<ViewsModel?> run;
    run = _fetchViews().whenComplete(() {
      if (identical(_inFlight, run)) _inFlight = null;
    });
    return _inFlight = run;
  }

  /// Moves on when the account goes: a fetch still under way is that
  /// account's, and neither its libraries nor its rows are the next one's.
  int _accountsLeft = 0;

  /// The Latest rows the server's [change] can move: those of the libraries
  /// it names, and any holding something it touches. Everything is fetched
  /// again where it does not say which libraries those are, or names one not
  /// known here - a new one.
  Future<void> fetchLatestFor(LibraryChange change) async {
    // One under way may have been asked for before the change.
    await _inFlight;
    if (!mounted) return;
    final known = {for (final view in state.views) view.id};
    if (!_answered ||
        !change.librariesKnown ||
        !known.containsAll(change.collectionFolders) ||
        change.updatedAny(known) ||
        change.removedAny(known)) {
      await fetchViews();
      return;
    }
    if (inOfflineBlip(ref)) {
      _lastFetchAnswered = false;
      return;
    }
    final changes = _connectivityChanges;
    final fetches = _fetches;
    final showAllCollections = ref.read(clientSettingsProvider).showAllCollectionTypes;
    final latest = <String, List<ItemBaseModel>?>{};
    await Future.wait([
      for (final view in state.views)
        if (!_excludedFromLatest(view.id) &&
            (change.contentsChangedIn([view.id]) || change.touches(view.recentlyAdded.map((item) => item.id))))
          _guarded(_fetchLatest(view.libraryKey, showAllCollections)).then((result) {
            final (items, error) = result;
            // The row stays as it was, and Home does not take it for new.
            error == null ? latest[view.id] = items : _lastFetchAnswered = false;
          }),
    ]);
    // Gone offline on the way, or everything asked for since: that is newer.
    if (!mounted || latest.isEmpty || changes != _connectivityChanges || fetches != _fetches) return;
    List<ViewModel> updated(List<ViewModel> views) => [
          for (final view in views)
            latest.containsKey(view.id) ? view.copyWith(recentlyAdded: latest[view.id]) : view,
        ];
    state = state.copyWith(views: updated(state.views), dashboardViews: updated(state.dashboardViews));
    _snapshot.scheduleWrite();
  }

  /// Moves on with every fetch of everything.
  int _fetches = 0;

  /// The libraries of the fetch under way, once the server has listed them.
  Completer<List<ViewModel>>? _listed;

  /// The libraries the dashboard draws, as soon as they are known.
  ///
  /// While a fetch is under way this is done when the list of libraries is
  /// back - one round trip - rather than when every library's Latest row is,
  /// and its views carry no rows. The dashboard only needs to know which
  /// libraries there are to decide what else to ask for, and waiting for the
  /// Latest rows as well kept the whole top of the page behind them. With no
  /// fetch under way it is what is already known. Never fails.
  Future<List<ViewModel>> dashboardViewList() => _listed?.future ?? Future.value(state.dashboardViews);

  bool _excludedFromLatest(String id) => ref.read(userProvider)?.latestItemsExcludes.contains(id) == true;

  /// Where the dashboard's libraries are remembered for the signed-in account.
  String? get _rememberedKey {
    final user = ref.read(userProvider);
    if (user == null) return null;
    return 'dashboardLibraries.${user.credentials.serverId}.${user.id}';
  }

  /// The libraries the dashboard is most likely to have: the ones it has now,
  /// or before any are known this session, the ones it had the last time it
  /// was open for this account. Null when there is nothing to go on.
  ///
  /// A guess, for asking for rows before the list of libraries comes back;
  /// whatever is shown is still decided by [dashboardViewList]. The libraries
  /// of an account seldom change, and the list is a round trip - on a remote
  /// connection the largest single wait before the rows can even be asked for.
  List<LibraryKey>? get likelyDashboardLibraries {
    if (state.dashboardViews.isNotEmpty) return state.dashboardViews.map((view) => view.libraryKey).toList();
    final key = _rememberedKey;
    if (key == null) return null;
    try {
      final remembered = ref.read(sharedPreferencesProvider).getString(key);
      if (remembered == null) return null;
      return [
        for (final library in (jsonDecode(remembered) as List).cast<Map<String, dynamic>>())
          (
            id: library['id'] as String,
            type: CollectionType.values
                .firstWhere((type) => type.value == library['type'], orElse: () => CollectionType.folders),
          ),
      ];
    } catch (_) {
      return null;
    }
  }

  void _rememberDashboardLibraries(List<ViewModel> views) {
    final key = _rememberedKey;
    if (key == null) return;
    try {
      final preferences = ref.read(sharedPreferencesProvider);
      final libraries = jsonEncode([
        for (final view in views) {'id': view.id, 'type': view.collectionType.value},
      ]);
      if (preferences.getString(key) != libraries) preferences.setString(key, libraries);
    } catch (_) {}
  }

  /// Whether everything asked for since the last whole answer was answered.
  /// Where it was not, a row can be behind what the server has said since.
  bool get lastFetchAnswered => _lastFetchAnswered;
  bool _lastFetchAnswered = false;

  Future<ViewsModel?> _fetchViews() async {
    _lastFetchAnswered = false;
    _fetches++;
    // Offline every request answers "nothing" at once, and for a moment
    // offline that would empty the libraries and their rows; see
    // [kOfflineLayoutDelay].
    _followConnectivity();
    if (inOfflineBlip(ref)) return state;
    final changes = _connectivityChanges;
    final account = _accountsLeft;
    bool sameAccount() => mounted && account == _accountsLeft;
    final listed = _listed = Completer<List<ViewModel>>();
    try {
      final showAllCollections = ref.read(clientSettingsProvider.select((value) => value.showAllCollectionTypes));
      // The Latest rows of the libraries there probably are go out with the
      // request for the list rather than after it. One that turns out to be
      // gone, or of another type, is not used; one that is new is asked for
      // once the list is back. Not while offline: they would only fail.
      final guessed = <String, (CollectionType, Future<_LatestResult>)>{
        if (ref.read(connectivityStatusProvider) != ConnectionState.offline)
          for (final library in (state.views.isNotEmpty
                  ? state.views.map((view) => view.libraryKey).toList()
                  : likelyDashboardLibraries) ??
              const <LibraryKey>[])
            if (!_excludedFromLatest(library.id))
              library.id: (library.type, _guarded(_fetchLatest(library, showAllCollections))),
      };
      // A refusal is not "no libraries": read that way, an error status
      // emptied every Latest row. It fails the fetch and keeps them instead.
      final listedItems = (await api.usersUserIdViewsGet()).bodyOrThrow.items;
      if (!sameAccount()) {
        listed.complete(const []);
        return null;
      }
      _snapshot.remember(listedItems);
      final createdViews = listedItems?.map((e) => ViewModel.fromBodyDto(e, ref)).where((element) {
        return showAllCollections ? true : enableCollectionTypes.contains(element.collectionType);
      }).toList();

      List<ViewModel> newList = [];
      var allAnswered = true;

      if (createdViews != null) {
        // Every library's Latest row goes out now, before a refresh of the
        // account that may be under way has landed: which libraries are left
        // out comes from the stored account, and is checked again below.
        final latest = <String, Future<_LatestResult>>{
          for (final view in createdViews)
            if (!_excludedFromLatest(view.id))
              view.id: switch (guessed[view.id]) {
                (final type, final request) when type == view.collectionType => request,
                _ => _guarded(_fetchLatest(view.libraryKey, showAllCollections)),
              },
        };

        // The order of the libraries is part of the user's configuration, which
        // is not stored between launches. Waiting for it here rather than before
        // the list is asked for costs nothing when it is already back.
        await ref.read(userProvider.notifier).informationSettled;
        if (!listed.isCompleted) listed.complete(_dashboardViewsOf(createdViews));

        newList = await Future.wait(createdViews.map((e) async {
          final pending = latest[e.id] ??
              (_excludedFromLatest(e.id) ? null : _guarded(_fetchLatest(e.libraryKey, showAllCollections)));
          if (pending == null) return e;
          final (recentModels, error) = await pending;
          if (error != null) {
            // One library that fails keeps what its row had, and the others
            // are renewed all the same.
            allAnswered = false;
            for (final view in state.views) {
              if (view.id == e.id) return e.copyWith(recentlyAdded: view.recentlyAdded);
            }
            return e;
          }
          return e.copyWith(recentlyAdded: recentModels);
        }));
      } else {
        await ref.read(userProvider.notifier).informationSettled;
      }

      if (!sameAccount()) {
        if (!listed.isCompleted) listed.complete(const []);
        return null;
      }

      // Gone offline or back on the way: some of what came back is that
      // "nothing".
      if (changes != _connectivityChanges) {
        if (!listed.isCompleted) listed.complete(state.dashboardViews);
        if (mounted && !state.loaded) state = state.copyWith(loaded: true);
        return state;
      }

      state = state.copyWith(
          views: _applyLibraryOrdering(newList),
          dashboardViews: _dashboardViewsOf(newList),
          loading: false,
          loaded: true,
          fromSnapshot: false);
      _answered = true;
      _lastFetchAnswered = allAnswered;
      _writtenOffline = ref.read(connectivityStatusProvider) == ConnectionState.offline;
      if (!listed.isCompleted) listed.complete(state.dashboardViews);
      if (createdViews != null) {
        _rememberDashboardLibraries(state.dashboardViews);
        _snapshot.scheduleWrite();
      }
      return state;
    } catch (e) {
      if (!sameAccount()) {
        if (!listed.isCompleted) listed.complete(const []);
        return null;
      }
      if (!listed.isCompleted) listed.complete(state.dashboardViews);
      // Asked for and answered, if only with a failure: what waits for the
      // Latest rows waits no more.
      if (mounted && !state.loaded) state = state.copyWith(loaded: true);
      return state.copyWith(loading: false);
    } finally {
      if (identical(_listed, listed)) _listed = null;
    }
  }

  /// The libraries with a row on the dashboard, in the user's order.
  List<ViewModel> _dashboardViewsOf(List<ViewModel> views) => _applyLibraryOrdering(
      views.where((element) => !(ref.read(userProvider)?.latestItemsExcludes.contains(element.id) ?? true)).toList());

  /// Settles with the answer or the failure, so that a failing request that
  /// nobody is awaiting yet is not reported as unhandled.
  static Future<_LatestResult> _guarded(Future<List<ItemBaseModel>?> request) =>
      request.then((value) => (value, null), onError: (Object error) => (null, error));

  Future<List<ItemBaseModel>?> _fetchLatest(LibraryKey e, bool showAllCollections) async {
    final recents = await api.usersUserIdItemsLatestGet(
      parentId: e.id,
      imageTypeLimit: 1,
      limit: kCategoryRowItemLimit,
      includeItemTypes: (e.type == CollectionType.books && !showAllCollections) ? [BaseItemKind.book] : null,
      enableImageTypes: [
        ImageType.primary,
        ImageType.backdrop,
        ImageType.thumb,
        // Without this the server returns no logo tag at all, and a detail
        // page opened from one of these cards has no logo to show. It draws
        // the name as text instead, then swaps the text for the logo when
        // its own request comes back - the largest thing on the page
        // changing shape a moment after it was read. The rows beside this
        // one have always asked for it.
        ImageType.logo,
      ],
      fields: rowItemFields([
        ItemFields.candelete,
        ItemFields.candownload,
        // Genres belong to the item, and a page opened from here otherwise
        // waits on a request for something the card could have carried.
        ItemFields.genres,
      ]),
    );
    // A refusal fails like a dropped connection does, rather than standing
    // for a library with nothing new in it.
    final recentItems = recents.bodyOrThrow;
    _snapshot.remember(recentItems);
    var recentModels = recentItems.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList();
    if (e.type == CollectionType.tvshows) {
      recentModels = await _collapseEpisodesToSeries(recentModels);
    }
    return recentModels;
  }

  List<ViewModel> _applyLibraryOrdering(List<ViewModel> views) {
    final orderedViews = ref.read(userProvider)?.userConfiguration?.orderedViews ?? [];
    if (orderedViews.isEmpty) return views;

    final viewMap = {for (var v in views) v.id: v};
    final ordered = <ViewModel>[];

    for (final id in orderedViews) {
      final view = viewMap.remove(id);
      if (view != null) ordered.add(view);
    }
    ordered.addAll(viewMap.values);
    return ordered;
  }

  void clear() {
    _fetches++;
    _accountsLeft++;
    _inFlight = null;
    _listed = null;
    _answered = false;
    _lastFetchAnswered = false;
    state = ViewsModel();
  }
}
