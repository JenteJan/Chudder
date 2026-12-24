import 'dart:developer';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart' as logging;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/items/special_feature_model.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/cast_lately_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/items/page_freshness.dart';
import 'package:chudder/providers/items/series_next_up_provider.dart';
import 'package:chudder/providers/items/series_watched.dart';
import 'package:chudder/providers/items/shown_details_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';

final seriesDetailsProvider =
    StateNotifierProvider.autoDispose.family<SeriesDetailViewNotifier, SeriesModel?, String>((ref, id) {
  return SeriesDetailViewNotifier(ref);
});

class SeriesDetailViewNotifier extends StateNotifier<SeriesModel?> {
  SeriesDetailViewNotifier(this.ref) : super(null) {
    // Watched somewhere else, or finished here and the player closed: what the
    // server says about this show and its episodes arrives on its own.
    listenToUserData(ref, _applyUserData);
    // On the notifier, for the same reason.
    ref.onDispose(
      ref.read(playbackStoppedProvider.notifier).addListener(_onPlaybackStopped, fireImmediately: false),
    );
    // Missing specials shown or hidden in Settings while this page stays open
    // underneath: the page lists them, or stops listing them, on its return.
    ref.listen(clientSettingsProvider.select((settings) => settings.showMissingSpecials), (previous, next) {
      final id = state?.id;
      if (_fetchedBefore && id != null) fetchDetails(id);
    });
  }

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  late final PageFreshness _freshness = PageFreshness(ref);
  final HeardUserData _heard = HeardUserData();

  /// Whether what this page holds only lacks what was just played or marked;
  /// see [PageFreshness].
  bool get current => _freshness.current && !ref.read(offlineStateProvider);

  /// How many times the whole show has been asked for.
  int fetchCount = 0;

  /// Episodes that have been filled in by [ensureEpisodeDetails], by id.
  ///
  /// Kept rather than merely remembered as a flag. The show's own episode list
  /// is fetched thin, so every time it arrives it would otherwise overwrite
  /// what had already been learned about an episode - and the guard against
  /// asking twice would then stop it ever being learned again.
  final Map<String, EpisodeModel> _detailedById = {};

  /// Requests in flight, so a rebuild does not ask for the same episode twice
  /// while the first answer is still coming.
  final Set<String> _detailsInFlight = {};

  /// The next-up episode as the server answered it for this page's opening, or
  /// null.
  ///
  /// Fetched with everything [ensureEpisodeDetails] would ask for, so the
  /// episode a show page opens on need not be asked for twice. Only from a
  /// request still in flight when the page opened or one that finished a
  /// moment before - see [SeriesNextUpCache.episodeInFlight] for why an older
  /// answer is not enough - and never on a refresh: a pull, F5 or the player
  /// closing asks for the episode again, as it always did.
  EpisodeModel? _freshNextUp;

  /// Whether this page has fetched before, which makes a fetch a refresh.
  bool _fetchedBefore = false;

  /// The fetch in flight, so everything that asks for one while it runs - a
  /// page opening, its refresh indicator starting itself, a second State of
  /// the page taking over - joins it instead of starting another. The page
  /// dedups its own callers too, but two pages cannot see each other's.
  Future<Response?>? _fetchInFlight;

  /// More like this as the device guesses it from the show's library, kept
  /// whole, until the server's own list replaces it.
  void _guessRelated(String seriesId) {
    final shown = state;
    if (shown == null || shown.id != seriesId || shown.related.isNotEmpty) return;
    final guess = ref.read(libraryCacheProvider).similarTo(seriesId, ref);
    if (guess != null) state = shown.copyWith(related: guess);
  }

  /// [seed] paints something while the request is in flight; it is only ever
  /// used when there is nothing on screen yet.
  Future<Response?> fetchDetails(String seriesId, {SeriesModel? seed}) {
    return _fetchInFlight ??= _fetchDetails(seriesId, seed: seed).whenComplete(() => _fetchInFlight = null);
  }

  Future<Response?> _fetchDetails(String seriesId, {SeriesModel? seed}) async {
    final nextUp = ref.read(seriesNextUpProvider);
    final opening = !_fetchedBefore;
    _fetchedBefore = true;
    fetchCount++;
    _freshness.asking();
    final asked = _heard.now;
    // Before anything is awaited: the page's first build asks for its header
    // episode's details straight after this was called.
    _freshNextUp = opening ? nextUp.recentEpisode(seriesId) : null;
    try {
      if (seed != null && state == null) {
        // Called from a page's initState, which is mid-build - and Riverpod
        // refuses a write during build. One microtask later the frame is
        // done; the page paints its own copy of the seed until then.
        await Future<void>.microtask(() {});
        if (!mounted) return null;
        state ??= seed;
      }
      _guessRelated(seriesId);
      // Carried across the refetch and folded back in below, so a refresh does
      // not blank what is already on screen while it re-asks for it.
      final carried = Map<String, EpisodeModel>.from(_detailedById);
      _detailedById.clear();

      // All at once. These do not depend on each other, and run one after the
      // other they added up to about a second and a half of the page arriving
      // in pieces - the header, then the rows, then everything below them -
      // with the layout moving under the pointer at each step.
      late Response<ItemBaseModel> response;
      Response<BaseItemDtoQueryResult>? seasons;
      Response<BaseItemDtoQueryResult>? episodes;
      List<BaseItemDto> specialFeatures = const [];
      var related = const <ItemBaseModel>[];

      // Started first, so the show's own request below can join the one it
      // makes when nothing opened the page through [ItemPrefetch].
      final nextUpRequest = nextUp.prefetch(seriesId);
      final freshNextUpRequest = opening ? nextUp.episodeInFlight(seriesId) : null;

      // The show as the page's opening asked for it, if that is still on its
      // way: the same request, sent a frame earlier.
      final itemRequest = nextUp.showInFlight(seriesId) ?? api.usersUserIdItemsItemIdGet(itemId: seriesId);

      // Paint the show itself the moment it lands rather than holding a blank
      // page until the rows below it have been counted. The screen shows
      // placeholders the same size as the rows meanwhile, so this does not
      // move anything.
      itemRequest.then((value) {
        final model = value.body;
        if (mounted && state == null && model is SeriesModel) {
          state = model;
          _guessRelated(seriesId);
        }
      }).ignore();

      // Already here if the poster was hovered on the way in - see
      // [seriesNextUpProvider]. Taken before anything is awaited, so the header
      // has its episode on the frame the page is built rather than a request
      // later.
      final prefetched = nextUp.of(seriesId);
      if (prefetched != null && state?.availableEpisodes?.isNotEmpty != true) {
        state = state?.copyWith(selectedEpisode: prefetched);
      }

      // Next-up on its own, ahead of the episode list.
      //
      // Opened from a show's own poster there is no episode in hand, and every
      // part of the header that names one - the play button, the language
      // pickers, the runtime - had to wait for all of them: a couple of hundred
      // episodes to fetch and, more to the point, to parse. This is one episode
      // and nine kilobytes, and it answers the same question.
      //
      // The same question a poster asks on hover, through the same cache - so
      // if the poster was hovered this is already answered, and if it was not
      // there is still only one request and one answer for the page to agree
      // with. See [SeriesNextUpCache].
      final standInRequest = nextUpRequest.then((_) async {
        // Before the header is handed the episode below, so the details it asks
        // for on that frame are already known to be here.
        if (freshNextUpRequest != null) _freshNextUp = await freshNextUpRequest;
        return nextUp.of(seriesId);
      });

      standInRequest.then((episode) {
        // Only ever a stand-in: once the episode list is here it answers for
        // itself, and this is not consulted again.
        if (mounted && episode != null && state?.availableEpisodes?.isNotEmpty != true) {
          state = state?.copyWith(selectedEpisode: episode);
        }
      }).ignore();

      // Below the fold, so not waited for here. The episode list is what the
      // page is opened for, and it used to sit behind whichever of these two
      // was slowest - a related row nobody has scrolled to yet.
      final belowTheFold = Future.wait<void>([
        _fetchSpecialFeatures(seriesId).then((value) {
          specialFeatures = value;
        }),
        ref.read(relatedUtilityProvider).relatedContent(seriesId).then<void>((value) {
          related = value.body ?? const [];
        }).catchError((Object _) {}),
      ]);

      await Future.wait<void>([
        standInRequest.then<void>((_) {}),
        itemRequest.then((value) {
          response = value;
        }),
        api
            .showsSeriesIdSeasonsGet(
          seriesId: seriesId,
          enableUserData: false,
        )
            .then((value) {
          seasons = value;
        }),
        api.showsSeriesIdEpisodesGet(
          seriesId: seriesId,
          enableUserData: true,
          // Deliberately thin. Media sources are about ten kilobytes an
          // episode - on a 170-episode show that is one response of two
          // megabytes, nearly all of it describing episodes nobody has opened.
          // Without them the same response is under four hundred kilobytes.
          // What the one episode on screen needs is fetched for that episode,
          // by [ensureEpisodeDetails].
          fields: [
            ItemFields.overview,
            ItemFields.candownload,
          ],
        ).then((value) {
          episodes = value;
        }),
      ]);

      // The page may have gone while these were in flight; there is nothing
      // left to fill in, and writing state now is an error.
      if (!mounted) return null;

      if (response.body == null) return null;
      SeriesModel newState = (response.bodyOrThrow as SeriesModel).copyWith(
        seerrRelated: state?.seerrRelated ?? const [],
        seerrRecommended: state?.seerrRecommended ?? const [],
        // The device's guess, or the server's from before a refresh, until the
        // server's answer is in below.
        related: state?.related ?? const [],
        // Kept as a fallback for the moment between this landing and anything
        // reading the list; the list itself carries the same copy now.
        selectedEpisode: state?.selectedEpisode,
      );

      // Whatever is already known about one episode, folded into the list that
      // has just arrived.
      //
      // The list is fetched without streams, so it is thinner than the early
      // episode this page has been showing - and dropping that on the floor
      // does not merely lose it for a moment. Both guards against asking twice
      // have already seen this episode's id, so nothing would ever fetch its
      // streams again and the language buttons stayed empty until another
      // episode was picked.
      final early = state?.selectedEpisode;
      if (early != null) carried.putIfAbsent(early.id, () => early);

      final fetchedEpisodes = EpisodeModel.episodesFromDto(
        episodes?.body?.items,
        ref,
      ).map((episode) {
        // The live map first: a detail that landed while this fetch was in
        // flight is only there, not in the snapshot taken before it started.
        // Folding from the snapshot alone left the list thin for an episode
        // both guards already counted as done - so the language pickers for
        // an episode handed over without its streams never arrived at all.
        //
        // Next-up fetched just now counts as filled in: it came with all of
        // it, so asking again would only fetch the same episode twice. Ahead
        // of the copy carried from before a refresh, which is older.
        final fresh = _freshNextUp?.id == episode.id ? _freshNextUp : null;
        final known = _detailedById[episode.id] ?? fresh ?? carried[episode.id];
        if (known == null) return episode;
        final filled = episode.copyWith(
          mediaStreams: known.mediaStreams.versionStreams.isNotEmpty ? known.mediaStreams : episode.mediaStreams,
          chapters: known.chapters.isNotEmpty ? known.chapters : episode.chapters,
          overview: known.overview.people.isNotEmpty
              ? episode.overview.copyWith(people: known.overview.people)
              : episode.overview,
        );
        if (fresh != null) _detailedById[episode.id] = filled;
        return filled;
      }).toList();

      // Specials the server knows of but the library lacks, left out unless
      // asked for. Here, once, so everything the page says about the show -
      // "All", the Specials season, the counts - agrees. Missing episodes of
      // the show's own seasons are not touched.
      final newEpisodes = ref.read(clientSettingsProvider).showMissingSpecials
          ? fetchedEpisodes
          : fetchedEpisodes.where((episode) => !episode.isMissingSpecial).toList();

      final episodesCanDownload = newEpisodes.any((episode) => episode.canDownload == true);

      newState = newState.copyWith(
        canDownload: episodesCanDownload,
        availableEpisodes: newEpisodes,
        seasons: SeasonModel.seasonsFromDto(seasons?.body?.items, ref).map(
          (element) {
            return element.copyWith(canDownload: true).withEpisodes(newEpisodes);
          },
        )
            // A Specials season that had nothing but missing specials is left
            // out with them, rather than offered as a season with nothing in it.
            .where((season) =>
                season.episodes.isNotEmpty || !fetchedEpisodes.any((episode) => episode.season == season.season))
            .toList(),
      );

      // Opened again, or refreshed: what is there is as good as the same, so
      // it waits a moment for the rest and the page is built once for both.
      if (state?.availableEpisodes?.isNotEmpty == true) {
        await belowTheFold.timeout(const Duration(milliseconds: 200), onTimeout: () => const []);
        if (!mounted) return null;
      }

      // The whole page in one go, so nothing below the header moves twice.
      state = newState.withUserData(_heard.since(asked));
      _freshness.landed();

      await belowTheFold;
      if (!mounted) return null;
      state = state?.copyWith(
        related: related,
        specialFeatures: SpecialFeatureModel.specialFeaturesFromDto(specialFeatures, ref),
      ).withUserData(_heard.since(asked));
      // Seerr needs the show's tmdb id, so it can only start once the above
      // has arrived; it lands in its own rows at the very bottom.
      await _fetchSeerr(newState);
      final shown = mounted ? state : null;
      if (shown != null) ref.read(shownDetailsProvider).keepShow(shown);

      return response;
    } catch (e) {
      log("Error fetching series details: $e");
      await _tryToCreateOfflineState(seriesId);
      return null;
    }
  }

  Future<List<BaseItemDto>> _fetchSpecialFeatures(String seriesId) async {
    try {
      return (await api.itemsItemIdSpecialFeaturesGet(itemId: seriesId)).body ?? [];
    } on Exception catch (e, s) {
      log("Failed to get special features for series id $seriesId due to $e",
          level: logging.Level.WARNING.value, error: e, stackTrace: s);
      return const [];
    }
  }

  Future<void> _fetchSeerr(SeriesModel series) async {
    final seerrCreds = ref.read(userProvider)?.seerrCredentials;
    if (seerrCreds?.isConfigured != true) return;
    final tmdbId = series.tmdbId;
    if (tmdbId == null) return;

    final seerr = ref.read(seerrApiProvider);
    List<SeerrDashboardPosterModel> seerrRelated = const [];
    List<SeerrDashboardPosterModel> seerrRecommended = const [];
    SeerrDashboardPosterModel? seerrPoster;

    await Future.wait<void>([
      seerr.discoverRelatedSeries(tmdbId: tmdbId).then((value) => seerrRelated = value),
      seerr.discoverRecommendedSeries(tmdbId: tmdbId).then((value) => seerrRecommended = value),
      seerr
          .fetchDashboardPosterFromIds(
            tmdbId: tmdbId,
            mediaType: SeerrMediaType.tvshow,
          )
          .then((value) => seerrPoster = value),
    ]);

    final status = seerrPoster?.mediaInfo?.mediaStatus;
    final seerrUrl = status != SeerrMediaStatus.unknown
        ? '${ref.read(userProvider.select((value) => value?.seerrCredentials?.serverUrl))}tv/$tmdbId'
        : null;

    state = state?.copyWith(
      seerrRelated: seerrRelated,
      seerrRecommended: seerrRecommended,
      overview: state?.overview.copyWith(seerrUrl: seerrUrl),
    );
  }

  /// What the server has just said about this show and its episodes, folded
  /// into what is on screen.
  ///
  /// Watching an episode elsewhere - or finishing one here - used to show up
  /// only when the page fetched the whole show again. See
  /// [userDataUpdatesProvider]; the unplayed counts follow from the episodes
  /// (see [SeriesWatched.withUserData]).
  void _applyUserData(UserDataUpdate update) {
    _heard.add(update);
    _foldIn(update);
  }

  void _foldIn(UserDataUpdate update) {
    final current = state;
    if (current == null) return;

    final folded = current.withUserData(update);
    if (identical(folded, current)) return;
    state = folded;

    // The episodes already filled in carry it too, or the next fetch folds
    // their old state back over this one - see [_detailedById].
    for (final entry in update.byId.entries) {
      final known = _detailedById[entry.key];
      if (known != null) _detailedById[entry.key] = known.copyWith(userData: entry.value);
    }
  }

  /// Played from here and reported to the server since it was last asked what
  /// it made of that.
  final Set<String> _played = {};
  bool _nextUpOwed = false;
  Future<void>? _asking;

  /// Something this device played has stopped. What the server makes of it -
  /// watched, a place to resume, neither - it can only say once it has the
  /// stop report. While the player goes on to another episode that waits: the
  /// page is out of sight, and one question does for all of them.
  void _onPlaybackStopped(PlaybackStopped? stopped) {
    if (stopped == null) return;
    final item = stopped.item;
    if (!_shows(item)) return;
    stopped.reported.then((_) {
      if (!mounted || castUnderWay(ref.container)) return;
      _played.add(item.id);
      if (item is EpisodeModel) _nextUpOwed = true;
      if (ref.read(playBackModel) == null) _askOwed().ignore();
    }).ignore();
  }

  bool _shows(ItemBaseModel item) {
    final shown = state;
    if (shown == null) return false;
    if (item is EpisodeModel && (item.parentId ?? item.id) == shown.id) return true;
    return [...?shown.specialFeatures, ...shown.related].any((other) => other.id == item.id);
  }

  /// The player has been left: what playing changed, and nothing else.
  Future<void> refreshAfterPlaying() => _askOwed();

  /// An episode was marked. What it says of itself is on the page already;
  /// which one comes next is the server's to say.
  Future<void> refreshNextUp() {
    _nextUpOwed = true;
    return _askOwed();
  }

  /// One question at a time; what comes up meanwhile is asked after it, as
  /// the answer on its way does not know of it.
  Future<void> _askOwed() => _asking ??= _askUntilNothingOwed().whenComplete(() => _asking = null);

  Future<void> _askUntilNothingOwed() async {
    while (mounted && (_nextUpOwed || _played.isNotEmpty)) {
      final seriesId = state?.id;
      // Offline there is nobody to ask, and the page loads itself again once
      // the server is back.
      if (seriesId == null || ref.read(offlineStateProvider)) return;
      final played = _played.toList();
      final nextUpAsked = _nextUpOwed;
      _played.clear();
      _nextUpOwed = false;

      final asked = _heard.now;
      final (next, items) = await (
        nextUpAsked ? ref.read(seriesNextUpProvider).askAgain(seriesId) : Future<EpisodeModel?>.value(),
        _userDataOf(played),
      ).wait;
      if (!mounted) return;

      // An episode that came while nobody said so: the page is behind, and
      // only all of it will do.
      final episodes = state?.availableEpisodes ?? const <EpisodeModel>[];
      if (next != null &&
          !next.isMissingSpecial &&
          episodes.isNotEmpty &&
          !episodes.any((episode) => episode.id == next.id)) {
        await fetchDetails(seriesId);
        continue;
      }

      _applyUserData(UserDataUpdate({
        ...items,
        if (next != null) next.id: next.userData,
        // Marked since the question went out.
        ..._heard.since(asked).byId,
      }));
      // The tracks an episode opens with are the ones it was last played with.
      played.forEach(_detailedById.remove);
      if (next != null && !_detailedById.containsKey(next.id)) _fillEpisode(next.id, next);

      final shown = state;
      if (shown != null && episodes.isNotEmpty) ref.read(shownDetailsProvider).keepShow(shown);
    }
  }

  Future<Map<String, UserData>> _userDataOf(List<String> ids) async {
    if (ids.isEmpty) return const {};
    try {
      final response = await api.itemsGet(ids: ids, enableUserData: true, enableImages: false, fields: const []);
      return {for (final item in response.body?.items ?? const <ItemBaseModel>[]) item.id: item.userData};
    } catch (e) {
      // What the player said as it stopped stands.
      log("Could not ask what became of $ids: $e");
      return const {};
    }
  }

  /// Whether an episode is still only as much of itself as the show-wide fetch
  /// knew - its chapters, its streams and its guest cast are yet to come.
  ///
  /// The page asks so that what arrives with them can hold its space in the
  /// meantime: a row that turns up a moment after an episode is selected drags
  /// everything below it up the page under the reader.
  bool episodeStillFilling(String? episodeId) => episodeId != null && !_detailedById.containsKey(episodeId);

  /// Everything the show-wide episode fetch leaves out, filled in for the one
  /// episode being looked at: its media sources, its chapters and its own cast.
  ///
  /// Asked for a whole show at once these are what a bulk fetch charges most
  /// for - together they took one response past three megabytes and a second
  /// and a half. Asked for a single episode they cost a few kilobytes, and the
  /// answer is kept, so a show only ever pays for the episodes actually opened.
  Future<void> ensureEpisodeDetails(String episodeId) async {
    if (_detailsInFlight.contains(episodeId)) return;
    // Judged on what the episode is missing rather than on whether it has been
    // asked for before: a thin copy arriving later leaves it needing the same
    // things again, and a flag would say it had already been dealt with.
    if (_detailedById.containsKey(episodeId)) return;

    // Next-up is fetched with everything this would fetch again, so the
    // episode a show page opens on is usually filled in already - when that
    // answer came in with this fetch. See [_freshNextUp].
    final fresh = _freshNextUp;
    if (fresh != null && fresh.id == episodeId) {
      _fillEpisode(episodeId, fresh);
      return;
    }

    _detailsInFlight.add(episodeId);
    try {
      final detailed = (await api.usersUserIdItemsItemIdGet(itemId: episodeId)).body;
      if (detailed is! EpisodeModel) return;
      if (!mounted) return;
      _fillEpisode(episodeId, detailed);
    } catch (e) {
      // Nothing to show for it; a later attempt is free to try again.
    } finally {
      _detailsInFlight.remove(episodeId);
    }
  }

  void _fillEpisode(String episodeId, EpisodeModel detailed) {
    final episodes = state?.availableEpisodes;
    final index = episodes?.indexWhere((element) => element.id == episodeId) ?? -1;
    if (episodes == null || index < 0) {
      // Asked for before the list arrived. Held until it does, and folded in
      // then - the old code dropped it here, which is why an episode opened
      // directly never got its chapters or its guest cast.
      _detailedById[episodeId] = detailed;
      final selected = state?.selectedEpisode;
      if (selected?.id == episodeId && !identical(selected, detailed)) {
        state = state?.copyWith(selectedEpisode: detailed);
      }
      return;
    }

    final filled = episodes[index].copyWith(
      chapters: detailed.chapters,
      mediaStreams: detailed.mediaStreams,
      overview: episodes[index].overview.copyWith(people: detailed.overview.people),
    );
    _detailedById[episodeId] = filled;

    final newList = episodes.toList();
    newList[index] = filled;
    state = state?.copyWith(availableEpisodes: newList);
  }

  /// No server, so the show is whatever has been downloaded of it. Carries the
  /// same shape the online path builds, so the screen needs no second case.
  Future<void> _tryToCreateOfflineState(String seriesId) async {
    if (!mounted || state?.availableEpisodes?.isNotEmpty == true) return;
    final syncNotifier = ref.read(syncProvider.notifier);
    final seriesSyncedItem = await syncNotifier.getSyncedItem(seriesId);
    if (seriesSyncedItem == null) return;
    final seriesModel = seriesSyncedItem.itemModel as SeriesModel?;
    if (seriesModel == null) return;
    final episodes = (await syncNotifier.getNestedChildren(seriesSyncedItem))
        .map((e) => e.itemModel)
        .whereType<EpisodeModel>()
        .toList();
    if (!mounted) return;
    state = seriesModel.copyWith(
      availableEpisodes: episodes,
      seasons: episodes.episodesBySeason.entries
          .map(
            (entry) => SeasonModel(
              parentImages: seriesModel.images,
              seasonName: "",
              episodes: entry.value,
              episodeCount: entry.value.length,
              seriesId: seriesId,
              season: entry.key,
              seriesName: seriesModel.name,
              name: "",
              id: "$seriesId-season-${entry.key}",
              overview: const OverviewModel(),
              parentId: seriesId,
              playlistId: null,
              images: null,
              childCount: entry.value.length,
              primaryRatio: null,
              userData: UserData(
                unPlayedItemCount: entry.value.where((episode) => !episode.userData.played).length,
                played: entry.value.every((episode) => episode.userData.played),
              ),
              canDelete: false,
              canDownload: false,
            ),
          )
          .toList(),
    );
  }

  /// Puts a changed copy of an episode back, wherever this show is holding it.
  ///
  /// Both places, because the page can be reading either: the episode list once
  /// it has arrived, and the single early episode fetched before it. This used
  /// to write only into the list, and by index — and `indexWhere` answers -1
  /// for an episode that is not in it, which is every episode until the list
  /// lands. Assigning at -1 throws, so changing the audio or the subtitles on a
  /// show page did nothing at all.
  void updateEpisodeInfo(EpisodeModel episode) {
    final current = state;
    if (current == null) return;

    final episodes = current.availableEpisodes;
    final index = episodes?.indexWhere((element) => element.id == episode.id) ?? -1;

    state = current.copyWith(
      availableEpisodes: index >= 0 ? ([...episodes!]..[index] = episode) : episodes,
      selectedEpisode: current.selectedEpisode?.id == episode.id ? episode : current.selectedEpisode,
    );
  }
}
