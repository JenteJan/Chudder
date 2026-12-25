import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/items/remote_item_image_provider.dart';
import 'package:chudder/providers/items/shown_details_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_service_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/seerr/seerr_models.dart';

/// What a studio page shows: the studio itself, what of theirs is in the
/// library, and — when Jellyseerr is set up — what of theirs is not.
///
/// Jellyfin has no catalogue of everything a studio ever made, only what it has
/// indexed, so the second list is what turns this from a shelf into something
/// closer to a filmography.
class StudioDetails {
  const StudioDetails({
    this.studio,
    this.movies = const [],
    this.series = const [],
    int? movieCount,
    int? seriesCount,
    this.discoverMovies = const [],
    this.logoUrl,
    this.loading = true,
  })  : _movieCount = movieCount,
        _seriesCount = seriesCount;

  final ItemBaseModel? studio;
  final List<MovieModel> movies;
  final List<SeriesModel> series;

  final int? _movieCount;
  final int? _seriesCount;

  /// How many the library has, which is more than [movies] while the rest of
  /// a big studio is still coming.
  int get movieCount => _movieCount ?? movies.length;
  int get seriesCount => _seriesCount ?? series.length;

  /// Films by this studio that the server does not have.
  final List<SeerrDashboardPosterModel> discoverMovies;

  /// A logo from somewhere other than the library, for when Jellyfin holds no
  /// artwork of its own — which, for a studio, is most of the time.
  final String? logoUrl;

  final bool loading;

  bool get isEmpty => movies.isEmpty && series.isEmpty && discoverMovies.isEmpty;

  StudioDetails copyWith({
    ItemBaseModel? studio,
    List<MovieModel>? movies,
    List<SeriesModel>? series,
    int? movieCount,
    int? seriesCount,
    List<SeerrDashboardPosterModel>? discoverMovies,
    String? logoUrl,
    bool? loading,
  }) =>
      StudioDetails(
        studio: studio ?? this.studio,
        movies: movies ?? this.movies,
        series: series ?? this.series,
        movieCount: movieCount ?? _movieCount,
        seriesCount: seriesCount ?? _seriesCount,
        discoverMovies: discoverMovies ?? this.discoverMovies,
        logoUrl: logoUrl ?? this.logoUrl,
        loading: loading ?? this.loading,
      );
}

final studioDetailsProvider =
    StateNotifierProvider.autoDispose.family<StudioDetailsNotifier, StudioDetails, String>((ref, id) {
  return StudioDetailsNotifier(ref, id, ref.read(shownDetailsProvider).studio(id));
});

class StudioDetailsNotifier extends StateNotifier<StudioDetails> {
  StudioDetailsNotifier(this.ref, this.studioId, [StudioDetails? shown]) : super(shown ?? const StudioDetails());

  final Ref ref;
  final String studioId;

  late final JellyService api = ref.read(jellyApiProvider);
  late final SeerrService seerrApi = ref.read(seerrApiProvider);

  /// Two pages is around forty films — enough to be a filmography for all but
  /// the majors, without paging the whole of Warner Bros. into a phone.
  static const _discoverPages = 2;

  Future<void> fetch(ItemBaseModel? known) async {
    state = state.copyWith(studio: state.studio ?? known, loading: true);

    // The studio item itself carries the name and artwork; the caller only has
    // whatever the row it was tapped from happened to hold. What of theirs is
    // in the library is asked for by the studio's id, so it goes out at the
    // same time rather than after.
    final newest = Future.wait([
      _itemsOfType(BaseItemKind.movie, limit: _firstWorks),
      _itemsOfType(BaseItemKind.series, limit: _firstWorks),
    ])
      ..ignore();
    final rows = newest.then((results) => Future.wait([
          _andTheRest(BaseItemKind.movie, results.first),
          _andTheRest(BaseItemKind.series, results.last),
        ]))
      ..ignore();
    void show(List<ServerQueryResult> results) {
      if (!mounted) return;
      state = state.copyWith(
        movies: results.first.items.whereType<MovieModel>().toList(),
        series: results.last.items.whereType<SeriesModel>().toList(),
        movieCount: results.first.totalRecordCount,
        seriesCount: results.last.totalRecordCount,
        loading: false,
      );
    }

    // What Seerr has goes by the name alone, which the row it was tapped from
    // mostly knew.
    final early = state.studio?.name.isNotEmpty == true ? _findMissing() : null;

    final studio = await api.usersUserIdItemsItemIdGet(itemId: studioId);
    if (!mounted) return;
    if (studio.isSuccessful && studio.body != null) {
      state = state.copyWith(studio: studio.bodyOrThrow);
    }
    final missing = early ?? _findMissing();

    await Future.wait([
      newest.then((results) {
        // Shown before: the whole of it stays until the whole is in again.
        if (mounted && state.movies.isEmpty && state.series.isEmpty) show(results);
      }),
      rows.then(show),
      missing.then((found) async {
        if (found == null) return;
        final films = await found.films;
        if (mounted) state = state.copyWith(discoverMovies: films);
      }),
      // Only a logo the server cannot name itself is Seerr's: one put up
      // before the server had answered would be swapped for another.
      _fetchRemoteLogo().then((_) async {
        final logo = (await missing)?.logoUrl;
        if (mounted && state.logoUrl == null && logo != null) state = state.copyWith(logoUrl: logo);
      }),
    ]);
    if (mounted && state.studio != null) ref.read(shownDetailsProvider).keepStudio(studioId, state);
  }

  /// Ask the server what artwork its own metadata providers can see for this
  /// studio.
  ///
  /// This is how a logo arrives without the app holding a TMDB key of its own:
  /// the Jellyfin instance already has those providers configured, so it is the
  /// one that goes and looks. It needs an admin account and it may find
  /// nothing, in which case the page just carries the studio's name.
  /// The artwork the server's own metadata providers can see, when the library
  /// holds none. Shared with the search results, which ask the same question.
  Future<void> _fetchRemoteLogo() async {
    final images = state.studio?.images;
    if (images?.logo != null || images?.primary != null) return;

    final url = await ref.read(remoteItemImageProvider(studioId).future);
    if (!mounted || url == null) return;
    state = state.copyWith(logoUrl: url);
  }

  /// How many of the newest films and shows are asked for first: more than a
  /// screen of them, where a major studio has a thousand.
  static const _firstWorks = 100;

  Future<ServerQueryResult> _andTheRest(BaseItemKind type, ServerQueryResult newest) async {
    final items = newest.items;
    final all = items.length < _firstWorks || items.length >= (newest.totalRecordCount ?? items.length + 1)
        ? items
        : [...items, ...(await _itemsOfType(type, startIndex: items.length)).items];
    return ServerQueryResult(items: all, totalRecordCount: all.length);
  }

  Future<ServerQueryResult> _itemsOfType(BaseItemKind type, {int? startIndex, int? limit}) async {
    final response = await api.itemsGet(
      studioIds: [studioId],
      recursive: true,
      sortBy: [ItemSortBy.premieredate, ItemSortBy.productionyear, ItemSortBy.sortname],
      sortOrder: [SortOrder.descending],
      fields: [ItemFields.primaryimageaspectratio],
      includeItemTypes: [type],
      startIndex: startIndex,
      limit: limit,
    );
    return response.body ?? ServerQueryResult(items: const []);
  }

  /// TMDB knows studios by company id, and Jellyfin does not record one, so the
  /// name is the only way across. An exact match is required rather than the
  /// first hit: searching "A24" also returns companies that merely contain it.
  ///
  /// Null without one; the company's films come after its logo is known.
  Future<({String? logoUrl, Future<List<SeerrDashboardPosterModel>> films})?> _findMissing() async {
    final name = state.studio?.name;
    if (name == null || name.isEmpty) return null;
    if (ref.read(userProvider)?.seerrCredentials?.isConfigured != true) return null;

    final SeerrCompany company;
    try {
      final response = await seerrApi.searchCompany(query: name);
      final companies = response.body?.results ?? const <SeerrCompany>[];
      if (companies.isEmpty) return null;
      company = companies.firstWhere(
        (candidate) => candidate.name.toLowerCase() == name.toLowerCase(),
        orElse: () => companies.first,
      );
    } catch (_) {
      return null;
    }
    return (logoUrl: company.logoUrl, films: _missingFilmsOf(company));
  }

  Future<List<SeerrDashboardPosterModel>> _missingFilmsOf(SeerrCompany company) async {
    Future<List<SeerrDiscoverItem>> discover(int page) async {
      try {
        final response = await seerrApi.discoverMovies(
          studio: company.id,
          page: page,
          sortBy: 'popularity.desc',
        );
        return response.body?.results ?? const [];
      } catch (_) {
        return const [];
      }
    }

    final missing = <SeerrDashboardPosterModel>[];
    final seen = <String>{};
    final pages = await Future.wait([for (var page = 1; page <= _discoverPages; page++) discover(page)]);
    for (final items in pages) {
      if (items.isEmpty) break;

      for (final item in items) {
        // Anything the server already has is a row above this one.
        if (item.mediaInfo?.primaryJellyfinMediaId != null) continue;
        final poster = seerrApi.posterFromDiscoverItem(item);
        if (poster == null || !seen.add(poster.id)) continue;
        missing.add(poster);
      }
    }

    return missing;
  }
}
