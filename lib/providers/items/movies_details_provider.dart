import 'dart:async';
import 'dart:developer';

import 'package:chopper/chopper.dart';
import 'package:logging/logging.dart' as logging;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/special_feature_model.dart';
import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/film_collection_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/items/movie_details_prefetch_provider.dart';
import 'package:chudder/providers/items/page_freshness.dart';
import 'package:chudder/providers/items/shown_details_provider.dart';
import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';

part 'movies_details_provider.g.dart';

@riverpod
class MovieDetails extends _$MovieDetails with NotifiesEveryItem<MovieModel?> {
  late final JellyService api = ref.read(jellyApiProvider);

  @override
  MovieModel? build(String arg) {
    // What the server says about this film the moment it says it, instead of
    // the page fetching the whole film again to find out - see
    // [userDataUpdatesProvider].
    _heard = HeardUserData();
    _freshness = PageFreshness(ref);
    listenToUserData(ref, (update) {
      _heard.add(update);
      final shown = state;
      if (shown != null) state = _withUserData(shown, update);
    });
    return null;
  }

  late HeardUserData _heard;
  late PageFreshness _freshness;

  /// Whether what this page holds only lacks what was just marked; see
  /// [PageFreshness].
  bool get current => _freshness.current && !ref.read(offlineStateProvider);

  /// [film] with [update] folded in: into the film, its extras and what is
  /// like it. The film itself when it is about none of them.
  MovieModel _withUserData(MovieModel film, UserDataUpdate update) {
    final features = update.over(film.specialFeatures);
    final related = update.over(film.related);
    if (update[film.id] == null && identical(features, film.specialFeatures) && identical(related, film.related)) {
      return film;
    }
    return film.copyWith(userData: update.of(film), specialFeatures: features, related: related);
  }

  /// The fetch in flight, so everything that asks for one while it runs joins
  /// it instead of making a second.
  ///
  /// Closing the player refreshes the page it left behind, and the page's own
  /// play buttons used to ask for the film again on top of that: two full
  /// fetches - six requests with Seerr - racing to write the same state, each
  /// rebuilding the whole page as it landed. The series provider has always
  /// coalesced its own; this one never did.
  Future<Response?>? _inFlight;

  Future<Response?> fetchDetails(ItemBaseModel item) {
    final existing = _inFlight;
    if (existing != null) return existing;

    final future = _fetchDetails(item).whenComplete(() => _inFlight = null);
    _inFlight = future;
    return future;
  }

  Future<Response?> _fetchDetails(ItemBaseModel item) async {
    _freshness.asking();
    final asked = _heard.now;
    try {
      if (item is MovieModel && state == null) {
        // Called from a page's initState, which is mid-build - and Riverpod
        // refuses a write during build. One microtask later the frame is
        // done; the page paints its own copy of the item until then.
        await Future<void>.microtask(() {});
        state ??= item;
      }
      // More like this as the device guesses it from the film's library, kept
      // whole, until the server's own list replaces it below.
      final shown = state;
      if (shown != null && shown.id == item.id && shown.related.isEmpty) {
        final guess = ref.read(libraryCacheProvider).similarTo(item.id, ref);
        if (guess != null) state = shown.copyWith(related: guess);
      }
      // The item, its extras and its related row share nothing, so they are
      // asked for together. The page paints the item the moment it lands and
      // the rows under it fill in after; they used to queue, six deep, with
      // the three Seerr requests at the back.
      // The one opening the page already sent, if it is still on its way.
      final itemRequest = ref.read(movieDetailsPrefetchProvider).inFlight(item.id) ??
          api.usersUserIdItemsItemIdGet(itemId: item.id);
      final specialFeaturesRequest = api
          .itemsItemIdSpecialFeaturesGet(itemId: item.id)
          .then<List<BaseItemDto>>((value) => value.body ?? [])
          .catchError((Object e, StackTrace s) {
        log("Failed to get special features for movie id ${item.id} due to $e",
            level: logging.Level.WARNING.value, error: e, stackTrace: s);
        return <BaseItemDto>[];
      });
      final relatedRequest = ref.read(relatedUtilityProvider).relatedContent(item.id);

      final response = await itemRequest;
      if (response.body == null) return null;
      final fetched = response.bodyOrThrow as MovieModel;
      MovieModel newState = fetched.copyWith(
        related: state?.related ?? const [],
        specialFeatures: state?.specialFeatures ?? const [],
        seerrRelated: state?.seerrRelated ?? const [],
        seerrRecommended: state?.seerrRecommended ?? const [],
        // The tracks picked on this page stay picked. The page fetches the
        // film again when the player closes, and the server's own default
        // (a German subtitle, on a film with a German default track) went
        // back over the English picked before playing: on the chip, and for
        // Resume.
        mediaStreams: fetched.mediaStreams.keepingPickOf(state?.id == fetched.id ? state?.mediaStreams : null),
      );

      // What the film's collection remembers, before the tracks are shown
      // where that is quick: shown first and applied after, the subtitle
      // chip changed under the reader a moment after the page had settled.
      var collectionLanguagesLate = false;
      newState = await _withCollectionLanguages(newState).timeout(
        const Duration(milliseconds: 1500),
        onTimeout: () {
          collectionLanguagesLate = true;
          return newState;
        },
      );
      // Open before, the page already shows all of this: a moment's wait for
      // the rows under it has it built once instead of twice.
      if (shown != null && shown.mediaStreams.versionStreams.isNotEmpty && shown.related.isNotEmpty) {
        await Future.wait([specialFeaturesRequest, relatedRequest])
            .then<void>((_) {}, onError: (_) {})
            .timeout(const Duration(milliseconds: 200), onTimeout: () {});
      }
      state = _withUserData(newState, _heard.since(asked));
      if (collectionLanguagesLate) unawaited(_applyCollectionLanguages(newState));

      final specialFeatures = await specialFeaturesRequest;
      final related = await relatedRequest;
      final List<SpecialFeatureModel> specialFeatureModel =
          SpecialFeatureModel.specialFeaturesFromDto(specialFeatures, ref).toList();

      newState = newState.copyWith(
        related: related.body,
        specialFeatures: specialFeatureModel,
      );
      newState = _withUserData(newState, _heard.since(asked));
      state = newState;
      _freshness.landed();
      // As the server and the collection have the tracks, not as picked here.
      final streams = newState.mediaStreams.pickedByHand ? fetched.mediaStreams : newState.mediaStreams;
      void keep() => ref.read(shownDetailsProvider).keepFilm(state ?? newState, streams);
      keep();

      final seerrCreds = ref.read(userProvider)?.seerrCredentials;
      final tmdbId = newState.tmdbId;
      if (seerrCreds?.isConfigured == true && tmdbId != null) {
        final seerr = ref.read(seerrApiProvider);
        final seerrResults = await Future.wait<Object?>([
          seerr.discoverRelatedMovies(tmdbId: tmdbId),
          seerr.discoverRecommendedMovies(tmdbId: tmdbId),
          seerr.fetchDashboardPosterFromIds(
            tmdbId: tmdbId,
            mediaType: SeerrMediaType.movie,
          ),
        ]);
        final seerrRelated = seerrResults[0] as List<SeerrDashboardPosterModel>;
        final seerrRecommended = seerrResults[1] as List<SeerrDashboardPosterModel>;
        final seerrPoster = seerrResults[2] as SeerrDashboardPosterModel?;

        String? seerrUrl;
        final status = seerrPoster?.mediaInfo?.mediaStatus;
        if (status != SeerrMediaStatus.unknown) {
          final seerrServerUrl = ref.read(userProvider.select((value) => value?.seerrCredentials?.serverUrl));
          seerrUrl = '${seerrServerUrl}movie/$tmdbId';
        }

        state = _withUserData(newState, _heard.since(asked)).copyWith(
          seerrRelated: seerrRelated,
          seerrRecommended: seerrRecommended,
          overview: state?.overview.copyWith(
            seerrUrl: seerrUrl,
          ),
        );
        keep();
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// [film] with the languages remembered for its collection, which the
  /// player picks for it played on its own too.
  Future<MovieModel> _withCollectionLanguages(MovieModel film) async {
    // No lookup when no collection remembers anything.
    final remembered = ref.read(languagePreferencesProvider).remembered.values;
    if (!remembered.any((choice) => choice.kind == LanguageScopeKind.collection)) return film;
    final collection = await ref.read(filmCollectionsProvider).collectionOf(film).catchError((Object _) => null);
    if (collection == null) return film;
    final streams = applyOriginLanguages(ref, film.mediaStreams, originId: collection.id);
    return identical(streams, film.mediaStreams) ? film : film.copyWith(mediaStreams: streams);
  }

  /// The same, for a lookup that took too long to wait for: applied to the
  /// page's film once the collection is known.
  Future<void> _applyCollectionLanguages(MovieModel film) async {
    final applied = await _withCollectionLanguages(film);
    final current = state;
    if (identical(applied, film) || current == null || current.id != film.id) return;
    if (current.mediaStreams.pickedByHand) return;
    state = current.copyWith(mediaStreams: applied.mediaStreams);
  }

  /// Tracks picked on the page: kept over what the collection remembers.
  void setMediaStreamHelper(MediaStreamsModel changed) {
    state = state?.copyWith(mediaStreams: changed.copyWith(pickedByHand: true));
  }
}
