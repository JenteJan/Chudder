import 'package:collection/collection.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/playback/playback_queue_source.dart';
import 'package:chudder/models/playback/shuffled_items.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/util/map_bool_helper.dart';

class PhotoQueueSource {
  final LibrarySearchModel libraryState;
  final List<String>? parentIds;
  final bool? recursive;
  final bool shuffle;
  final int limit;

  List<int>? _libraryCountsCache;
  int? _totalCountCache;

  ShuffledItems<PhotoModel>? _shuffled;

  /// The reader of the latest call: the page that started the shuffle can be
  /// gone by the time more is asked for.
  late ProviderReader _read;

  PhotoQueueSource({
    required this.libraryState,
    required this.parentIds,
    required this.recursive,
    required this.shuffle,
    required this.limit,
  });

  List<int> _calculateDistribution(int targetItems, List<int> librarySizes) {
    List<int> dist = List.filled(librarySizes.length, 0);
    int remaining = targetItems;

    while (remaining > 0) {
      bool hasActive = false;
      for (int i = 0; i < librarySizes.length && remaining > 0; i++) {
        if (dist[i] < librarySizes[i]) {
          dist[i]++;
          remaining--;
          hasActive = true;
        }
      }
      if (!hasActive) break;
    }
    return dist;
  }

  /// The photos from place [startIndex] on, how many there are altogether,
  /// and whether these are the [last] of them.
  Future<({List<PhotoModel> items, int totalCount, bool last})> fetchPhotos(
    ProviderReader read, {
    int startIndex = 0,
  }) async {
    final filters = libraryState.filters;
    final searchTerm = filters.searchQuery.isNotEmpty ? filters.searchQuery : null;
    final List<String?> parents = (parentIds?.isNotEmpty == true) ? parentIds! : [null];

    // A library shown in Random order goes on in one too.
    if (shuffle || filters.sortingOption == SortingOptions.random) {
      _read = read;
      final shuffled = _shuffled ??= _shuffledPhotos(parents, searchTerm);
      final items = await shuffled.page(startIndex, limit);
      return (
        items: items,
        totalCount: _libraryCountsCache?.sum ?? 0,
        last: shuffled.finishedAt(startIndex + items.length),
      );
    }

    // One library: its first page says how many there are.
    if (parents.length == 1) {
      final page = await _fetchFromJellyfin(read, parents.single, searchTerm, startIndex, limit);
      return (
        items: page.items,
        totalCount: page.count,
        last: page.items.isEmpty || startIndex + page.items.length >= page.count,
      );
    }

    if (_libraryCountsCache == null) {
      final counts = await Future.wait(parents.map((id) async {
        final res = await _fetchFromJellyfin(read, id, searchTerm, 0, 0);
        return res.count;
      }));
      _libraryCountsCache = counts;
      _totalCountCache = counts.fold<int>(0, (sum, count) => sum + count);
    }

    final counts = _libraryCountsCache!;
    final totalCount = _totalCountCache!;

    final startDist = _calculateDistribution(startIndex, counts);
    final endDist = _calculateDistribution(startIndex + limit, counts);

    final fetchFutures = <Future<List<PhotoModel>>>[];
    for (int i = 0; i < parents.length; i++) {
      final fetchCount = endDist[i] - startDist[i];
      if (fetchCount > 0) {
        fetchFutures.add(_fetchFromJellyfin(
          read,
          parents[i],
          searchTerm,
          startDist[i],
          fetchCount,
        ).then((res) => res.items));
      } else {
        fetchFutures.add(Future.value([]));
      }
    }

    final fetchedLists = await Future.wait(fetchFutures);

    final finalItems = <PhotoModel>[];
    final maxLen = fetchedLists.fold<int>(0, (max, list) => list.length > max ? list.length : max);

    for (int i = 0; i < maxLen; i++) {
      for (final list in fetchedLists) {
        if (i < list.length) {
          finalItems.add(list[i]);
        }
      }
    }

    return (
      items: finalItems,
      totalCount: totalCount,
      last: finalItems.isEmpty || startIndex + finalItems.length >= totalCount,
    );
  }

  ShuffledItems<PhotoModel> _shuffledPhotos(List<String?> parents, String? searchTerm) {
    final filters = libraryState.filters;
    final counts = _libraryCountsCache = List.filled(parents.length, 0);
    return ShuffledItems(
      sources: [
        for (final (index, id) in parents.indexed)
          ShuffleSource(
            draw: (limit) async {
              final page = await _fetchFromJellyfin(_read, id, searchTerm, null, limit, random: true);
              counts[index] = page.count;
              return page.all;
            },
            loadIds: () async {
              final all = await _read(jellyApiProvider).itemSummariesGet(
                parentId: id,
                searchTerm: searchTerm,
                genres: filters.genres.included,
                tags: filters.tags.included,
                recursive: recursive,
                officialRatings: filters.officialRatings.included,
                years: filters.years.included,
                isMissing: false,
                collapseBoxSetItems: false,
                studioIds: filters.studios.included.map((e) => e.id).toList(),
                isFavorite: filters.favourites,
                filters: filters.itemFilters.included,
                includeItemTypes: _itemKinds,
              );
              return [for (final photo in all) photo.id];
            },
          ),
      ],
      loadByIds: (ids) => loadInGroups(ids, idsPerRequest, (some) async {
        final response = await _read(jellyApiProvider).itemsGet(
          ids: some,
          fields: _fields,
          enableImages: true,
          enableUserData: true,
          enableTotalRecordCount: false,
          imageTypeLimit: 1,
        );
        return response.body?.items ?? const [];
      }),
    );
  }

  /// What the viewer shows of a photo, and no more: a caption, its tags and
  /// genres are read on no page a photo opens.
  static const _fields = [
    ItemFields.parentid,
    ItemFields.datecreated,
    ItemFields.primaryimageaspectratio,
  ];

  List<BaseItemKind> get _itemKinds =>
      libraryState.filters.types.included.map((e) => e.dtoKind).expand((e) => e).toList();

  Future<({List<PhotoModel> items, List<ItemBaseModel> all, int count})> _fetchFromJellyfin(
    ProviderReader read,
    String? parentId,
    String? searchTerm,
    int? startIndex,
    int localLimit, {
    bool random = false,
  }) async {
    final filters = libraryState.filters;

    final response = await read(jellyApiProvider).itemsGet(
      parentId: parentId,
      searchTerm: searchTerm,
      genres: filters.genres.included,
      tags: filters.tags.included,
      recursive: recursive,
      officialRatings: filters.officialRatings.included,
      years: filters.years.included,
      isMissing: false,
      limit: localLimit,
      startIndex: startIndex,
      collapseBoxSetItems: false,
      studioIds: filters.studios.included.map((e) => e.id).toList(),
      sortBy: random ? [ItemSortBy.random] : filters.sortingOption.toSortBy,
      sortOrder: [filters.sortOrder.sortOrder],
      fields: _fields,
      isFavorite: filters.favourites,
      filters: filters.itemFilters.included,
      includeItemTypes: _itemKinds,
      enableImages: true,
      enableUserData: true,
      imageTypeLimit: 1,
    );

    final all = response.body?.items ?? const <ItemBaseModel>[];
    final items = all.whereType<PhotoModel>().toList();
    final count = response.body?.totalRecordCount ?? items.length;

    return (items: items, all: all, count: count);
  }
}
