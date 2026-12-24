import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/models/seerr/seerr_item_models.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_service_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/seerr/seerr_models.dart';

part 'seerr_dashboard_provider.g.dart';

typedef _Title = (int? tmdbId, int? tvdbId);

/// The titles one load of the tab has asked for.
typedef _AskedTitles = Map<_Title, Future<SeerrDashboardPosterModel?>>;

/// Kept, so the tab opens on the rows it had and asks for them again behind
/// that. Another account, or another Seerr, starts over.
@Riverpod(keepAlive: true)
class SeerrDashboard extends _$SeerrDashboard {
  @override
  SeerrDashboardModel build() {
    ref.watch(userProvider.select((user) => (user?.id, user?.seerrCredentials?.serverUrl)));
    return const SeerrDashboardModel();
  }

  SeerrService get api => ref.read(seerrApiProvider);

  Future<void> fetchDashboard() async {
    final _AskedTitles asked = {};
    // Who the user is decides only whether there is a recently added row; the
    // others go out at once, and so does that one when the user is known.
    // Failing here - Seerr out of reach, as it is away from home without a
    // connection - is not the rows' failure.
    final user = ref
        .read(seerrUserProvider.notifier)
        .refreshUser()
        .then<void>((_) {}, onError: (_) {});
    await Future.wait([
      if (ref.read(seerrUserProvider) != null) ...[user, _fetchRecentlyAdded(asked)] else user.then((_) => _fetchRecentlyAdded(asked)),
      _fetchRecentRequests(asked),
      fetchTrending(),
      fetchPopularMovies(),
      fetchPopularSeries(),
      fetchExpectedMovies(),
      fetchExpectedSeries(),
    ]);
  }

  Future<void> _fetchRecentlyAdded(_AskedTitles asked) async {
    try {
      final user = ref.read(seerrUserProvider);
      if (user != null && !user.canViewRecent) {
        state = state.copyWith(recentlyAdded: const []);
        return;
      }

      final response = await api.media(
        filter: MediaFilter.allavailable,
        take: 10,
        sort: MediaSort.mediaadded,
        skip: 0,
      );

      if (!response.isSuccessful || response.body == null) {
        return;
      }

      final media = response.body?.results ?? const <SeerrMedia>[];
      final posters = await _postersFrom(media, (item) => _posterForMedia(item, asked));

      state = state.copyWith(recentlyAdded: posters);
    } catch (_) {
      return;
    }
  }

  Future<void> _fetchRecentRequests(_AskedTitles asked) async {
    try {
      final response = await api.listRequests(
        filter: RequestFilter.all,
        take: 10,
        skip: 0,
        sort: RequestSort.modified,
        sortDirection: SortDirection.desc,
      );

      if (!response.isSuccessful || response.body == null) {
        return;
      }

      final requests = response.body?.results ?? const [];
      final items = await _postersFrom(requests, (item) => _posterForRequest(item, asked));

      state = state.copyWith(recentRequests: items);
    } catch (_) {
      return;
    }
  }

  Future<void> fetchTrending() async =>
      _safeSet(() => api.discoverTrending(), (items) => state.copyWith(trending: items));

  Future<void> fetchPopularMovies() async =>
      _safeSet(() => api.discoverPopularMovies(), (items) => state.copyWith(popularMovies: items));

  Future<void> fetchPopularSeries() async =>
      _safeSet(() => api.discoverPopularSeries(), (items) => state.copyWith(popularSeries: items));

  Future<void> fetchExpectedMovies() async =>
      _safeSet(() => api.discoverExpectedMovies(), (items) => state.copyWith(expectedMovies: items));

  Future<void> fetchExpectedSeries() async =>
      _safeSet(() => api.discoverExpectedSeries(), (items) => state.copyWith(expectedSeries: items));

  /// The poster for a title Seerr only gave the ids of: a request for its full
  /// details. A title just requested and just added is in both rows, and is
  /// asked for once.
  Future<SeerrDashboardPosterModel?> _posterFor(int? tmdbId, int? tvdbId, _AskedTitles asked) =>
      asked[(tmdbId, tvdbId)] ??= api.fetchDashboardPosterFromIds(tmdbId: tmdbId, tvdbId: tvdbId);

  Future<SeerrDashboardPosterModel?> _posterForMedia(SeerrMedia media, _AskedTitles asked) async {
    final tmdbId = media.tmdbId;
    final tvdbId = media.tvdbId;
    if (tmdbId == null && tvdbId == null) return null;
    return _posterFor(tmdbId, tvdbId, asked);
  }

  Future<SeerrDashboardPosterModel?> _posterForRequest(SeerrMediaRequest request, _AskedTitles asked) async {
    final media = request.media;
    if (media == null) return null;
    final tmdbId = media.tmdbId;
    final tvdbId = media.tvdbId;
    if (tmdbId == null && tvdbId == null) return null;

    final poster = await _posterFor(tmdbId, tvdbId, asked);
    if (poster == null) return null;

    List<int>? requestedSeasons;
    if (poster.mediaInfo?.seasons != null) {
      requestedSeasons = poster.mediaInfo!.seasons!
          .where((season) => season.seasonNumber != null && request.seasons?.contains(season.seasonNumber) == true)
          .map((season) => season.seasonNumber!)
          .toList();
    }

    final requestedByUser = request.requestedBy;
    SeerrUserModel? processedUser;

    if (requestedByUser != null) {
      final avatar = requestedByUser.avatar;
      if (avatar != null && avatar.isNotEmpty) {
        final serverUrl = ref.read(userProvider)?.seerrCredentials?.serverUrl;
        final resolvedAvatar = resolveServerUrl(path: avatar, serverUrl: serverUrl);

        processedUser = resolvedAvatar != avatar ? requestedByUser.copyWith(avatar: resolvedAvatar) : requestedByUser;
      } else {
        processedUser = requestedByUser;
      }
    }

    return poster.copyWith(
      requestedBy: processedUser,
      requestedSeasons: requestedSeasons,
    );
  }

  Future<void> _safeSet(
    Future<List<SeerrDashboardPosterModel>> Function() load,
    SeerrDashboardModel Function(List<SeerrDashboardPosterModel>) apply,
  ) async {
    try {
      final items = await load();
      state = apply(items);
    } catch (_) {
      return;
    }
  }

  Future<List<SeerrDashboardPosterModel>> _postersFrom<T>(
    Iterable<T> items,
    Future<SeerrDashboardPosterModel?> Function(T item) mapper,
  ) async {
    final futures = items.map((item) => mapper(item)).toList();
    final results = await Future.wait(futures);
    return results.whereType<SeerrDashboardPosterModel>().toList(growable: false);
  }

  void clear() => state = const SeerrDashboardModel();
}
