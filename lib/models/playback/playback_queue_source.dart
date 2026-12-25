import 'dart:collection';
import 'dart:math' show min;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/jellyfin/row_item_fields.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/playback/shuffled_items.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/util/provider_reader.dart';

export 'package:chudder/util/provider_reader.dart';

abstract class PlaybackQueueSource {
  final int limit;

  const PlaybackQueueSource({required this.limit});

  bool get supportsRefill => false;

  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex});
}

class ArtistLatestTracksQueueSource extends PlaybackQueueSource {
  final String artistId;

  const ArtistLatestTracksQueueSource({
    required this.artistId,
    required super.limit,
  });

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).itemsGet(
      parentId: artistId,
      includeItemTypes: [BaseItemKind.audio],
      enableUserData: true,
      enableImages: true,
      recursive: true,
      imageTypeLimit: 1,
      startIndex: startIndex,
      fields: [ItemFields.primaryimageaspectratio],
      sortBy: [
        ItemSortBy.playcount,
        ItemSortBy.productionyear,
        ItemSortBy.premieredate,
        ItemSortBy.datecreated,
        ItemSortBy.sortname,
      ],
      sortOrder: [SortOrder.descending],
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class ArtistFavoriteQueueSource extends PlaybackQueueSource {
  final String artistId;

  const ArtistFavoriteQueueSource({
    required this.artistId,
    required super.limit,
  });

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).itemsGet(
      artistIds: [artistId],
      includeItemTypes: [BaseItemKind.audio],
      recursive: true,
      sortBy: [
        ItemSortBy.album,
        ItemSortBy.parentindexnumber,
        ItemSortBy.indexnumber,
        ItemSortBy.sortname,
      ],
      isFavorite: true,
      sortOrder: [SortOrder.ascending],
      enableTotalRecordCount: false,
      collapseBoxSetItems: false,
      startIndex: startIndex,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class ArtistCatalogQueueSource extends PlaybackQueueSource {
  final String artistId;

  ArtistCatalogQueueSource({
    required this.artistId,
    required super.limit,
  });

  final _places = _ListPlaces();

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final from = startIndex ?? 0;
    final place = _places.at(from, lists: 1).single ?? 0;
    final response = await read(jellyApiProvider).itemsGet(
      artistIds: [artistId],
      includeItemTypes: [BaseItemKind.audio],
      recursive: true,
      sortBy: [
        ItemSortBy.album,
        ItemSortBy.parentindexnumber,
        ItemSortBy.indexnumber,
        ItemSortBy.sortname,
      ],
      sortOrder: [SortOrder.ascending],
      enableTotalRecordCount: false,
      collapseBoxSetItems: false,
      startIndex: place,
      limit: limit ?? this.limit,
    );

    final songs = response.body?.items.whereType<AudioModel>().toList() ?? [];
    _places.note(from + songs.length, [place + songs.length]);
    return songs;
  }
}

/// The songs one of the music home's lists goes on with: the first [limit] of
/// it, and no further.
class MusicSectionQueueSource extends PlaybackQueueSource {
  const MusicSectionQueueSource({required this.fetch, required super.limit});

  final Future<List<ItemBaseModel>> Function(int startIndex, int limit) fetch;

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final from = startIndex ?? 0;
    final left = this.limit - from;
    return left <= 0 ? const [] : fetch(from, min(limit ?? this.limit, left));
  }
}

/// How far into each of its lists a queue source has read, by how much of the
/// queue that made. The player asks for more by the length of its queue, which
/// is no place in any one list: several libraries fill it side by side, and a
/// playlist holds more than songs.
///
/// Kept by that length rather than as one cursor, so a page that failed, or
/// the same queue started again, reads the same places again.
class _ListPlaces {
  final _byQueueLength = SplayTreeMap<int, List<int?>>();

  /// Where each of [lists] goes on for a queue of [length], null for one that
  /// has no more. A length never handed out - the queue was edited - goes on
  /// from the last known place before it: repeats are left out of the queue,
  /// and nothing is skipped.
  List<int?> at(int length, {required int lists}) =>
      _byQueueLength[length] ??
      _byQueueLength[_byQueueLength.lastKeyBefore(length)] ??
      List<int?>.filled(lists, 0);

  void note(int length, List<int?> places) => _byQueueLength[length] = places;
}

class PlaylistAudioQueueSource extends PlaybackQueueSource {
  final String playlistId;

  PlaylistAudioQueueSource({required this.playlistId, required super.limit, required this.shuffle});

  @override
  bool get supportsRefill => true;

  final bool shuffle;

  final _places = _ListPlaces();
  ShuffledItems<AudioModel>? _shuffled;

  /// The reader of the latest call: the one that started the queue can be
  /// gone by the time it is added to.
  late ProviderReader _read;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final count = limit ?? this.limit;
    final from = startIndex ?? 0;
    if (shuffle) {
      _read = read;
      return (_shuffled ??= _shuffledSongs()).page(from, count);
    }

    var place = _places.at(from, lists: 1).single;
    while (place != null) {
      final response = await read(jellyApiProvider).playlistsPlaylistIdItemsGet(
        playlistId: playlistId,
        startIndex: place,
        limit: count,
        enableUserData: true,
        enableImages: true,
        imageTypeLimit: 1,
        fields: rowItemFields(),
      );
      final items = response.body?.items ?? const <ItemBaseModel>[];
      place = items.length < count ? null : place + items.length;
      final songs = items.whereType<AudioModel>().toList();
      // A stretch of films among the songs is not the end of them.
      if (songs.isEmpty) continue;
      _places.note(from + songs.length, [place]);
      return songs;
    }
    return const [];
  }

  ShuffledItems<AudioModel> _shuffledSongs() => ShuffledItems(
        sources: [
          ShuffleSource(
            draw: (limit) async {
              final response = await _read(jellyApiProvider).itemsGet(
                parentId: playlistId,
                includeItemTypes: [BaseItemKind.audio],
                recursive: true,
                sortBy: [ItemSortBy.random],
                sortOrder: [SortOrder.ascending],
                enableTotalRecordCount: false,
                collapseBoxSetItems: false,
                limit: limit,
              );
              return response.body?.items ?? const [];
            },
            loadIds: () async {
              final all = await _read(jellyApiProvider).itemSummariesGet(
                parentId: playlistId,
                includeItemTypes: [BaseItemKind.audio],
                recursive: true,
                collapseBoxSetItems: false,
              );
              return [for (final song in all) song.id];
            },
          ),
        ],
        loadByIds: (ids) => _songsByIds(_read, ids),
      );
}

Future<List<ItemBaseModel>> _songsByIds(ProviderReader read, List<String> ids) =>
    loadInGroups(ids, idsPerRequest, (some) async {
      final response = await read(jellyApiProvider).itemsGet(
        ids: some,
        fields: rowItemFields(),
        enableImages: true,
        enableUserData: true,
        enableTotalRecordCount: false,
        imageTypeLimit: 1,
      );
      return response.body?.items ?? const [];
    });

class AlbumInstantMixQueueSource extends PlaybackQueueSource {
  final String albumId;

  const AlbumInstantMixQueueSource({
    required this.albumId,
    required super.limit,
  });

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).albumInstantMixGet(
      itemId: albumId,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class ArtistInstantMixQueueSource extends PlaybackQueueSource {
  final String artistId;

  const ArtistInstantMixQueueSource({
    required this.artistId,
    required super.limit,
  });

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).artistInstantMixGet(
      itemId: artistId,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class AudioInstantMixQueueSource extends PlaybackQueueSource {
  final String audioId;

  const AudioInstantMixQueueSource({
    required this.audioId,
    required super.limit,
  });

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final response = await read(jellyApiProvider).audioInstantMixGet(
      itemId: audioId,
      limit: limit ?? this.limit,
    );

    return response.body?.items.whereType<AudioModel>().toList() ?? [];
  }
}

class LibraryMusicQueueSource extends PlaybackQueueSource {
  final LibrarySearchModel libraryState;
  final List<String?> parentId;
  final bool? recursive;
  final bool shuffle;

  final _places = _ListPlaces();
  ShuffledItems<AudioModel>? _shuffled;

  /// The reader of the latest call: the one that started the queue can be
  /// gone by the time it is added to.
  late ProviderReader _read;

  LibraryMusicQueueSource({
    required this.libraryState,
    required this.parentId,
    required this.recursive,
    required this.shuffle,
    required super.limit,
  });

  @override
  bool get supportsRefill => true;

  @override
  Future<List<ItemBaseModel>> fetchQueue(ProviderReader read, {int? limit, int? startIndex}) async {
    final count = limit ?? this.limit;
    final from = startIndex ?? 0;
    // A library shown in Random order plays in one too.
    if (shuffle || libraryState.filters.sortingOption == SortingOptions.random) {
      _read = read;
      return (_shuffled ??= _shuffledSongs()).page(from, count);
    }

    final places = _places.at(from, lists: parentId.length);
    final pages = await Future.wait([
      for (final (index, id) in parentId.indexed)
        if (places[index] case final place?)
          _songs(read, id, sortBy: libraryState.filters.sortingOption.toSortBy, startIndex: place, limit: count)
        else
          Future.value(const <ItemBaseModel>[]),
    ]);
    final songs = [for (final page in pages) ...page.whereType<AudioModel>()];
    _places.note(from + songs.length, [
      for (final (index, page) in pages.indexed)
        if (places[index] case final place? when page.length >= count) place + page.length else null,
    ]);
    return songs;
  }

  Future<List<ItemBaseModel>> _songs(
    ProviderReader read,
    String? id, {
    required List<ItemSortBy> sortBy,
    int? startIndex,
    required int limit,
  }) async {
    final filters = libraryState.filters;
    final response = await read(jellyApiProvider).itemsGet(
      parentId: id,
      searchTerm: filters.searchQuery.isNotEmpty ? filters.searchQuery : null,
      genres: filters.genres.included,
      tags: filters.tags.included,
      recursive: recursive,
      officialRatings: filters.officialRatings.included,
      years: filters.years.included,
      isMissing: false,
      limit: limit,
      startIndex: startIndex,
      collapseBoxSetItems: false,
      studioIds: filters.studios.included.map((e) => e.id).toList(),
      sortBy: sortBy,
      sortOrder: [filters.sortOrder.sortOrder],
      fields: rowItemFields(),
      filters: _itemFilters,
      includeItemTypes: [BaseItemKind.audio],
      enableImages: true,
      enableUserData: true,
      enableTotalRecordCount: false,
      imageTypeLimit: 1,
    );
    return response.body?.items ?? const [];
  }

  List<ItemFilter> get _itemFilters => [
        ...libraryState.filters.itemFilters.included,
        if (libraryState.filters.favourites == true) ItemFilter.isfavorite,
      ];

  ShuffledItems<AudioModel> _shuffledSongs() {
    final filters = libraryState.filters;
    return ShuffledItems(
      sources: [
        for (final id in parentId)
          ShuffleSource(
            draw: (limit) => _songs(_read, id, sortBy: [ItemSortBy.random], limit: limit),
            loadIds: () async {
              final all = await _read(jellyApiProvider).itemSummariesGet(
                parentId: id,
                searchTerm: filters.searchQuery.isNotEmpty ? filters.searchQuery : null,
                genres: filters.genres.included,
                tags: filters.tags.included,
                recursive: recursive,
                officialRatings: filters.officialRatings.included,
                years: filters.years.included,
                isMissing: false,
                collapseBoxSetItems: false,
                studioIds: filters.studios.included.map((e) => e.id).toList(),
                filters: _itemFilters,
                includeItemTypes: [BaseItemKind.audio],
              );
              return [for (final song in all) song.id];
            },
          ),
      ],
      loadByIds: (ids) => _songsByIds(_read, ids),
    );
  }
}
