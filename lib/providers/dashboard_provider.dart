import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;

import 'package:chopper/chopper.dart' show ChopperHttpException, Response;
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart';

import 'package:chudder/jellyfin/row_item_fields.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/home_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/book_model.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/items/item_prefetch_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/live_tv_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/util/continue_row.dart';
import 'package:chudder/util/hidden_series.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/row_limits.dart';

final dashboardProvider = StateNotifierProvider<DashboardNotifier, HomeModel>((ref) {
  return DashboardNotifier(ref);
});

class DashboardNotifier extends StateNotifier<HomeModel> {
  DashboardNotifier(this.ref) : super(HomeModel()) {
    // Every row here comes from a server query, so the whole screen has to be
    // rebuilt when the server comes or goes. Without this, going offline left
    // a dashboard full of posters that cannot be opened - the state was
    // fetched while online and nothing re-ran once the screen was no longer
    // the one being looked at.
    //
    // Only crossing into or out of offline counts. The state starts out as
    // mobile and the first probe moves it to wifi or ethernet on nearly every
    // launch, which used to start a fetch before the libraries were known: a
    // Continue row of next-up episodes only, and - since a fetch under way
    // turned every other caller away - often the one the dashboard asked for
    // itself thrown out with it. Which kind of network carries the server
    // says nothing about what is on it.
    //
    // Offline only turns the rows into the downloads once it has lasted
    // [kOfflineLayoutDelay]: a probe that calls the server gone for a few
    // seconds on a lossy network, or the server restarting, used to swap the
    // row to carry on with for the downloads - often none at all - and back.
    // Until then the server's rows stay up, and nothing is asked for (offline
    // every request answers "nothing" at once, see [JellyService]).
    ref.listen(connectivityStatusProvider, (previous, next) {
      if ((previous == ConnectionState.offline) == (next == ConnectionState.offline)) return;
      // What is under way was asked for on the other side of the change; its
      // answer is no longer wanted, and nobody should have to wait for it.
      _generation++;
      _inFlight = null;
      if (next == ConnectionState.offline) {
        // With nothing of the server's up to keep - a start with no server -
        // the downloads need not wait.
        if (!_serverRowsUp) fetchNextUpAndResume().ignore();
        return;
      }
      // Back online, the server's last rows go up again at once rather than
      // after the round trip, and are then asked for again.
      _putBackServerRows();
      fetchNextUpAndResume().ignore();
    });
    ref.listen(settledOfflineProvider, (previous, offline) {
      if (!offline) return;
      _keepServerRows();
      _generation++;
      _inFlight = null;
      fetchNextUpAndResume().ignore();
    });

    // The rows were built for the libraries known when they were fetched, and
    // those can be none at all: coming back online after starting offline,
    // the fetch above goes out at once, before anything has asked for the
    // libraries again, and a refresh that asks for them meanwhile shares that
    // fetch. While the dashboard waited for the libraries before asking for
    // any rows this could not happen. So the rows are fetched again once the
    // libraries turn out to call for other kinds of rows than the ones they
    // were built for: a film you are part-way through does not stay away
    // behind next-up episodes until the next pull.
    ref.listen(viewsProvider.select((views) => views.dashboardViews), (previous, next) {
      final builtFor = _rowsBuiltFor;
      // Offline rows, or a fetch that has not looked at the libraries yet and
      // will see these when it does.
      if (builtFor == null || builtFor == _rowKindsOf(next.map((view) => view.collectionType))) return;
      _generation++;
      _inFlight = null;
      fetchNextUpAndResume().ignore();
    });

    ref.listen(userDataUpdatesProvider, (previous, next) => _applyUserData(next));

    // A show hidden leaves the rows at once; one put back - here, on another
    // device, or by itself for a new episode - is only in the server's rows,
    // which are asked for again.
    ref.listen(hiddenSeriesIdsProvider, (previous, next) {
      if (previous != null && next.containsAll(previous)) {
        state = state;
      } else {
        refetchContinue().ignore();
      }
    });

    // What comes after something just played - the next episode, a film now
    // finished leaving Continue watching - is the server's to say, and it
    // can only say so once it has the stop report. Until then the rows only
    // moved their progress bars, and the new next-up episode waited for a
    // pull or a restart. A fetch already under way was asked before the
    // server knew, so it is not joined but replaced.
    ref.listen(playbackStoppedProvider, (previous, next) {
      if (next == null) return;
      next.reported.then((_) {
        if (!mounted) return;
        refetchContinue().ignore();
      });
    });

    // How far back shows are asked for: only the server has the others.
    ref.listen(clientSettingsProvider.select((settings) => settings.nextUpWindow), (previous, next) => _refetchSoon());

    // Rows put back on Home were not asked for while they were off it.
    ref.listen(
      homeRowsProvider.select((rows) => (rows.shows(HomeRowKeys.genres), rows.shows(HomeRowKeys.suggestions))),
      (was, now) {
        if ((now.$1 && !_genresLoaded) || (now.$2 && !_suggestionsLoaded)) {
          if (!_browseLoaded) return;
          _browseLoaded = false;
          fetchBrowseRows().ignore();
        }
      },
    );

    // Which half-watched episodes the row keeps is decided from what is here
    // already; a change of the setting needs no trip to the server.
    ref.listen(homeSettingsProvider.select((settings) => settings.continueEpisodes), (previous, next) {
      state = state.copyWith(
        continueWatching: combineContinueRow(
          state.nextUp,
          [...state.resumeVideo, ...state.resumeAudio, ...state.resumeBooks],
          episodes: next,
          showsPlayedAt: _showsPlayedAt,
        ),
      );
    });
  }

  ContinueEpisodes get _continueEpisodes => ref.read(homeSettingsProvider).continueEpisodes;

  /// Every state goes through the one filter of hidden shows (see
  /// [withoutHiddenSeries]): the server's rows, last session's and the
  /// downloads' alike. A hidden show in the rows as they came is looked at for
  /// a new episode, which brings it back.
  @override
  set state(HomeModel value) {
    final hidden = ref.read(hiddenSeriesIdsProvider);
    if (hidden.isNotEmpty) {
      ref.read(hiddenSeriesProvider.notifier).bringBackNewEpisodes([...value.resumeVideo, ...value.nextUp]).ignore();
    }
    super.state = value.withoutHidden(hidden);
  }

  /// The rows to carry on with, asked for again now - after something here
  /// changed what the server will answer (a resume point cleared, a show put
  /// back). A fetch under way was asked before that, so it is replaced.
  Future<void> refetchContinue() {
    _generation++;
    _inFlight = null;
    return fetchNextUpAndResume();
  }

  /// When each show was last watched, from its most recently played episode:
  /// where a Next up episode never started goes among the films.
  Map<String, DateTime> _showsPlayedAt = const {};

  /// Counts the fetches of the Continue rows: play dates that come in late
  /// are for the rows of their own fetch only.
  int _continueRound = 0;

  /// How long the rows wait for the play dates once everything else is in. The
  /// server goes through every episode for them, and they only say the order.
  static const _playDatesPatience = Duration(milliseconds: 400);

  /// How many cards of the Continue row have what their page needs fetched
  /// before anyone goes there. Each is asked for once in a session.
  static const _cardsReadied = 3;

  /// The same, for the libraries' own Continue rows.
  Map<String, DateTime> get showsPlayedAt => _showsPlayedAt;

  /// Due shortly after something was marked or watched that moves what is
  /// next; see [_refetchSoon].
  Timer? _refetch;

  /// The rows asked for again in a moment, once for a batch of changes. An
  /// episode marked as watched left the row, and the one after it only came
  /// with the next refresh, up to two minutes later.
  void _refetchSoon() {
    _refetch?.cancel();
    _refetch = Timer(const Duration(milliseconds: 300), () {
      if (mounted) refetchContinue().ignore();
    });
  }

  @override
  void dispose() {
    _refetch?.cancel();
    super.dispose();
  }

  /// Which kinds of rows the last fetch from the server asked for, once it knew
  /// the libraries; null while offline or while a fetch has not got that far.
  _RowKinds? _rowsBuiltFor;

  /// The songs of the music that is on, and the albums they are on: the server
  /// names what a song is in along with the song. Empty with anything else on.
  Set<String> _playingMusic() {
    final playing = ref.read(playBackModel);
    if (playing == null || playing.item is! AudioModel) return const {};
    return {
      for (final song in [playing.item, ...playing.nextUpQueue, ...playing.queue])
        if (song is AudioModel) ...{song.id, ?song.albumId, ?song.parentId},
    };
  }

  /// Progress the server has just reported, on the cards that are showing it.
  ///
  /// What belongs in these rows, and in what order, is still worked out by
  /// [fetchNextUpAndResume] - this only keeps what the cards say about the
  /// things already in them from waiting on the next fetch.
  void _applyUserData(UserDataUpdate? update) {
    if (update == null) return;

    // Watched or not is what decides which episode is next, and that is the
    // server's to say. For something in no row here - an episode marked on
    // its show's page - there is no telling whether it changed.
    if (_continueAnswered) {
      final shown = {
        for (final item in [
          ...state.resumeVideo,
          ...state.resumeAudio,
          ...state.resumeBooks,
          ...state.nextUp,
          ...state.continueWatching,
        ])
          item.id: item.userData.played,
      };
      final moved = {
        for (final entry in update.byId.entries)
          if (shown[entry.key] != entry.value.played) entry.key,
      };
      // A song moves none of these rows: with music on, every one that ended
      // had them all fetched again.
      if (moved.isNotEmpty && !_playingMusic().difference(shown.keys.toSet()).containsAll(moved)) _refetchSoon();
    }

    // One pass per row, and the same list back when the update says nothing
    // about anything in it. A row is a hundred items now and there are as many
    // rows as libraries, so walking each of them twice - once to ask whether
    // to bother, once to rebuild - is worth not doing on every push.
    List<ItemBaseModel> applied(List<ItemBaseModel> items) {
      List<ItemBaseModel>? changed;
      for (var index = 0; index < items.length; index++) {
        final data = update[items[index].id];
        if (data == null) continue;
        // Mentioned is not the same as changed. The server names every item it
        // touched, and most of the time it is saying what the card already
        // shows - so rewriting it would replace the row for nothing, and a
        // replaced row is a rebuilt card.
        if (items[index].userData == data) continue;
        changed ??= List<ItemBaseModel>.of(items);
        changed[index] = items[index].copyWith(userData: data);
      }
      return changed ?? items;
    }

    final resumeVideo = applied(state.resumeVideo);
    final resumeAudio = applied(state.resumeAudio);
    final resumeBooks = applied(state.resumeBooks);
    final nextUp = applied(state.nextUp);
    final continueWatching = applied(state.continueWatching);

    // Untouched rows come back as the very list that went in, so this is the
    // "nothing here changed" test as well.
    if (identical(resumeVideo, state.resumeVideo) &&
        identical(resumeAudio, state.resumeAudio) &&
        identical(resumeBooks, state.resumeBooks) &&
        identical(nextUp, state.nextUp) &&
        identical(continueWatching, state.continueWatching)) {
      return;
    }

    // The order goes with the dates: what was played just now moves to the
    // front at once, and what was played to its end leaves the row, rather
    // than both waiting for the rows to be fetched again.
    for (final item in [...resumeVideo, ...nextUp]) {
      final played = update[item.id]?.lastPlayed;
      if (item is EpisodeModel && item.parentId != null && played != null) {
        final known = _showsPlayedAt[item.parentId!];
        if (known == null || played.isAfter(known)) _showsPlayedAt = {..._showsPlayedAt, item.parentId!: played};
      }
    }
    bool finished(ItemBaseModel item) =>
        update[item.id] != null && item.userData.played && item.userData.progress == 0;
    final reordered = combineContinueRow(
      nextUp.where((item) => !finished(item)).toList(),
      [...resumeVideo, ...resumeAudio, ...resumeBooks].where((item) => !finished(item)).toList(),
      episodes: _continueEpisodes,
      showsPlayedAt: _showsPlayedAt,
    );

    state = state.copyWith(
      resumeVideo: resumeVideo,
      resumeAudio: resumeAudio,
      resumeBooks: resumeBooks,
      nextUp: nextUp,
      continueWatching: reordered,
    );
  }

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  HomeSnapshotStore get _snapshot => ref.read(homeSnapshotProvider);

  /// Whether this account's snapshot has been asked for; see [_restoreSnapshot].
  bool _snapshotAsked = false;

  /// Whether the banner's own things are last session's, to be dealt again
  /// even where a deal is kept for the session.
  bool _bannerFromSnapshot = false;

  /// Whether the rows to carry on with have been answered for this session -
  /// by the server, or by the downloads offline. A failed answer leaves the
  /// snapshot welcome: a server that cannot be reached is no reason for an
  /// empty page.
  bool _continueAnswered = false;

  /// The refresh under way, if there is one; see [refresh].
  Future<void>? _refreshing;

  /// Everything on the dashboard, at once. Whoever asks while a refresh is
  /// under way shares it - the home shell starts the first one a frame before
  /// the dashboard is there to ask.
  ///
  /// All at once. This used to be a queue - the account, then the libraries
  /// and every library's Latest row, then Continue and Next up, then the
  /// browse rows - and the top of the page came last, four round trips in,
  /// although none of it needs the rows before it. What does depend on
  /// something (which libraries there are, their order) waits for just that
  /// inside the providers, not for everything ahead of it here.
  Future<void> refresh() {
    final running = _refreshing;
    if (running != null) return running;
    _restoreSnapshot();
    final run = _refresh();
    _refreshing = run;
    run.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_refreshing, run)) _refreshing = null;
    });
    return run;
  }

  Future<void> _refresh() async {
    // The first two are guarded individually. Both need the server, and
    // offline the first one throws - which used to take the dashboard's own
    // fetch with it, so the screen never even tried to build itself out of
    // what is downloaded and simply stayed empty. Neither is required for the
    // rows.
    final information = _ignoreFailure(ref.read(userProvider.notifier).updateInformation());
    final views = _ignoreFailure(ref.read(viewsProvider.notifier).fetchViews());
    final rows = fetchNextUpAndResume();
    final labels = _ignoreFailure(ref.read(labelItemsProvider.notifier).refreshHome());
    // Not awaited. The genre and suggestion rows are the slowest thing on the
    // page and sit under everything else, so the refresh is done without them
    // and they arrive when they arrive.
    fetchBrowseRows().ignore();
    await information;
    await labels;
    await views;
    await rows;
  }

  /// Puts last session's rows up while the server is asked for this one's:
  /// once per account, and only where nothing fresher has landed by the time
  /// the file is read. Not awaited by anything - a slow disk only means the
  /// page waits for the server, as it did before there was a snapshot.
  ///
  /// Not while offline: the page is then made of the downloads, and server
  /// rows standing in for them would pass for ones that can be opened.
  void _restoreSnapshot() {
    if (_snapshotAsked) return;
    _snapshotAsked = true;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
    final generation = _generation;
    _snapshot.restore().then((snapshot) {
      if (!mounted) return;
      if (snapshot == null || generation != _generation) return ref.read(labelRememberedProvider.notifier).set(const {});
      if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
      // The libraries and their Latest rows, and the rows above them, in the
      // same frame: the page is drawn once, whole.
      final made = <String, ItemBaseModel>{};
      ref.read(viewsProvider.notifier).applySnapshot(snapshot, made);
      _applySnapshot(snapshot, made);
    });
  }

  void _applySnapshot(HomeSnapshot snapshot, Map<String, ItemBaseModel> made) {
    List<ItemBaseModel> row(String name) => snapshot.models(snapshot.home[name] ?? const [], made, ref);
    var next = state;
    if (!_continueAnswered) {
      next = next.copyWith(
        resumeVideo: row('resumeVideo'),
        resumeAudio: row('resumeAudio'),
        resumeBooks: row('resumeBooks'),
        nextUp: row('nextUp'),
        continueWatching: row('continueWatching'),
        // Counts as the top of the page having had its answer: nothing under
        // it waits for the server - see [HomeModel.continueLoaded].
        continueLoaded: true,
        fromSnapshot: true,
      );
    }
    final bannerSource = HomeCarouselSettings.values.asNameMap()[snapshot.bannerSource];
    if (state.bannerSource == null && bannerSource != null) {
      _bannerFromSnapshot = true;
      next = next.copyWith(bannerItems: row('banner'), bannerSource: bannerSource);
    }
    if (state.genres.isEmpty && state.suggestions.isEmpty) {
      next = next.copyWith(
        genres: snapshot.genres.map((row) => row.toModel((ids) => snapshot.models(ids, made, ref))).nonNulls.toList(),
        suggestions:
            snapshot.suggestions.map((row) => row.toModel((ids) => snapshot.models(ids, made, ref))).nonNulls.toList(),
      );
    }
    state = next;
    // Shown as they were, and asked for again: what they say may have changed.
    ref.read(labelItemsProvider.notifier).seed(row('labels'), refresh: true);
    ref.read(labelRememberedProvider.notifier).set(snapshot.labelRows);
  }

  static Future<void> _ignoreFailure(Future<Object?> request) async {
    try {
      await request;
    } catch (_) {}
  }

  /// Moved on whenever what is under way stops being wanted - the app went
  /// offline or came back. An answer to an older one is dropped.
  int _generation = 0;

  /// The fetch under way, if there is one. Everyone who asks meanwhile gets
  /// that one. It used to be a `loading` flag that turned them away instead,
  /// and stayed set for good when a request failed.
  Future<void>? _inFlight;

  /// Whether the last fetch of the rows to carry on with was answered. One
  /// that was not leaves them behind what the server has said since.
  bool get lastFetchAnswered => _lastFetchAnswered;
  bool _lastFetchAnswered = false;

  Future<void> fetchNextUpAndResume() {
    final running = _inFlight;
    if (running != null) return running;
    final run = _fetchNextUpAndResume(_generation);
    _inFlight = run;
    run.then<void>((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_inFlight, run)) _inFlight = null;
    });
    return run;
  }

  Future<void> _fetchNextUpAndResume(int generation) async {
    bool current() => mounted && generation == _generation;
    final builtFor = _rowsBuiltFor;
    try {
      await _fetchContinueRows(current);
      if (current()) _lastFetchAnswered = true;
    } catch (error) {
      // The rows stay as they were: a refused or failed answer says nothing
      // about what there is to carry on with.
      if (current()) {
        _lastFetchAnswered = false;
        _rowsBuiltFor ??= builtFor;
        _homeLog.info('Continue rows kept: the server did not answer (${_describe(error)})');
      }
      rethrow;
    } finally {
      // Failed or not, the top of the page has had its answer, and the rows
      // under it no longer wait for it - see [HomeModel.continueLoaded].
      if (current() && !state.continueLoaded) state = state.copyWith(continueLoaded: true);
    }
  }

  Future<void> _fetchContinueRows(bool Function() current) async {
    _rowsBuiltFor = null;
    final round = ++_continueRound;

    // Every request below needs the server, and each one fails on its own
    // timeout offline, leaving a dashboard of empty rows and a spinner. Build
    // the same rows out of what is downloaded instead - once offline has
    // lasted; until then what is up stays, and coming back asks again.
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      if (ref.read(settledOfflineProvider) || !_serverRowsUp) await _fetchOfflineDashboard(current);
      return;
    }

    // Which libraries there are decides what to ask for, but nothing here
    // needs their rows, and on a first load the list itself is still on its
    // way. So the requests go out now, alongside it, and the list is only
    // waited for before the answer is written.
    final viewsNotifier = ref.read(viewsProvider.notifier);
    // The libraries of last time when none are known yet this session.
    final knownTypes = (viewsNotifier.likelyDashboardLibraries ?? const <LibraryKey>[]).map((e) => e.type).toSet();
    final libraries = viewsNotifier.dashboardViewList();
    final limit = kRowItemLimit;

    final imagesToFetch = {
      ImageType.logo,
      ImageType.thumb,
      ImageType.primary,
      ImageType.backdrop,
      ImageType.banner,
    }.toList();

    final fieldsToFetch = rowItemFields([
      ItemFields.candelete,
      ItemFields.candownload,
      ItemFields.airtime,
      // So a show or film opened from one of these cards already knows its own
      // genres. They belong to the item, and without asking for them here the
      // genre row is the one part of the header still waiting on a request
      // after everything around it has arrived. Episode cards carry none —
      // genres live on the show — which costs nothing.
      ItemFields.genres,
    ]);

    // One request per kind of thing that can be resumed, plus next up. They
    // are independent, so they go out together and the dashboard is ready
    // when the slowest returns rather than when the sum of them has.
    Future<_Settled<List<ItemBaseModel>?>> resume(MediaType mediaType) => _Settled.of(() async {
          final response = await api.usersUserIdItemsResumeGet(
            enableImageTypes: imagesToFetch,
            fields: fieldsToFetch.toList(),
            mediaTypes: [mediaType],
            enableTotalRecordCount: false,
            limit: limit,
          );
          // Only an answer is a row. The client does not throw on an error
          // status, and a 500 or a proxy's 502 has no body: read as "nothing
          // to resume", it emptied the row on an idle refresh until the next.
          final items = response.bodyOrThrow.items;
          _snapshot.remember(items);
          return items?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList();
        }());

    bool wantsVideoOf(Set<CollectionType> types) =>
        types.contains(CollectionType.movies) || types.contains(CollectionType.tvshows);
    bool wantsAudioOf(Set<CollectionType> types) => types.contains(CollectionType.music);
    bool wantsBooksOf(Set<CollectionType> types) => types.contains(CollectionType.books);

    // With nothing known yet every kind is asked for, and a kind the libraries
    // turn out not to want is left out of what is written below - an empty
    // answer costs less than a round trip of waiting. Known libraries that
    // rule a kind out are trusted, and it is asked for later if they changed.
    final nothingKnown = knownTypes.isEmpty;
    var videoRequest = nothingKnown || wantsVideoOf(knownTypes) ? resume(MediaType.video) : null;
    var audioRequest = nothingKnown || wantsAudioOf(knownTypes) ? resume(MediaType.audio) : null;
    var booksRequest = nothingKnown || wantsBooksOf(knownTypes) ? resume(MediaType.book) : null;

    final nextUpCutoff = DateTime.now().subtract(ref.read(clientSettingsProvider).nextUpWindow);

    final nextUpRequest = _Settled.of(api.showsNextUpGet(
      nextUpDateCutoff: nextUpCutoff,
      fields: fieldsToFetch.toList(),
      enableImageTypes: imagesToFetch,
      imageTypeLimit: 1,
      limit: limit,
      // One episode per show, and the right one: the episode you are
      // part-way through where there is one, the episode after the last you
      // finished where there is not. The combined row is built out of this,
      // and asking for only-unstarted episodes meant a show you were in the
      // middle of arrived from Resume and its follower from here, so the
      // same show stood in the row twice.
      enableResumable: true,
    ));

    // The episodes played last, for when each show was last watched: an
    // episode never started carries no date of its own. Ids and dates only.
    final showsPlayedRequest = _Settled.of(api.usersUserIdItemsGet(
      includeItemTypes: const [BaseItemKind.episode],
      recursive: true,
      sortBy: const [ItemSortBy.dateplayed],
      sortOrder: const [SortOrder.descending],
      limit: 100,
      enableImages: false,
      enableTotalRecordCount: false,
      fields: const [],
    ));

    final viewTypes = (await libraries).map((e) => e.collectionType).toSet();
    if (!current()) return;
    _rowsBuiltFor = _rowKindsOf(viewTypes);

    final wantsVideo = wantsVideoOf(viewTypes);
    final wantsAudio = wantsAudioOf(viewTypes);
    final wantsBooks = wantsBooksOf(viewTypes);
    if (wantsVideo) videoRequest ??= resume(MediaType.video);
    if (wantsAudio) audioRequest ??= resume(MediaType.audio);
    if (wantsBooks) booksRequest ??= resume(MediaType.book);

    // Alongside the rest and not waited for by it: a channel list and then a
    // request per channel - sixty of them - is the slowest thing this asks
    // for, and the top of the page used to be held back until the last of
    // them was in. The channels have their own row, under Continue, and fill
    // it when they are ready.
    if (viewTypes.contains(CollectionType.livetv)) {
      _fetchChannels(current, limit).ignore();
    } else if (state.activePrograms.isNotEmpty) {
      state = state.copyWith(activePrograms: const []);
    }

    final videoResult = await videoRequest;
    final audioResult = await audioRequest;
    final booksResult = await booksRequest;
    final nextUpResult = await nextUpRequest;
    final playDates = showsPlayedRequest.then(_playDatesOf);
    var datesLate = false;
    final showsPlayedAt = await playDates.timeout(_playDatesPatience, onTimeout: () {
      datesLate = true;
      return null;
    });
    if (!current()) return;

    // A failure of anything that is shown fails the fetch, as it always has;
    // an answer nobody wants any more is dropped whatever it was.
    // Empty rather than left out: left out, copyWith kept whatever was there,
    // such as the downloads shown while offline.
    final resumeVideo = (wantsVideo ? videoResult?.value : null) ?? const <ItemBaseModel>[];
    final resumeAudio = (wantsAudio ? audioResult?.value : null) ?? const <ItemBaseModel>[];
    final resumeBooks = (wantsBooks ? booksResult?.value : null) ?? const <ItemBaseModel>[];
    // As for the resume rows: a refusal fails the fetch, it is not an empty row.
    final nextUpItems = nextUpResult.value.bodyOrThrow.items;
    final next = nextUpItems?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList() ?? [];
    _snapshot.remember(nextUpItems);

    final resumed = [
      ...resumeVideo,
      ...resumeAudio,
      ...resumeBooks,
    ];

    // Only an aid to the order: without it the dates known so far do.
    if (showsPlayedAt != null) _showsPlayedAt = showsPlayedAt;

    // One state change for the lot, so the screen lays itself out once.
    state = state.copyWith(
      resumeVideo: resumeVideo,
      resumeAudio: resumeAudio,
      resumeBooks: resumeBooks,
      nextUp: next,
      continueWatching: combineContinueRow(next, resumed, episodes: _continueEpisodes, showsPlayedAt: _showsPlayedAt),
      continueLoaded: true,
      fromSnapshot: false,
    );
    _continueAnswered = true;
    _offlineRows = false;
    _snapshot.scheduleWrite();
    if (ref.read(playBackModel) == null) {
      state.continueWatching.take(_cardsReadied).forEach(ref.read(itemPrefetchProvider).prefetch);
    }
    if (datesLate) {
      unawaited(playDates.then((dates) {
        if (dates != null && current() && round == _continueRound && !_offlineRows) _orderBy(dates);
      }));
    }
  }

  /// When each show was last watched, out of the episodes played last; null
  /// when the server did not say.
  static Map<String, DateTime>? _playDatesOf(_Settled<Response<BaseItemDtoQueryResult>> answer) {
    try {
      final dates = <String, DateTime>{};
      for (final episode in answer.value.bodyOrThrow.items ?? const <BaseItemDto>[]) {
        final show = episode.seriesId;
        final played = episode.userData?.lastPlayedDate;
        if (show == null || played == null) continue;
        final known = dates[show];
        if (known == null || played.isAfter(known)) dates[show] = played;
      }
      return dates;
    } catch (_) {
      return null;
    }
  }

  /// Puts the Continue row in the order of [dates], in after the row was up.
  void _orderBy(Map<String, DateTime> dates) {
    if (mapEquals(dates, _showsPlayedAt)) return;
    // Something watched since then is newer than what the server knew.
    _showsPlayedAt = {
      for (final MapEntry(:key, :value) in dates.entries)
        key: _showsPlayedAt[key]?.isAfter(value) ?? false ? _showsPlayedAt[key]! : value,
    };
    state = state.copyWith(
      continueWatching: combineContinueRow(
        state.nextUp,
        [...state.resumeVideo, ...state.resumeAudio, ...state.resumeBooks],
        episodes: _continueEpisodes,
        showsPlayedAt: _showsPlayedAt,
      ),
    );
    _snapshot.scheduleWrite();
  }

  /// The server's rows as they were when the app went offline, kept while the
  /// downloads stand in for them; see [_putBackServerRows].
  _ServerRows? _serverRows;

  /// Whether the rows up are the server's answer - this session's or, from
  /// the snapshot, last one's - even if that answer was "nothing".
  bool get _serverRowsUp => !_offlineRows && (_continueAnswered || state.fromSnapshot);

  void _keepServerRows() {
    if (!_serverRowsUp) return;
    _serverRows = (
      resumeVideo: state.resumeVideo,
      resumeAudio: state.resumeAudio,
      resumeBooks: state.resumeBooks,
      nextUp: state.nextUp,
      showsPlayedAt: _showsPlayedAt,
    );
  }

  /// Puts the server's last rows back up on coming online, rebuilt with the
  /// settings and hidden shows of now. Not when nothing came from the server
  /// yet, nor over rows that already are the server's.
  void _putBackServerRows() {
    final rows = _serverRows;
    _serverRows = null;
    if (rows == null || !_offlineRows) return;
    _offlineRows = false;
    _showsPlayedAt = rows.showsPlayedAt;
    state = state.copyWith(
      resumeVideo: rows.resumeVideo,
      resumeAudio: rows.resumeAudio,
      resumeBooks: rows.resumeBooks,
      nextUp: rows.nextUp,
      continueWatching: combineContinueRow(
        rows.nextUp,
        [...rows.resumeVideo, ...rows.resumeAudio, ...rows.resumeBooks],
        episodes: _continueEpisodes,
        showsPlayedAt: rows.showsPlayedAt,
      ),
    );
  }

  /// Whether the rows on screen are the downloads', put up while offline.
  bool _offlineRows = false;

  /// When the live TV row was last asked for, and until when what came says
  /// what is on; null while nothing came.
  DateTime? _liveTvAsked;
  DateTime? _liveTvKnownUntil;

  /// How far ahead the programmes come: as [LiveTv.fetchProgramsOf] asks.
  static const _programsAhead = Duration(hours: 2);

  /// How long before a live TV row without programmes to go by is asked for
  /// again: every other minute that Home looks at it, as it always was.
  static const _liveTvAgain = Duration(seconds: 115);

  /// Brings the live TV row up to the clock between two refreshes, from the
  /// programmes that came with it. Where those have run out, or never came,
  /// it is asked for again.
  void keepLiveTvCurrent() {
    if (_rowsBuiltFor?.liveTv != true || ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
    final now = clock.now();
    final until = _liveTvKnownUntil;
    if (until != null && now.isBefore(until) && state.activePrograms.isNotEmpty) {
      state = state.copyWith(
        activePrograms: [
          for (final channel in state.activePrograms) channel is ChannelModel ? channel.at(now) : channel,
        ],
      );
      return;
    }
    final asked = _liveTvAsked;
    if (asked != null && now.difference(asked) < _liveTvAgain) return;
    final generation = _generation;
    _fetchChannels(() => mounted && generation == _generation, kRowItemLimit).ignore();
  }

  /// The live TV row: the channels, each with what is on it now.
  Future<void> _fetchChannels(bool Function() current, int limit) async {
    final asked = _liveTvAsked = clock.now();
    try {
      // A refusal keeps the row as it was, like any failure here.
      final channels = (await api.liveTvChannelsGet(limit: limit))
              .bodyOrThrow
              .items
              ?.map((e) => ChannelModel.fromBaseDto(e, ref))
              .toList() ??
          [];
      final programs = await ref.read(liveTvProvider.notifier).fetchProgramsOf(channels);
      final withPrograms = [
        for (final channel in channels) channel.copyChannelWith(programs: programs[channel.id] ?? const []),
      ];
      if (!current()) return;
      _liveTvKnownUntil = asked.add(_programsAhead);
      state = state.copyWith(activePrograms: withPrograms);
    } catch (_) {
      // A row missing, not a page.
    }
  }

  /// The dashboard as the download folder sees it: partly-watched downloads
  /// under Continue watching, the rest as what to start next. Nothing here
  /// touches the network, so it is also what the screen shows on a cold start
  /// with no server.
  Future<void> _fetchOfflineDashboard(bool Function() current) async {
    final downloaded = await ref.read(syncProvider.notifier).allDownloadedItems();
    if (!current()) return;

    bool started(ItemBaseModel item) => item.userData.progress > 0 && !item.userData.played;

    final video = downloaded.where((item) => item is! AudioModel && item is! BookModel).toList();
    final audio = downloaded.whereType<AudioModel>().cast<ItemBaseModel>().toList();
    final books = downloaded.whereType<BookModel>().cast<ItemBaseModel>().toList();

    final resumed = [...video.where(started), ...audio.where(started), ...books.where(started)];
    final next = downloadedNextUp(video);
    _showsPlayedAt = showsPlayedAtOf(video);

    state = state.copyWith(
      activePrograms: [],
      resumeVideo: video.where(started).toList(),
      resumeAudio: audio.where(started).toList(),
      resumeBooks: books.where(started).toList(),
      nextUp: next,
      continueWatching:
          combineContinueRow(next, resumed, episodes: _continueEpisodes, showsPlayedAt: _showsPlayedAt),
      // Not last session's rows any more, nor the server's: see
      // [HomeSnapshotStore], which writes none of this.
      fromSnapshot: false,
    );
    _continueAnswered = true;
    _offlineRows = true;
  }

  /// Rows to browse once there is nothing left to carry on with: a row per
  /// genre, and what the server makes of what has been played.
  ///
  /// Kept apart from [fetchNextUpAndResume] and not awaited by it - these are
  /// the slowest things on the page and the least urgent, so Continue and Next
  /// up are not held up waiting for them. Fetched once per session: genres are
  /// asked for `sortBy: random`, and a page whose lower half deals itself a new
  /// hand every two minutes is not one you can browse. See [_browseLoaded].
  ///
  /// Rows that failed are asked for again by the next refresh, a few times
  /// over ([_browseTries]); the ones that came are left as they were dealt.
  Future<void> fetchBrowseRows({bool force = false}) async {
    if (!force && _browseLoaded) return;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;

    if (force) {
      _genresLoaded = false;
      _suggestionsLoaded = false;
      _browseFailures = 0;
    }
    _browseLoaded = true;
    final session = _browseSession;
    var complete = false;
    try {
      complete = await _loadBrowseRows(session);
    } finally {
      // Not when the account has gone in the meantime: these are its rows.
      if (mounted && session == _browseSession && !complete && ++_browseFailures < _browseTries) {
        _browseLoaded = false;
      }
      if (mounted && session == _browseSession && !state.browseLoaded) state = state.copyWith(browseLoaded: true);
    }
  }

  /// Whether every row was answered for.
  Future<bool> _loadBrowseRows(int session) async {
    // Only which libraries there are matters here, not their rows. The ones
    // there probably are go first - the libraries of last time - so these
    // requests, the slowest on the page, do not wait for the list either; and
    // if the list says otherwise they are asked for again for what it says.
    final viewsNotifier = ref.read(viewsProvider.notifier);
    final libraries = viewsNotifier.dashboardViewList();
    final likely = viewsNotifier.likelyDashboardLibraries;
    var asked = likely != null && _browsable(likely).isNotEmpty ? _browsable(likely) : null;
    var rows = asked != null ? _fetchBrowse(asked) : null;

    final actual = _browsable((await libraries).map((view) => view.libraryKey));
    if (!mounted || session != _browseSession) return false;
    if (asked == null || !_sameLibraries(asked, actual)) {
      if (actual.isEmpty) {
        // Nothing to ask yet, rather than a try that failed.
        _browseLoaded = false;
        return true;
      }
      asked = actual;
      rows = _fetchBrowse(actual);
    }

    final (genreAnswer, suggestionAnswer) = await rows!;
    if (!mounted || session != _browseSession) return false;
    // Offline every request answers "nothing" at once, which is no answer.
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return false;
    _genresLoaded = _genresLoaded || (genreAnswer?.complete ?? false);
    _suggestionsLoaded = _suggestionsLoaded || (suggestionAnswer?.complete ?? false);
    final answered =
        (_genresLoaded || !_wanted(HomeRowKeys.genres)) && (_suggestionsLoaded || !_wanted(HomeRowKeys.suggestions));
    // Rows that are up - last session's, until now - are better than the part
    // of them that did come: a library that did not answer took them away.
    final genres = _rowsToShow(genreAnswer, state.genres);
    final suggestions = _rowsToShow(suggestionAnswer, state.suggestions);
    // Only when there is something new to say.
    //
    // This runs after the page is already up, so its answer lands while
    // somebody is looking at - and possibly using - the screen. Assigning
    // regardless rebuilt every row, and a rebuilt row throws its cards away:
    // the card holding the selection went with them, which is how coming back
    // from a film lost track of what was selected. Nothing new, nothing moves.
    if (_sameRows(genres, state.genres) && _sameRows(suggestions, state.suggestions)) return answered;
    state = state.copyWith(
      genres: genres,
      suggestions: suggestions,
    );
    _snapshot.scheduleWrite();
    return answered;
  }

  static List<RecommendedModel> _rowsToShow(_BrowseAnswer? answer, List<RecommendedModel> shown) =>
      answer == null || (!answer.complete && shown.isNotEmpty) ? shown : answer.rows;

  /// The libraries the browse rows are drawn from, in order: films and shows.
  static List<LibraryKey> _browsable(Iterable<LibraryKey> libraries) => libraries
      .where((library) => library.type == CollectionType.movies || library.type == CollectionType.tvshows)
      .toList();

  static bool _sameLibraries(List<LibraryKey> a, List<LibraryKey> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }

  /// The genre and the suggestion rows; null for the ones there already.
  Future<(_BrowseAnswer?, _BrowseAnswer?)> _fetchBrowse(List<LibraryKey> libraries) async {
    final results = await Future.wait([
      _genresLoaded || !_wanted(HomeRowKeys.genres) ? Future<_BrowseAnswer?>.value() : _fetchGenreRows(libraries),
      _suggestionsLoaded || !_wanted(HomeRowKeys.suggestions)
          ? Future<_BrowseAnswer?>.value()
          : _fetchSuggestionRows(libraries.where((library) => library.type == CollectionType.movies).toList()),
    ]);
    return (results[0], results[1]);
  }

  /// Whether Home has a place for these rows: they are not asked for only to
  /// be left out.
  bool _wanted(String key) => ref.read(homeRowsProvider).shows(key);

  /// Whether the browse rows have been filled in once already, are being
  /// asked for, or have failed often enough to be left alone.
  bool _browseLoaded = false;

  /// Which of them every library has answered for.
  bool _genresLoaded = false;
  bool _suggestionsLoaded = false;

  int _browseFailures = 0;

  /// Moved on by [clear], so an answer for the account that left is dropped.
  int _browseSession = 0;

  /// Whether two sets of rows hold the same things in the same order.
  static bool _sameRows(List<RecommendedModel> a, List<RecommendedModel> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      final one = a[index];
      final other = b[index];
      if (one.posters.length != other.posters.length) return false;
      for (var poster = 0; poster < one.posters.length; poster++) {
        if (one.posters[poster].id != other.posters[poster].id) return false;
      }
    }
    return true;
  }

  /// A row per genre, over every library that has them.
  ///
  /// The genre list itself is unlimited - a library can answer with forty - so
  /// the rows are capped, and the item requests go out a few at a time: forty at
  /// once starve the rows above these of the connections they need. The same
  /// shape [LibraryScreen] uses.
  ///
  /// Two libraries at a time, in the libraries' order. One after another, a
  /// films-and-shows account waited four round trips for the last of these,
  /// and they are the last thing the page waits for.
  Future<_BrowseAnswer> _fetchGenreRows(List<LibraryKey> views) async =>
      _together(await views.mapConcurrent(_browseLibrariesAtOnce, _fetchGenreRowsOf));

  static _BrowseAnswer _together(List<_BrowseAnswer> perLibrary) => (
        rows: [for (final answer in perLibrary) ...answer.rows],
        complete: perLibrary.every((answer) => answer.complete),
      );

  Future<_BrowseAnswer> _fetchGenreRowsOf(LibraryKey view) async {
    final rows = <RecommendedModel>[];
    // A library kept whole on the device deals its own, from the genres
    // watched most - the same rows as its Library tab - without a request.
    // The snapshot still puts last session's up first: reading a whole
    // library off the disk takes longer than reading that one small file.
    final list = await ref.read(libraryCacheProvider).loadListOf(view.id, view.type);
    if (list != null && list.complete) {
      for (final row in list.storeRows(view.type).genres) {
        _snapshot.remember(list.dtosOf(row.ids.take(kHomeSnapshotBrowseRowItems)));
        rows.add(RecommendedModel(name: Other(row.genre), posters: list.modelsOf(row.ids, ref)));
      }
      return (rows: rows, complete: true);
    }
    var complete = true;
    try {
      final response = await api.genresGet(
        sortBy: [ItemSortBy.sortname],
        sortOrder: [SortOrder.ascending],
        includeItemTypes: view.type == CollectionType.movies ? [BaseItemKind.movie] : [BaseItemKind.series],
        parentId: view.id,
      );
      if (!response.isSuccessful) return (rows: rows, complete: false);
      // The endpoint takes no limit of its own, so the cap is applied to what
      // it answers with.
      final genres = (response.body?.items ?? []).take(_dashboardGenreRows).toList();

      final perGenre = await genres.mapConcurrent(_genresAtOnce, (genre) async {
        try {
          final items = await api.itemsGet(
            parentId: view.id,
            genreIds: [genre.id ?? ""],
            limit: kCategoryRowItemLimit,
            recursive: true,
            includeItemTypes: view.type.itemKinds.expand((e) => e.dtoKind).toList(),
            enableImageTypes: [ImageType.primary],
            fields: [
              ItemFields.primaryimageaspectratio,
              ItemFields.overview,
            ],
            sortBy: [ItemSortBy.random],
            enableTotalRecordCount: false,
            imageTypeLimit: 1,
          );
          final posters = items.body?.items ?? [];
          if (posters.isEmpty) return null;
          _snapshot.remember(items.body?.sources);
          return RecommendedModel(name: Other(genre.name ?? ""), posters: posters);
        } catch (_) {
          complete = false;
          return null;
        }
      });
      rows.addAll(perGenre.nonNulls);
    } catch (_) {
      // One library failing is a row missing, not an empty dashboard.
      complete = false;
    }
    return (rows: rows, complete: complete);
  }

  /// What the server suggests from what has been played. Films only - that is
  /// all `moviesRecommendationsGet` answers for - and only the categories that
  /// came back with anything in them.
  Future<_BrowseAnswer> _fetchSuggestionRows(List<LibraryKey> views) async =>
      _together(await views.mapConcurrent(_browseLibrariesAtOnce, _fetchSuggestionRowsOf));

  Future<_BrowseAnswer> _fetchSuggestionRowsOf(LibraryKey view) async {
    try {
      final response = await api.moviesRecommendationsGet(
        parentId: view.id,
        categoryLimit: 4,
        itemLimit: kCategoryRowItemLimit,
        fields: [
          ItemFields.overview,
          ItemFields.primaryimageaspectratio,
        ],
      );
      for (final entry in response.body ?? const <RecommendationDto>[]) {
        _snapshot.remember(entry.items);
      }
      final rows = (response.body ?? [])
          .map((entry) => RecommendedModel.fromBaseDto(entry, ref))
          .where((row) => row.posters.isNotEmpty)
          .toList();
      return (rows: rows, complete: response.isSuccessful);
    } catch (_) {
      // As above: a missing row beats a broken page.
      return (rows: const <RecommendedModel>[], complete: false);
    }
  }

  /// Fills in the banner's own items, for the sources the dashboard does not
  /// fetch anyway. Random is dealt once per session, like the genre rows: a
  /// banner that picks new films on every refresh is one you never finish
  /// reading.
  Future<void> fetchBannerItems(HomeCarouselSettings source, {bool force = false}) async {
    if (source != HomeCarouselSettings.random && source != HomeCarouselSettings.favourites) return;
    // Last session's deal is shown until this one's is in, not kept for it.
    if (!force && !_bannerFromSnapshot && state.bannerSource == source && state.bannerItems.isNotEmpty) return;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) return;
    try {
      final response = await api.itemsGet(
        recursive: true,
        includeItemTypes: const [BaseItemKind.movie, BaseItemKind.series],
        isFavorite: source == HomeCarouselSettings.favourites ? true : null,
        sortBy: source == HomeCarouselSettings.random ? const [ItemSortBy.random] : const [ItemSortBy.datecreated],
        sortOrder: const [SortOrder.descending],
        limit: _bannerItemLimit,
        enableImageTypes: const [ImageType.primary, ImageType.backdrop, ImageType.thumb, ImageType.logo],
        fields: const [
          ItemFields.overview,
          ItemFields.genres,
          ItemFields.primaryimageaspectratio,
          ItemFields.mediasources,
        ],
        enableTotalRecordCount: false,
      );
      if (!mounted) return;
      _bannerFromSnapshot = false;
      _snapshot.remember(response.body?.sources);
      state = state.copyWith(bannerItems: response.body?.items ?? const [], bannerSource: source);
      _snapshot.scheduleWrite();
    } catch (_) {
      // An empty banner is not shown; the rows under it are the page. They
      // wait for the banner's answer (see [DashboardScreen]), and this is it.
      if (mounted && state.bannerSource != source) {
        state = state.copyWith(bannerItems: const [], bannerSource: source);
      }
    }
  }

  void clear() {
    _refetch?.cancel();
    // Whatever is under way belongs to the account that is leaving.
    _generation++;
    _inFlight = null;
    _refreshing = null;
    _rowsBuiltFor = null;
    _lastFetchAnswered = false;
    _liveTvAsked = null;
    _liveTvKnownUntil = null;
    _showsPlayedAt = const {};
    _serverRows = null;
    _offlineRows = false;
    state = HomeModel();
    _browseLoaded = false;
    _genresLoaded = false;
    _suggestionsLoaded = false;
    _browseFailures = 0;
    _browseSession++;
    // The next account's snapshot, not this one's, on its first refresh.
    _snapshotAsked = false;
    _continueAnswered = false;
    _bannerFromSnapshot = false;
    _snapshot.reset();
  }
}

/// How many items the banner rotates through when it fetches its own.
const _bannerItemLimit = 20;

/// How many genres of one library get a row on the dashboard.
///
/// The libraries page shows every one it finds, because that is the page you
/// went to in order to browse. The dashboard carries these under everything
/// else and for more than one library at a time, so it takes the first few
/// rather than forty each.
const _dashboardGenreRows = 6;

/// How many libraries' genre rows, and how many libraries' suggestions, are
/// asked for at the same time.
const _browseLibrariesAtOnce = 2;

/// How many genres of one library are asked for at the same time.
const _genresAtOnce = 6;

/// How often the browse rows are asked for before a server that keeps failing
/// at them - some do at suggestions - is left alone.
const _browseTries = 4;

/// Rows to browse, and whether everything asked for them was answered.
typedef _BrowseAnswer = ({List<RecommendedModel> rows, bool complete});

/// Lands in cast_log.txt: why the rows to carry on with were left as they
/// were, for a row that seemed to come and go by itself.
final _homeLog = Logger('Home');

/// A failure in words, without the address it was asked of.
String _describe(Object error) => switch (error) {
  ChopperHttpException(:final response) => 'status ${response.statusCode}',
  TimeoutException() => 'timed out',
  _ => error.runtimeType.toString(),
};

/// The server's rows to carry on with, as last shown.
typedef _ServerRows = ({
  List<ItemBaseModel> resumeVideo,
  List<ItemBaseModel> resumeAudio,
  List<ItemBaseModel> resumeBooks,
  List<ItemBaseModel> nextUp,
  Map<String, DateTime> showsPlayedAt,
});

/// The kinds of rows a set of libraries calls for.
typedef _RowKinds = ({bool video, bool audio, bool books, bool liveTv});

_RowKinds _rowKindsOf(Iterable<CollectionType> libraries) {
  final types = libraries.toSet();
  return (
    video: types.contains(CollectionType.movies) || types.contains(CollectionType.tvshows),
    audio: types.contains(CollectionType.music),
    books: types.contains(CollectionType.books),
    liveTv: types.contains(CollectionType.livetv),
  );
}

/// A request's answer or its failure, held until it is wanted.
///
/// The dashboard's requests go out before it knows which of their answers it
/// will use. A failure nobody is awaiting yet would otherwise be reported as
/// unhandled, and one nobody ends up wanting would fail the whole fetch.
class _Settled<T> {
  _Settled._(this._value, this._error, this._stackTrace);

  static Future<_Settled<T>> of<T>(Future<T> request) => request.then(
        (value) => _Settled<T>._(value, null, null),
        onError: (Object error, StackTrace stackTrace) => _Settled<T>._(null, error, stackTrace),
      );

  final T? _value;
  final Object? _error;
  final StackTrace? _stackTrace;

  /// The answer, or the failure thrown again.
  T get value {
    final error = _error;
    if (error != null) Error.throwWithStackTrace(error, _stackTrace ?? StackTrace.current);
    return _value as T;
  }
}
