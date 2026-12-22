import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/items/collection_details_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/recent_cache.dart';

/// The detail pages opened last, as they were when they closed, so opening one
/// again shows all of it at once - its episodes, its extras, what is like it -
/// while the page asks the server again behind that.
///
/// The pages' own providers go with the page, and with them everything it had
/// been told: going back to a show after looking at one of its actors started
/// from the poster again. One account's only; another signing in starts empty.
final shownDetailsProvider = Provider<ShownDetails>((ref) {
  ref.watch(userProvider.select(homeSnapshotOwner));
  final shown = ShownDetails(ref);
  // On the notifier itself: nothing listens to this provider, and Riverpod
  // holds back what a provider nobody listens to has subscribed to.
  ref.onDispose(ref.read(userDataUpdatesProvider.notifier).addListener(shown._apply, fireImmediately: false));
  return shown;
});

class ShownDetails {
  ShownDetails(this._ref);

  final Ref _ref;

  /// Of each kind. A long show is a few hundred episodes, and a television has
  /// little to spare.
  static const _kept = 12;

  final RecentCache<String, MovieModel> _films = RecentCache(_kept);
  final RecentCache<String, SeriesModel> _shows = RecentCache(_kept);
  final RecentCache<String, CollectionDetails> _collections = RecentCache(_kept);

  /// Offline the pages are made of what is downloaded, not of what the server
  /// had when it was there.
  T? _online<T>(T? kept) => kept == null || _ref.read(offlineStateProvider) ? null : kept;

  MovieModel? film(String id) => _online(_films.get(id));
  SeriesModel? show(String id) => _online(_shows.get(id));
  CollectionDetails? collection(String id) => _online(_collections.get(id));

  /// [film] with the tracks the server gave it: what was picked on the page
  /// goes with the page.
  void keepFilm(MovieModel film, MediaStreamsModel streams) => _films[film.id] = film.copyWith(mediaStreams: streams);

  /// [show] with its episodes as the show's own list has them. The streams of
  /// the ones looked at, and any picked, are asked for again as always.
  void keepShow(SeriesModel show) => _shows[show.id] = show.copyWith(
        selectedEpisode: null,
        availableEpisodes: show.availableEpisodes?.map(_asListed).toList(),
      );

  void keepCollection(String id, CollectionDetails details) =>
      _collections[id] = details.copyWith(nextFull: () => null, loading: false);

  static EpisodeModel _asListed(EpisodeModel episode) => episode.copyWith(
        mediaStreams: MediaStreamsModel(versionStreams: const []),
        chapters: const [],
        overview: episode.overview.copyWith(people: const []),
      );

  /// Watched or marked since: the pages open on it as it is now.
  void _apply(UserDataUpdate? update) {
    if (update == null) return;
    for (final id in _films.keys.where((id) => update[id] != null).toList()) {
      _films[id] = _films.peek(id)!.copyWith(userData: update[id]!);
    }
    for (final id in _shows.keys.toList()) {
      final show = _shows.peek(id)!;
      final episodes = show.availableEpisodes;
      if (update[id] == null && !(episodes?.any((episode) => update[episode.id] != null) ?? false)) continue;
      _shows[id] = show.copyWith(
        userData: update[id] ?? show.userData,
        availableEpisodes: [
          for (final episode in episodes ?? const <EpisodeModel>[])
            episode.copyWith(userData: update[episode.id] ?? episode.userData),
        ],
      );
    }
    for (final id in _collections.keys.toList()) {
      final details = _collections.peek(id)!;
      if (!details.children.any((child) => update[child.id] != null)) continue;
      _collections[id] = details.copyWith(
        children: [
          for (final child in details.children) child.copyWith(userData: update[child.id] ?? child.userData),
        ],
      );
    }
  }
}
