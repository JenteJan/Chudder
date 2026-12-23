import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/items/collection_details_provider.dart';
import 'package:chudder/providers/items/studio_details_provider.dart';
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

  final _Kept<MovieModel> _films = _Kept((film, update) => film.copyWith(userData: update.of(film)));
  final _Kept<SeriesModel> _shows = _Kept(
    (show, update) => show.copyWith(
      userData: update.of(show),
      availableEpisodes: update.over(show.availableEpisodes ?? const []),
    ),
  );
  final _Kept<CollectionDetails> _collections = _Kept(
    (details, update) => details.copyWith(children: update.over(details.children)),
  );
  final _Kept<StudioDetails> _studios = _Kept(
    (details, update) => details.copyWith(movies: update.over(details.movies), series: update.over(details.series)),
  );
  final _Kept<AlbumModel> _albums = _Kept(
    (album, update) => album.copyWith(userData: update.of(album), tracks: update.over(album.tracks)),
  );
  final _Kept<ArtistModel> _artists = _Kept(
    (artist, update) => artist.copyWith(
      userData: update.of(artist),
      albums: update.over(artist.albums),
      tracks: update.over(artist.tracks),
    ),
  );

  /// Offline the pages are made of what is downloaded, not of what the server
  /// had when it was there.
  T? _online<T>(T? kept) => kept == null || _ref.read(offlineStateProvider) ? null : kept;

  MovieModel? film(String id) => _online(_films.byId.get(id));
  SeriesModel? show(String id) => _online(_shows.byId.get(id));
  CollectionDetails? collection(String id) => _online(_collections.byId.get(id));
  StudioDetails? studio(String id) => _online(_studios.byId.get(id));
  AlbumModel? album(String id) => _online(_albums.byId.get(id));
  ArtistModel? artist(String id) => _online(_artists.byId.get(id));

  /// [film] with the tracks the server gave it: what was picked on the page
  /// goes with the page.
  void keepFilm(MovieModel film, MediaStreamsModel streams) =>
      _films.byId[film.id] = film.copyWith(mediaStreams: streams);

  /// [show] with its episodes as the show's own list has them. The streams of
  /// the ones looked at, and any picked, are asked for again as always.
  void keepShow(SeriesModel show) => _shows.byId[show.id] = show.copyWith(
        selectedEpisode: null,
        availableEpisodes: show.availableEpisodes?.map(_asListed).toList(),
      );

  void keepCollection(String id, CollectionDetails details) =>
      _collections.byId[id] = details.copyWith(nextFull: () => null, loading: false);

  void keepStudio(String id, StudioDetails details) => _studios.byId[id] = details;

  void keepAlbum(AlbumModel album) => _albums.byId[album.id] = album;

  void keepArtist(ArtistModel artist) => _artists.byId[artist.id] = artist;

  static EpisodeModel _asListed(EpisodeModel episode) => episode.copyWith(
        mediaStreams: MediaStreamsModel(versionStreams: const []),
        chapters: const [],
        overview: episode.overview.copyWith(people: const []),
      );

  /// Watched or marked since: the pages open on it as it is now.
  void _apply(UserDataUpdate? update) {
    if (update == null) return;
    for (final kept in [_films, _shows, _collections, _studios, _albums, _artists]) {
      kept.apply(update);
    }
  }
}

/// The pages of one kind opened last, and how one takes in what was watched.
class _Kept<T> {
  _Kept(this._withUpdate);

  /// A long show is a few hundred episodes, and a television has little to
  /// spare.
  static const _capacity = 12;

  final RecentCache<String, T> byId = RecentCache(_capacity);
  final T Function(T page, UserDataUpdate update) _withUpdate;

  void apply(UserDataUpdate update) {
    for (final id in byId.keys.toList()) {
      byId[id] = _withUpdate(byId.peek(id) as T, update);
    }
  }
}

extension on UserDataUpdate {
  UserData of(ItemBaseModel item) => this[item.id] ?? item.userData;

  /// [items] with what this says of them; the same list when that is nothing.
  List<E> over<E extends ItemBaseModel>(List<E> items) => items.any((item) => this[item.id] != null)
      ? [for (final item in items) this[item.id] == null ? item : item.copyWith(userData: this[item.id]) as E]
      : items;
}
