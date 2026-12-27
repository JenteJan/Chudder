import 'package:chopper/chopper.dart' show Response;
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/api_result.dart';
import 'package:chudder/models/external_ratings_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/seerr_helpers.dart';

part 'seerr_details_provider.freezed.dart';
part 'seerr_details_provider.g.dart';

@riverpod
class SeerrDetails extends _$SeerrDetails {
  late final api = ref.read(seerrApiProvider);

  @override
  SeerrDetailsModel build({
    required int tmdbId,
    required SeerrMediaType mediaType,
    SeerrDashboardPosterModel? poster,
  }) {
    state = SeerrDetailsModel(
      tmdbId: tmdbId,
      mediaType: mediaType,
      poster: poster,
      recommended: const [],
      similar: const [],
    );

    fetch();

    return state;
  }

  /// Asks for the title, who is asking and the two rows under it at the same
  /// time, and shows each as it arrives.
  ///
  /// They went out one after another, four waits long, with the title's
  /// details asked for twice: once for the poster and once for the rest.
  Future<void> fetch() async {
    final tmdbId = state.tmdbId;
    final mediaType = state.mediaType;
    if (tmdbId == null || mediaType == null) return;

    // Who this is decides which country's rating is shown, so the rating waits
    // for the answer - unless it is known from before.
    final known = ref.read(seerrUserProvider);
    var user = known;
    var userSettled = known != null;
    List<SeerrContentRating>? ratings;
    String? contentRating() =>
        userSettled ? SeerrHelpers.extractContentRating(ratings, user?.settings?.discoverRegion ?? 'US') : null;

    if (known != null && state.currentUser != known) state = state.copyWith(currentUser: known);

    Future<void> loadUser() async {
      try {
        user = await ref.read(seerrUserProvider.notifier).refreshUser();
      } catch (_) {
        // The title and its rows do not depend on it.
      }
      userSettled = true;
      if (!ref.mounted) return;
      state = state.copyWith(
        currentUser: user,
        contentRating: ratings == null ? state.contentRating : contentRating(),
      );
    }

    Future<void> loadDetails() async {
      if (mediaType == SeerrMediaType.tvshow) {
        final response = await api.tvDetails(tvId: tmdbId);
        final details = response.body;
        if (!ref.mounted || !response.isSuccessful || details == null) return;
        ratings = details.contentRatings;
        final poster = api.posterFromTvDetails(details) ?? state.poster;
        final seasonStatusMap = SeerrHelpers.buildSeasonStatusMap(details);
        state = state.copyWith(
          poster: poster,
          genres: details.genres ?? [],
          relatedVideos: details.relatedVideos ?? const [],
          voteAverage: details.voteAverage,
          contentRating: contentRating(),
          releaseDate: details.firstAirDate,
          originalTitle: details.originalName,
          runTime: _minutes(details.episodeRunTime?.firstOrNull),
          studios: [...?details.networks, ...?details.productionCompanies],
          people: _mapCredits(details.credits, createdBy: details.createdBy),
          seasonStatuses: seasonStatusMap.isEmpty ? poster?.seasonStatuses ?? const {} : seasonStatusMap,
          externalIds: details.externalIds ?? state.externalIds,
          detailsLoaded: true,
        );
      } else {
        final response = await api.movieDetails(tmdbId: tmdbId);
        final details = response.body;
        if (!ref.mounted || !response.isSuccessful || details == null) return;
        ratings = details.contentRatings;
        state = state.copyWith(
          poster: api.posterFromMovieDetails(details) ?? state.poster,
          genres: details.genres ?? [],
          relatedVideos: details.relatedVideos ?? const [],
          voteAverage: details.voteAverage,
          contentRating: contentRating(),
          releaseDate: details.releaseDate,
          originalTitle: details.originalTitle,
          runTime: _minutes(details.runtime),
          studios: details.productionCompanies ?? const [],
          people: _mapCredits(details.credits),
          externalIds: details.externalIds ?? state.externalIds,
          detailsLoaded: true,
        );
      }
    }

    final isMovie = mediaType == SeerrMediaType.movie;
    Future<void> loadRecommended() async {
      final posters = isMovie
          ? await api.discoverRecommendedMovies(tmdbId: tmdbId)
          : await api.discoverRecommendedSeries(tmdbId: tmdbId);
      if (ref.mounted) state = state.copyWith(recommended: posters);
    }

    Future<void> loadSimilar() async {
      final posters =
          isMovie ? await api.discoverRelatedMovies(tmdbId: tmdbId) : await api.discoverRelatedSeries(tmdbId: tmdbId);
      if (ref.mounted) state = state.copyWith(similar: posters);
    }

    await Future.wait([loadDetails(), loadUser(), loadRecommended(), loadSimilar()]);
  }

  static Duration? _minutes(int? minutes) => minutes == null || minutes <= 0 ? null : Duration(minutes: minutes);

  List<Person> _mapCredits(SeerrCredits? credits, {List<SeerrCrew>? createdBy}) {
    if (credits == null && (createdBy?.isEmpty ?? true)) return const [];

    final people = <Person>[];
    final seen = <String>{};

    void addPerson({
      int? id,
      required String name,
      String? role,
      String? profileUrl,
      PersonKind? type,
    }) {
      final safeName = name.trim();
      if (safeName.isEmpty) return;

      final dedupeKey = '${id ?? safeName}::${role ?? ''}';
      if (!seen.add(dedupeKey)) return;

      ImageData? image;
      if (profileUrl != null && profileUrl.isNotEmpty) {
        image = ImageData(path: profileUrl, key: 'seerr_person_${id ?? safeName.hashCode}');
      }

      people.add(
        Person(
          id: (id ?? safeName.hashCode).toString(),
          name: safeName,
          role: role ?? '',
          image: image,
          type: type,
        ),
      );
    }

    // A show's creators are not in its crew, and they are who the header's
    // "Created by" names.
    for (final creator in createdBy ?? const <SeerrCrew>[]) {
      addPerson(
        id: creator.id,
        name: creator.name ?? '',
        role: creator.job,
        profileUrl: creator.profileUrl,
        type: PersonKind.creator,
      );
    }

    for (final cast in credits?.cast ?? const <SeerrCast>[]) {
      addPerson(
        id: cast.id,
        name: cast.name ?? '',
        role: (cast.character?.trim().isEmpty ?? true) ? null : cast.character,
        profileUrl: cast.profileUrl,
        type: PersonKind.actor,
      );
    }

    for (final crew in credits?.crew ?? const <SeerrCrew>[]) {
      addPerson(
        id: crew.id,
        name: crew.name ?? '',
        role: (crew.job?.trim().isEmpty ?? true) ? crew.department : crew.job,
        profileUrl: crew.profileUrl,
        type: _mapCrewKind(crew.job),
      );
    }

    return people;
  }

  PersonKind _mapCrewKind(String? job) {
    final normalized = job?.toLowerCase().trim();
    if (normalized == null || normalized.isEmpty) return PersonKind.unknown;
    if (normalized.contains('director')) return PersonKind.director;
    if (normalized.contains('producer')) return PersonKind.producer;
    if (normalized.contains('writer') || normalized.contains('screenplay') || normalized.contains('story')) {
      return PersonKind.writer;
    }
    if (normalized.contains('composer') || normalized.contains('music')) return PersonKind.composer;
    return PersonKind.unknown;
  }

  Future<void> toggleSeasonExpanded(int seasonNumber) async {
    final currentExpanded = state.expandedSeasons[seasonNumber] ?? false;
    final newExpanded = !currentExpanded;

    final updatedExpanded = Map<int, bool>.from(state.expandedSeasons);
    updatedExpanded[seasonNumber] = newExpanded;
    state = state.copyWith(expandedSeasons: updatedExpanded);

    if (newExpanded && !state.episodesCache.containsKey(seasonNumber)) {
      await _fetchSeasonEpisodes(seasonNumber);
    }
  }

  Future<void> _fetchSeasonEpisodes(int seasonNumber) async {
    final poster = state.poster;
    if (poster == null) return;

    final response = await api.seasonDetails(
      tvId: poster.tmdbId,
      seasonNumber: seasonNumber,
    );

    if (response.isSuccessful && response.body != null) {
      final episodes = response.body!.episodes ?? [];
      final updatedCache = Map<int, List<SeerrEpisode>>.from(state.episodesCache);
      updatedCache[seasonNumber] = episodes;
      state = state.copyWith(episodesCache: updatedCache);
    }
  }

  Future<void> approveRequest(int requestId) => _changeRequest(() => api.approveRequest(requestId: requestId));

  Future<void> declineRequest(int requestId) => _changeRequest(() => api.deleteRequest(requestId: requestId));

  /// Shows the title as it is after [change], or tells why nothing changed.
  Future<void> _changeRequest(Future<Response> Function() change) async {
    final localized = ref.read(localizationContextProvider)?.localized;
    try {
      final response = await change();
      if (response.isSuccessful) {
        if (ref.mounted) await fetch();
      } else if (localized != null) {
        FladderSnack.show(response.refusal(localized));
      }
    } catch (e) {
      if (localized != null) FladderSnack.show('${localized.somethingWentWrong} - $e');
    }
  }
}

@Freezed(copyWith: true)
abstract class SeerrDetailsModel with _$SeerrDetailsModel {
  const SeerrDetailsModel._();

  const factory SeerrDetailsModel({
    int? tmdbId,
    SeerrMediaType? mediaType,
    SeerrDashboardPosterModel? poster,
    @Default([]) List<SeerrGenre> genres,
    double? voteAverage,
    String? contentRating,
    String? releaseDate,
    @Default([]) List<SeerrDashboardPosterModel> recommended,
    @Default([]) List<SeerrDashboardPosterModel> similar,
    @Default([]) List<Person> people,
    @Default({}) Map<int, SeerrMediaStatus> seasonStatuses,
    SeerrUserModel? currentUser,
    @Default({}) Map<int, bool> expandedSeasons,
    @Default({}) Map<int, List<SeerrEpisode>> episodesCache,
    @Default([]) List<SeerrRelatedVideo> relatedVideos,
    SeerrExternalIds? externalIds,
    String? originalTitle,
    Duration? runTime,
    @Default([]) List<SeerrCompany> studios,

    /// Whether the full details have come back, not just the poster that
    /// opened the page - the ratings line waits for the IMDb id they carry.
    @Default(false) bool detailsLoaded,
  }) = _SeerrDetailsModel;

  bool get isTv => mediaType == SeerrMediaType.tvshow;

  bool? get hasRequestPermission {
    final user = currentUser;
    if (user == null) return null;

    final baseRequest = user.hasPermission(SeerrPermission.request);
    if (isTv) {
      return baseRequest || user.hasPermission(SeerrPermission.requestTv);
    }
    return baseRequest || user.hasPermission(SeerrPermission.requestMovie);
  }

  /// The lookup for the ratings line, once the details have said which IMDb
  /// title this is; asked for sooner, it would be asked twice.
  ExternalRatingsRequest? get ratingsRequest {
    final poster = this.poster;
    if (poster == null || !detailsLoaded) return null;
    return (
      tmdbId: poster.tmdbId,
      imdbId: externalIds?.imdbId,
      isSeries: isTv,
      title: poster.title,
      year: int.tryParse(poster.releaseYear ?? ''),
    );
  }

  /// Everywhere this can be opened on the web, the same sites a film in the
  /// library links to.
  List<ExternalLink> externalLinks({ExternalRatings? ratings}) {
    final poster = this.poster;
    if (poster == null) return const [];
    return externalLinksFor(
      imdbId: externalIds?.imdbId,
      tmdbId: poster.tmdbId.toString(),
      tvdbId: (externalIds?.tvdbId ?? poster.mediaInfo?.tvdbId)?.toString(),
      kind: isTv ? ExternalLinkKind.show : ExternalLinkKind.movie,
      ratings: ratings,
    );
  }

  SeerrRelatedVideo? get officialTrailer {
    if (relatedVideos.isEmpty) return null;

    final trailers = relatedVideos
        .where(
          (video) => (video.type ?? '').toLowerCase() == 'trailer',
        )
        .toList(growable: false);

    for (final trailer in trailers) {
      if ((trailer.name ?? '').toLowerCase().contains('official')) {
        return trailer;
      }
    }

    if (trailers.isNotEmpty) {
      return trailers.first;
    }

    return relatedVideos.first;
  }

  String? get officialTrailerUrl {
    final trailer = officialTrailer;
    final url = trailer?.url;
    if (url == null || url.isEmpty) return null;
    return url;
  }

  bool get hasTrailerAction => (officialTrailerUrl ?? '').isNotEmpty;

  List<ExternalUrls> buildRelatedVideoUrls() {
    final urls = <ExternalUrls>[];

    for (var i = 0; i < relatedVideos.length; i++) {
      final video = relatedVideos[i];
      final url = video.url;
      if (url == null || url.isEmpty) continue;

      final videoName = video.name?.trim() ?? '';
      final videoType = video.type?.trim() ?? '';
      final label = videoName.isNotEmpty ? videoName : (videoType.isNotEmpty ? videoType : 'Video ${i + 1}');

      urls.add(ExternalUrls(name: label, url: url));
    }

    return urls;
  }

  bool isRequestedAlready(int seasonNumber) {
    final status = seasonStatuses[seasonNumber];
    return status != null && status.isKnown && status != SeerrMediaStatus.deleted;
  }
}
