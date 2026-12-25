import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/jellyfin/row_item_fields.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';

final musicDashboardProvider = StateNotifierProvider<MusicDashboardNotifier, MusicDashboardModel>((ref) {
  return MusicDashboardNotifier(ref);
});

enum MusicTrackSection {
  recentlyAdded,
  recentlyPlayed,
  recentlyFavorited,
}

class MusicDashboardModel {
  final bool loading;
  final List<PlaylistModel> playlists;
  final List<ItemBaseModel> recentlyAddedAlbums;
  final List<AudioModel> recentlyAddedSongs;
  final List<AudioModel> recentlyPlayedSongs;
  final List<ItemBaseModel> recentlyAddedArtists;
  final List<ItemBaseModel> mostPlayed;
  final List<AudioModel> recentlyFavoritedSongs;

  const MusicDashboardModel({
    this.loading = false,
    this.playlists = const [],
    this.recentlyAddedAlbums = const [],
    this.recentlyAddedSongs = const [],
    this.recentlyPlayedSongs = const [],
    this.recentlyAddedArtists = const [],
    this.mostPlayed = const [],
    this.recentlyFavoritedSongs = const [],
  });

  MusicDashboardModel copyWith({
    bool? loading,
    List<PlaylistModel>? playlists,
    List<ItemBaseModel>? recentlyAddedAlbums,
    List<AudioModel>? recentlyAddedSongs,
    List<AudioModel>? recentlyPlayedSongs,
    List<ItemBaseModel>? recentlyAddedArtists,
    List<ItemBaseModel>? mostPlayed,
    List<AudioModel>? recentlyFavoritedSongs,
  }) {
    return MusicDashboardModel(
      loading: loading ?? this.loading,
      playlists: playlists ?? this.playlists,
      recentlyAddedAlbums: recentlyAddedAlbums ?? this.recentlyAddedAlbums,
      recentlyAddedSongs: recentlyAddedSongs ?? this.recentlyAddedSongs,
      recentlyPlayedSongs: recentlyPlayedSongs ?? this.recentlyPlayedSongs,
      recentlyAddedArtists: recentlyAddedArtists ?? this.recentlyAddedArtists,
      mostPlayed: mostPlayed ?? this.mostPlayed,
      recentlyFavoritedSongs: recentlyFavoritedSongs ?? this.recentlyFavoritedSongs,
    );
  }
}

class MusicDashboardNotifier extends StateNotifier<MusicDashboardModel> {
  MusicDashboardNotifier(this.ref) : super(const MusicDashboardModel());

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  Future<List<ItemBaseModel>> fetchTrackQueue({
    required MusicTrackSection section,
    int limit = 200,
    int startIndex = 0,
  }) async {
    final isFavorite = section == MusicTrackSection.recentlyFavorited;
    final isRecentlyAdded = section == MusicTrackSection.recentlyAdded;

    final response = await api.itemsGet(
      includeItemTypes: [BaseItemKind.audio],
      sortBy: isRecentlyAdded ? [ItemSortBy.datecreated] : [ItemSortBy.dateplayed, ItemSortBy.datecreated],
      sortOrder: [SortOrder.descending],
      recursive: true,
      isPlayed: isRecentlyAdded ? null : true,
      isFavorite: isFavorite ? true : null,
      enableUserData: true,
      enableImages: true,
      imageTypeLimit: 1,
      fields: rowItemFields(),
      startIndex: startIndex,
      limit: limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? const <ItemBaseModel>[];
  }

  /// Moves on when the account is left; what was asked for before is not for
  /// the next one.
  int _accountsLeft = 0;

  /// What a row holds, or null where the server did not say: a row that could
  /// not be fetched stays as it was, and does not take the others with it.
  Future<List<ItemBaseModel>?> _row(Future<Response<ServerQueryResult>> request) async {
    try {
      return (await request).body?.items;
    } catch (_) {
      return null;
    }
  }

  Future<void> fetchMusicHome() async {
    if (state.loading) return;
    final account = _accountsLeft;
    bool sameAccount() => mounted && account == _accountsLeft;
    state = state.copyWith(loading: true);

    final enableImageTypes = [
      ImageType.primary,
      ImageType.backdrop,
      ImageType.thumb,
      ImageType.logo,
    ];

    final fields = rowItemFields([
      ItemFields.candelete,
      ItemFields.candownload,
      ItemFields.datecreated,
      ItemFields.tags,
    ]);

    try {
      const posterLimit = 16;
      const trackLimit = 20;

      final playlistsFuture = _row(api.itemsGet(
        includeItemTypes: [BaseItemKind.playlist],
        sortBy: [ItemSortBy.datecreated],
        sortOrder: [SortOrder.descending],
        recursive: true,
        enableImageTypes: enableImageTypes,
        fields: fields,
        enableTotalRecordCount: false,
        limit: posterLimit,
      ));

      final recentlyAddedAlbumsFuture = _row(api.itemsGet(
        includeItemTypes: [BaseItemKind.musicalbum],
        sortBy: [ItemSortBy.datecreated],
        sortOrder: [SortOrder.descending],
        recursive: true,
        enableImageTypes: enableImageTypes,
        fields: fields,
        enableTotalRecordCount: false,
        limit: posterLimit,
      ));

      final recentlyAddedSongsFuture = _row(api.itemsGet(
        includeItemTypes: [BaseItemKind.audio],
        sortBy: [ItemSortBy.datecreated],
        sortOrder: [SortOrder.descending],
        recursive: true,
        enableImageTypes: enableImageTypes,
        fields: fields,
        enableTotalRecordCount: false,
        limit: trackLimit,
      ));

      final recentlyAddedArtistsFuture = _row(api.itemsGet(
        includeItemTypes: [BaseItemKind.musicartist],
        sortBy: [ItemSortBy.datecreated],
        sortOrder: [SortOrder.descending],
        recursive: true,
        enableImageTypes: enableImageTypes,
        fields: fields,
        enableTotalRecordCount: false,
        limit: posterLimit,
      ));

      final mostPlayedFuture = _row(api.itemsGet(
        includeItemTypes: [BaseItemKind.musicalbum],
        sortBy: [ItemSortBy.playcount],
        sortOrder: [SortOrder.descending],
        recursive: true,
        enableImageTypes: enableImageTypes,
        fields: fields,
        enableTotalRecordCount: false,
        limit: posterLimit,
      ));

      final recentlyPlayedSongsFuture = _row(api.itemsGet(
        includeItemTypes: [BaseItemKind.audio],
        sortBy: [ItemSortBy.dateplayed, ItemSortBy.datecreated],
        sortOrder: [SortOrder.descending],
        recursive: true,
        isPlayed: true,
        enableImageTypes: enableImageTypes,
        fields: fields,
        enableTotalRecordCount: false,
        limit: trackLimit,
      ));

      final recentlyFavoritedSongsFuture = _row(api.itemsGet(
        includeItemTypes: [BaseItemKind.audio],
        sortBy: [ItemSortBy.dateplayed, ItemSortBy.datecreated],
        sortOrder: [SortOrder.descending],
        recursive: true,
        isFavorite: true,
        enableImageTypes: enableImageTypes,
        fields: fields,
        enableTotalRecordCount: false,
        limit: trackLimit,
      ));

      // Shown in the order they have on the page, each as soon as the ones
      // above it are there: the page fills from the top instead of waiting for
      // the slowest, and nothing already there is pushed down.
      final playlists = await playlistsFuture;
      if (!sameAccount()) return;
      state = state.copyWith(playlists: playlists?.whereType<PlaylistModel>().toList());

      final recentlyAddedAlbums = await recentlyAddedAlbumsFuture;
      if (!sameAccount()) return;
      state = state.copyWith(recentlyAddedAlbums: recentlyAddedAlbums);

      // One row with three tabs.
      final [added, played, favorited] = await Future.wait([
        recentlyAddedSongsFuture,
        recentlyPlayedSongsFuture,
        recentlyFavoritedSongsFuture,
      ]);
      if (!sameAccount()) return;
      state = state.copyWith(
        recentlyAddedSongs: added?.whereType<AudioModel>().toList(),
        recentlyPlayedSongs: played?.whereType<AudioModel>().toList(),
        recentlyFavoritedSongs: favorited?.whereType<AudioModel>().toList(),
      );

      final recentlyAddedArtists = await recentlyAddedArtistsFuture;
      if (!sameAccount()) return;
      state = state.copyWith(recentlyAddedArtists: recentlyAddedArtists);

      final mostPlayed = await mostPlayedFuture;
      if (!sameAccount()) return;
      state = state.copyWith(mostPlayed: mostPlayed);
    } finally {
      if (sameAccount()) state = state.copyWith(loading: false);
    }
  }

  void clear() {
    _accountsLeft++;
    state = const MusicDashboardModel();
  }
}
