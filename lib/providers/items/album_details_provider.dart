import 'dart:developer';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:logging/logging.dart' as logging;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/items/shown_details_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/sync_provider.dart';

final albumDetailsProvider =
    StateNotifierProvider.autoDispose.family<AlbumDetailsNotifier, AlbumModel?, String>((ref, id) {
  return AlbumDetailsNotifier(ref, ref.read(shownDetailsProvider).album(id));
});

/// Every await below is followed by a look at [mounted]: the page can be left
/// while a request is out, and its answer written into the notifier the page
/// took with it threw.
class AlbumDetailsNotifier extends StateNotifier<AlbumModel?> {
  AlbumDetailsNotifier(this.ref, [super.shown]);

  final Ref ref;
  late final JellyService api = ref.read(jellyApiProvider);

  Future<Response?> fetchDetails(ItemBaseModel item) async {
    if (item is AlbumModel) {
      state = state ?? item;
    }

    // The album's id is all the track list needs, so it goes out alongside
    // the album itself instead of after it. The "more from" row needs the
    // album's parent, which the tapped card usually carries already; only a
    // card without one has to wait for the album first.
    final seed = state;
    final relatedFromSeed = seed != null && _canFetchRelated(seed);
    final itemFuture = api.usersUserIdItemsItemIdGet(itemId: item.id);
    final rows = <Future<void>>[
      if (seed != null) fetchTracks(),
      if (relatedFromSeed) fetchArtistRelated(),
    ];

    final response = await itemFuture;
    if (!mounted) return response;
    if (!response.isSuccessful || response.body == null) {
      await Future.wait(rows);
      return response;
    }

    final newState = response.bodyOrThrow as AlbumModel;
    state = newState.copyWith(
      images: newState.images ?? state?.images,
      artistIds: newState.artistIds.isNotEmpty ? newState.artistIds : state?.artistIds ?? [],
      albumArtist: newState.albumArtist.isNotEmpty ? newState.albumArtist : state?.albumArtist ?? '',
      albumArtistIds: newState.albumArtistIds.isNotEmpty ? newState.albumArtistIds : state?.albumArtistIds ?? [],
      tracks: state?.tracks ?? const [],
      relatedAlbums: state?.relatedAlbums ?? const [],
      relatedTracks: state?.relatedTracks ?? const [],
    );
    await Future.wait([
      ...rows,
      if (seed == null) fetchTracks(),
      if (!relatedFromSeed) fetchArtistRelated(),
    ]);
    final shown = mounted ? state : null;
    if (shown != null) ref.read(shownDetailsProvider).keepAlbum(shown);
    return response;
  }

  bool _canFetchRelated(AlbumModel album) =>
      album.artistId.isNotEmpty && (album.artistIds.isNotEmpty || album.albumArtistIds.isNotEmpty);

  Future<void> fetchTracks() async {
    if (state == null) return;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      final tracks = (await ref.read(syncProvider.notifier).getChildren(state!.id))
          .map((item) => item.itemModel)
          .whereType<AudioModel>()
          .toList();
      if (!mounted) return;
      state = state?.copyWith(tracks: tracks);
      return;
    }

    try {
      final response = await api.itemsGet(
        parentId: state!.id,
        includeItemTypes: [BaseItemKind.audio],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: [
          ItemFields.primaryimageaspectratio,
          ItemFields.mediasourcecount,
          ItemFields.childcount,
        ],
        sortBy: [ItemSortBy.sortname, ItemSortBy.parentindexnumber],
        sortOrder: [SortOrder.ascending],
        limit: 100,
      );
      if (!mounted) return;

      final tracks = response.body?.items.whereType<AudioModel>().toList();
      if (tracks != null) {
        state = state?.copyWith(tracks: tracks);
      }
    } catch (error, stack) {
      log('Failed to fetch album tracks for ${state?.id} due to $error',
          level: logging.Level.WARNING.value, error: error, stackTrace: stack);
    }
  }

  Future<void> fetchArtistRelated() async {
    if (state == null) return;
    if (ref.read(connectivityStatusProvider) == ConnectionState.offline) {
      // The albums stored next to this one, under the artist it was synced
      // with; its parent from the server is the folder it sits in.
      final synced = await ref.read(syncProvider.notifier).getSyncedItem(state!.id);
      if (!mounted || state == null) return;
      final artistId = synced?.parentId ?? state!.artistId;
      if (artistId.isEmpty) return;

      final children = await ref.read(syncProvider.notifier).getChildren(artistId);
      if (!mounted) return;
      final albums = children
          .map((item) => item.itemModel)
          .whereType<AlbumModel>()
          .where((album) => album.id != state!.id)
          .toList();

      state = state?.copyWith(relatedAlbums: albums);
      return;
    }

    try {
      final artistIds = state!.artistIds.isNotEmpty ? state!.artistIds : state!.albumArtistIds;
      if (artistIds.isEmpty) return;

      // The artist's albums, as the artist page lists them; the album's parent
      // is the folder it sits in, which listed that folder's albums instead.
      final albumsResponse = await api.itemsGet(
        parentId: state!.artistId,
        includeItemTypes: [BaseItemKind.musicalbum],
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: [ItemFields.primaryimageaspectratio],
        sortBy: [ItemSortBy.sortname],
        sortOrder: [SortOrder.ascending],
        limit: 25,
      );
      if (!mounted) return;

      final relatedAlbums =
          albumsResponse.body?.items.whereType<AlbumModel>().where((album) => album.id != state!.id).toList();

      if (relatedAlbums != null) {
        state = state?.copyWith(relatedAlbums: relatedAlbums);
      }
    } catch (error, stack) {
      log('Failed to fetch related album items for ${state?.id} due to $error',
          level: logging.Level.WARNING.value, error: error, stackTrace: stack);
    }
  }
}
