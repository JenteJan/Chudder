import 'dart:convert';
import 'dart:developer';

import 'package:chopper/chopper.dart';
import 'package:collection/collection.dart';
import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/enum_models.dart';
import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' as enums;
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/jellyfin/row_item_fields.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/image_provider.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/told_places_provider.dart';
import 'package:chudder/providers/unsent_progress_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/jellyfin_extension.dart';
import 'package:chudder/util/trailers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:http/http.dart' as http;

const _userSettings = "usersettings";
const _settingsBackup = "chuddersettings";
const _settingsSync = "chuddersync";
const _labels = "chudderlabels";
const _client = "chudder";

/// Nothing keeps the DTOs this was made from. It used to carry them beside
/// the models, so every page of every library held its data twice for as
/// long as the page was open, and nothing ever read the second copy.

final _playbackLog = Logger('Playback');
class ServerQueryResult {
  final List<ItemBaseModel> items;
  final int? totalRecordCount;
  final int? startIndex;

  /// What the server sent for [items], for the few callers that keep it -
  /// Home's snapshot of its rows, see home_snapshot_provider.dart. Only held as long
  /// as the response is, and empty where the items did not come from the
  /// server.
  final List<BaseItemDto> sources;
  ServerQueryResult({
    required this.items,
    this.totalRecordCount,
    this.startIndex,
    this.sources = const [],
  });

  factory ServerQueryResult.fromBaseQuery(
    BaseItemDtoQueryResult baseQuery,
    Ref ref,
  ) {
    return ServerQueryResult(
      items: baseQuery.items
              ?.map(
                (e) => ItemBaseModel.fromBaseDto(e, ref),
              )
              .toList() ??
          [],
      totalRecordCount: baseQuery.totalRecordCount,
      startIndex: baseQuery.startIndex,
      sources: baseQuery.items ?? const [],
    );
  }

  ServerQueryResult copyWith({
    List<ItemBaseModel>? items,
    int? totalRecordCount,
    int? startIndex,
  }) {
    return ServerQueryResult(
      items: items ?? this.items,
      totalRecordCount: totalRecordCount ?? this.totalRecordCount,
      startIndex: startIndex ?? this.startIndex,
    );
  }
}

/// How many ids go in one request. They are in its address, some 37
/// characters each, and a server refuses an address over 8 KB.
const idsPerRequest = 100;

class JellyService {
  JellyService(this.ref, this._api);

  final JellyfinOpenApi _api;

  JellyfinOpenApi get api {
    var authServer = ref.read(authProvider).serverLoginModel?.tempCredentials.url ?? "";
    var currentServer = ref.read(userProvider)?.credentials.url;
    if ((authServer.isNotEmpty ? authServer : currentServer) == FakeHelper.fakeTestServerUrl) {
      return FakeJellyfinOpenApi();
    } else {
      return _api;
    }
  }

  final Ref ref;
  AccountModel? get account => ref.read(userProvider);

  Future<Response<ItemBaseModel>> _syncedItemResponse(String? itemId) async {
    final item = (await ref.read(syncProvider.notifier).getSyncedItem(itemId))?.itemModel;
    return Response<ItemBaseModel>(
      http.Response("", 202),
      item,
    );
  }

  Future<Response<LyricDto?>> _syncedLyricsResponse(String? itemId) async {
    final lyrics = (await ref.read(syncProvider.notifier).getSyncedItem(itemId))?.lyrics;
    return Response<LyricDto?>(
      http.Response("", lyrics != null ? 202 : 404),
      lyrics,
    );
  }

  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({
    String? itemId,
  }) async {
    final isOffline = ref.read(connectivityStatusProvider.notifier).getConnectivityStates() == ConnectionState.offline;
    if (isOffline) {
      return _syncedItemResponse(itemId);
    }

    try {
      final response = await api.itemsItemIdGet(
        userId: account?.id,
        itemId: itemId,
      );
      // The whole item carries its trailers: kept for the item's menu, which
      // then needs no request of its own.
      ref.read(trailerLookupProvider).remember(response.bodyOrThrow);
      return response.copyWith(body: ItemBaseModel.fromBaseDto(response.bodyOrThrow, ref));
    } catch (e) {
      return _syncedItemResponse(itemId);
    }
  }

  Future<Response<BaseItemDto>> usersUserIdItemsItemIdGetBaseItem({
    String? itemId,
  }) async {
    final isOffline = ref.read(connectivityStatusProvider.notifier).getConnectivityStates() == ConnectionState.offline;
    if (isOffline) {
      final syncedItem = await ref.read(syncProvider.notifier).getSyncedItem(itemId);
      return syncedItem?.data != null
          ? Response<BaseItemDto>(
              http.Response("", 202),
              syncedItem?.data,
            )
          : Response<BaseItemDto>(
              http.Response("", 404),
              null,
            );
    }

    try {
      return await api.itemsItemIdGet(
        userId: account?.id,
        itemId: itemId,
      );
    } catch (e) {
      final syncedItem = await ref.read(syncProvider.notifier).getSyncedItem(itemId);
      return syncedItem?.data != null
          ? Response<BaseItemDto>(
              http.Response("", 202),
              syncedItem?.data,
            )
          : Response<BaseItemDto>(
              http.Response("", 404),
              null,
            );
    }
  }

  Future<Response<UserData>> userItemsItemIdUserDataGet({
    String? itemId,
  }) async {
    final response = await api.userItemsItemIdUserDataGet(
      userId: account?.id,
      itemId: itemId,
    );
    return response.copyWith(
      body: UserData.fromDto(response.bodyOrThrow),
    );
  }

  Future<Response<UserData>?> userItemsItemIdUserDataPost({
    String? itemId,
    required UserData? body,
  }) async {
    if (body == null) {
      return null;
    }
    final response = await api.userItemsItemIdUserDataPost(
      userId: account?.id,
      itemId: itemId,
      body: UpdateUserItemDataDto(
        playCount: body.playCount,
        playbackPositionTicks: body.playbackPositionTicks,
        isFavorite: body.isFavourite,
        played: body.played,
        lastPlayedDate: body.lastPlayed,
        itemId: itemId,
      ),
    );
    return response.copyWith(
      body: UserData.fromDto(response.bodyOrThrow),
    );
  }

  Future<Response<ServerQueryResult>> itemsGet({
    String? maxOfficialRating,
    bool? hasThemeSong,
    bool? hasThemeVideo,
    bool? hasSubtitles,
    bool? hasSpecialFeature,
    bool? hasTrailer,
    String? adjacentTo,
    int? parentIndexNumber,
    bool? hasParentalRating,
    bool? isHd,
    bool? is4K,
    List<LocationType>? locationTypes,
    List<LocationType>? excludeLocationTypes,
    bool? isMissing,
    bool? isUnaired,
    num? minCommunityRating,
    num? minCriticRating,
    DateTime? minPremiereDate,
    DateTime? minDateLastSaved,
    DateTime? minDateLastSavedForUser,
    DateTime? maxPremiereDate,
    bool? hasOverview,
    bool? hasImdbId,
    bool? hasTmdbId,
    bool? hasTvdbId,
    bool? isMovie,
    bool? isSeries,
    bool? isNews,
    bool? isKids,
    bool? isSports,
    List<String>? excludeItemIds,
    int? startIndex,
    int? limit,
    bool? recursive,
    String? searchTerm,
    List<SortOrder>? sortOrder,
    String? parentId,
    List<ItemFields>? fields,
    List<BaseItemKind>? excludeItemTypes,
    List<BaseItemKind>? includeItemTypes,
    List<ItemFilter>? filters,
    bool? isFavorite,
    List<MediaType>? mediaTypes,
    List<ImageType>? imageTypes,
    List<ItemSortBy>? sortBy,
    bool? isPlayed,
    List<String>? genres,
    List<String>? officialRatings,
    List<String>? tags,
    List<int>? years,
    bool? enableUserData,
    int? imageTypeLimit,
    List<ImageType>? enableImageTypes,
    String? person,
    List<String>? personIds,
    List<String>? personTypes,
    List<String>? studios,
    List<String>? artists,
    List<String>? excludeArtistIds,
    List<String>? artistIds,
    List<String>? albumArtistIds,
    List<String>? contributingArtistIds,
    List<String>? albums,
    List<String>? albumIds,
    List<String>? ids,
    List<VideoType>? videoTypes,
    String? minOfficialRating,
    bool? isLocked,
    bool? isPlaceHolder,
    bool? hasOfficialRating,
    bool? collapseBoxSetItems,
    int? minWidth,
    int? minHeight,
    int? maxWidth,
    int? maxHeight,
    bool? is3D,
    List<SeriesStatus>? seriesStatus,
    String? nameStartsWithOrGreater,
    String? nameStartsWith,
    String? nameLessThan,
    List<String>? studioIds,
    List<String>? genreIds,
    bool? enableTotalRecordCount,
    bool? enableImages,
  }) async {
    final isOffline = ref.read(offlineStateProvider);

    if (isOffline) {
      List<SyncedItem> syncedItems = [];

      if (ids != null && ids.isNotEmpty) {
        final itemsWithId = await Future.wait(
          ids.map((id) => ref.read(syncProvider.notifier).getSyncedItem(id)),
        );

        syncedItems = itemsWithId.nonNulls.toList().toList();
      } else if (parentId != null) {
        final parentItems = await ref.read(syncProvider.notifier).getSyncedItem(parentId);

        if (parentItems == null) {
          return Response(
            http.Response("", 202),
            ServerQueryResult(
              items: [],
              totalRecordCount: 0,
              startIndex: 0,
            ),
          );
        }

        final children = await ref.read(syncProvider.notifier).getNestedChildrenOf([parentItems]);

        syncedItems = [parentItems, ...children.single];
      } else {
        final allItems = ref.read(syncProvider).items;

        for (final nestedChildren in await ref.read(syncProvider.notifier).getNestedChildrenOf(allItems)) {
          syncedItems.addAll(nestedChildren);
        }

        syncedItems.addAll(allItems);
      }

      if (syncedItems.isEmpty) {
        return Response(
          http.Response("", 202),
          ServerQueryResult(
            items: [],
            totalRecordCount: 0,
            startIndex: 0,
          ),
        );
      }

      final actualItems = syncedItems.nonNulls.toList();

      final filteredItems = actualItems.where((element) {
        if (parentId != null && (element.id == parentId || element.itemModel?.id == parentId)) {
          return false;
        }

        if (excludeItemIds != null && excludeItemIds.contains(element.id)) return false;

        if (includeItemTypes != null && includeItemTypes.isNotEmpty) {
          final type = element.listingData?.type;
          if (type == null || !includeItemTypes.contains(type)) return false;
        }

        if (isFavorite != null) {
          final isFav = element.itemModel?.userData.isFavourite ?? element.userData?.isFavourite ?? false;
          if (isFav != isFavorite) return false;
        }

        if (isPlayed != null) {
          final played = element.itemModel?.userData.played ?? element.userData?.played ?? false;
          if (played != isPlayed) return false;
        }

        // Search, and the letter bar, over what is on the device. Without
        // them every search offline answered with every download there is.
        final name = (element.itemModel?.name ?? '').toLowerCase();
        final term = searchTerm?.trim().toLowerCase() ?? '';
        if (term.isNotEmpty && !name.contains(term)) return false;
        final startsWith = nameStartsWith?.toLowerCase() ?? '';
        if (startsWith.isNotEmpty && !name.startsWith(startsWith)) return false;

        // The same for a studio's, a person's, a genre's page: each asked
        // for its own works and was answered with every download.
        final overview = element.itemModel?.overview;
        if (studioIds != null && studioIds.isNotEmpty) {
          if (overview == null || !overview.studios.any((studio) => studioIds.contains(studio.id))) return false;
        }
        if (personIds != null && personIds.isNotEmpty) {
          if (overview == null || !overview.people.any((person) => personIds.contains(person.id))) return false;
        }
        if (genres != null && genres.isNotEmpty) {
          if (overview == null || !overview.genres.any(genres.contains)) return false;
        }
        if (tags != null && tags.isNotEmpty) {
          if (overview == null || !overview.tags.any(tags.contains)) return false;
        }
        if (years != null && years.isNotEmpty) {
          final year = overview?.productionYear ?? overview?.yearAired;
          if (year == null || !years.contains(year)) return false;
        }
        if (minCommunityRating != null && (overview?.communityRating ?? -1) < minCommunityRating) return false;
        if (minCriticRating != null && (overview?.criticRating ?? -1) < minCriticRating) return false;

        return true;
      }).toList();

      if (sortBy?.contains(ItemSortBy.random) == true) {
        filteredItems.shuffle();
      } else {
        final sortedBy = Map<SyncedItem, BaseItemDto?>.identity();
        for (final item in filteredItems) {
          sortedBy[item] = item.listingData;
        }
        filteredItems.sort((a, b) => _sortSyncedItems(sortedBy[a], sortedBy[b], sortBy, sortOrder));
      }

      final baseItems = filteredItems.map((e) => e.itemModel).nonNulls.toList();

      return Response(
        http.Response("", 202),
        ServerQueryResult(
          items: baseItems,
          totalRecordCount: baseItems.length,
          startIndex: 0,
        ),
      );
    }

    final response = await api.usersUserIdItemsGet(
      userId: account?.id,
      maxOfficialRating: maxOfficialRating,
      hasThemeSong: hasThemeSong,
      hasThemeVideo: hasThemeVideo,
      hasSubtitles: hasSubtitles,
      hasSpecialFeature: hasSpecialFeature,
      hasTrailer: hasTrailer,
      adjacentTo: adjacentTo,
      parentIndexNumber: parentIndexNumber,
      hasParentalRating: hasParentalRating,
      isHd: isHd,
      is4K: is4K,
      locationTypes: locationTypes,
      excludeLocationTypes: excludeLocationTypes,
      isMissing: isMissing,
      isUnaired: isUnaired,
      minCommunityRating: minCommunityRating,
      minCriticRating: minCriticRating,
      minPremiereDate: minPremiereDate,
      minDateLastSaved: minDateLastSaved,
      minDateLastSavedForUser: minDateLastSavedForUser,
      maxPremiereDate: maxPremiereDate,
      hasOverview: hasOverview,
      hasImdbId: hasImdbId,
      hasTmdbId: hasTmdbId,
      hasTvdbId: hasTvdbId,
      isMovie: isMovie,
      isSeries: isSeries,
      isNews: isNews,
      isKids: isKids,
      isSports: isSports,
      excludeItemIds: excludeItemIds,
      startIndex: startIndex,
      limit: limit,
      recursive: recursive,
      searchTerm: searchTerm,
      sortOrder: sortOrder,
      sortBy: sortBy,
      parentId: parentId,
      fields: {...?fields, ItemFields.candelete, ItemFields.candownload}.toList(),
      excludeItemTypes: excludeItemTypes,
      includeItemTypes: includeItemTypes,
      filters: filters,
      isFavorite: isFavorite,
      mediaTypes: mediaTypes,
      imageTypes: imageTypes,
      isPlayed: isPlayed,
      genres: genres,
      officialRatings: officialRatings,
      tags: tags,
      years: years,
      enableUserData: enableUserData,
      imageTypeLimit: imageTypeLimit,
      enableImageTypes: enableImageTypes,
      person: person,
      personIds: personIds,
      personTypes: personTypes,
      studios: studios,
      artists: artists,
      excludeArtistIds: excludeArtistIds,
      artistIds: artistIds,
      albumArtistIds: albumArtistIds,
      contributingArtistIds: contributingArtistIds,
      albums: albums,
      albumIds: albumIds,
      ids: ids,
      videoTypes: videoTypes,
      minOfficialRating: minOfficialRating,
      isLocked: isLocked,
      isPlaceHolder: isPlaceHolder,
      hasOfficialRating: hasOfficialRating,
      collapseBoxSetItems: collapseBoxSetItems,
      minWidth: minWidth,
      minHeight: minHeight,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      is3D: is3D,
      seriesStatus: seriesStatus,
      nameStartsWithOrGreater: nameStartsWithOrGreater,
      nameStartsWith: nameStartsWith,
      nameLessThan: nameLessThan,
      studioIds: studioIds,
      genreIds: genreIds,
      enableTotalRecordCount: enableTotalRecordCount,
      enableImages: enableImages,
    );

    return response.copyWith(
      body: ServerQueryResult.fromBaseQuery(response.bodyOrThrow.copyWith(items: response.bodyOrThrow.items), ref),
    );
  }

  /// The id, name and kind of every item a query matches, for the loads that
  /// take a whole library at once - no images, no user data, no fields.
  /// [withFavourites] asks for user data too, for whether each is a favourite.
  ///
  /// The body is decoded on a background isolate and read for those three
  /// fields only: thousands of items through the generated client and into
  /// full models was tens of milliseconds of the UI thread. Ordinary pages
  /// stay on [itemsGet]; starting an isolate costs more than a page saves.
  Future<List<ItemSummary>> itemSummariesGet({
    String? parentId,
    bool? recursive,
    String? searchTerm,
    String? nameStartsWith,
    String? nameLessThan,
    List<String>? genres,
    List<String>? tags,
    List<String>? officialRatings,
    List<int>? years,
    List<String>? studioIds,
    double? minCommunityRating,
    double? minCriticRating,
    bool? isMissing,
    bool? isFavorite,
    bool? collapseBoxSetItems,
    List<ItemFilter>? filters,
    List<BaseItemKind>? includeItemTypes,
    List<ItemSortBy>? sortBy,
    List<SortOrder>? sortOrder,
    int? limit,
    bool withFavourites = false,
  }) async {
    if (ref.read(offlineStateProvider)) {
      // What is on the device is a handful of models already in memory.
      final response = await itemsGet(
        parentId: parentId,
        recursive: recursive,
        searchTerm: searchTerm,
        nameStartsWith: nameStartsWith,
        includeItemTypes: includeItemTypes,
        isFavorite: isFavorite,
        genres: genres,
        tags: tags,
        years: years,
        studioIds: studioIds,
        minCommunityRating: minCommunityRating,
        minCriticRating: minCriticRating,
        sortBy: sortBy,
        sortOrder: sortOrder,
      );
      return [...?response.body?.items.where((item) => item.id.isNotEmpty).map(ItemSummary.fromModel)];
    }

    final (response, bytes) = await withRawBody(() => api.usersUserIdItemsGet(
          userId: account?.id,
          parentId: parentId,
          recursive: recursive,
          searchTerm: searchTerm,
          nameStartsWith: nameStartsWith,
          nameLessThan: nameLessThan,
          genres: genres,
          tags: tags,
          officialRatings: officialRatings,
          years: years,
          studioIds: studioIds,
          minCommunityRating: minCommunityRating,
          minCriticRating: minCriticRating,
          isMissing: isMissing,
          isFavorite: isFavorite,
          collapseBoxSetItems: collapseBoxSetItems,
          filters: filters,
          includeItemTypes: includeItemTypes,
          sortBy: sortBy,
          sortOrder: sortOrder,
          limit: limit,
          fields: const [],
          enableImages: false,
          enableUserData: withFavourites,
          enableTotalRecordCount: false,
        ));
    if (bytes != null) return compute(parseItemSummaries, bytes);
    // A failure throws as [itemsGet]'s does; a client that decoded the body
    // itself, like the fake one, still has its items.
    if (response.isSuccessful && response.body == null) return const [];
    final items = response.bodyOrThrow.items ?? const <BaseItemDto>[];
    return [...items.where((item) => item.id?.isNotEmpty == true).map(ItemSummary.fromDto)];
  }

  Future<List<PhotoModel>> itemsGetAlbumPhotos({
    String? albumId,
  }) async {
    final response = await itemsGet(
      parentId: albumId,
      enableUserData: true,
      fields: [
        ItemFields.parentid,
        ItemFields.datecreated,
      ],
    );
    return response.body?.items.whereType<PhotoModel>().toList() ?? [];
  }

  Future<Response<List<ItemBaseModel>>> personsGet({
    String? searchTerm,
    int? limit,
    bool? isFavorite,
  }) async {
    if (_offline) return Response(http.Response('', 202), const <ItemBaseModel>[]);
    final response = await api.personsGet(
      userId: account?.id,
      searchTerm: searchTerm,
      limit: limit,
      isFavorite: isFavorite,
      // What a person is in, so a search can put the one with four films in
      // your library above the one who turns up in a single episode.
      // And who they are elsewhere, so a face from Seerr can be matched to
      // theirs by TMDB id rather than by name.
      fields: const [ItemFields.itemcounts, ItemFields.primaryimageaspectratio, ItemFields.providerids],
    );
    return response.copyWith(
      body: response.body?.items
              ?.map(
                (e) => ItemBaseModel.fromBaseDto(e, ref),
              )
              .toList() ??
          [],
    );
  }

  Future<Response<List<ImageInfo>>> itemsItemIdImagesGet({
    String? itemId,
    bool? isFavorite,
  }) async {
    final response = await api.itemsItemIdImagesGet(itemId: itemId);
    return response;
  }

  Future<Response<MetadataEditorInfo>> itemsItemIdMetadataEditorGet({
    String? itemId,
  }) async {
    return api.itemsItemIdMetadataEditorGet(itemId: itemId);
  }

  Future<Response<RemoteImageResult>> itemsItemIdRemoteImagesGet({
    String? itemId,
    ImageType? type,
    bool? includeAllLanguages,
  }) async {
    return api.itemsItemIdRemoteImagesGet(
      itemId: itemId,
      type: ItemsItemIdRemoteImagesGetType.values.firstWhereOrNull(
        (element) => element.value == type?.value,
      ),
      includeAllLanguages: includeAllLanguages,
    );
  }

  Future<Response> itemsItemIdPost({
    String? itemId,
    required BaseItemDto? body,
  }) async {
    return api.itemsItemIdPost(
      itemId: itemId,
      body: body,
    );
  }

  Future<Response<dynamic>?> itemIdImagesImageTypePost(
    ImageType type,
    String itemId,
    Uint8List data,
  ) async {
    return api.itemIdImagesImageTypePost(
      type,
      itemId,
      data,
    );
  }

  Future<Response> itemsItemIdRemoteImagesDownloadPost({
    required String? itemId,
    required ImageType? type,
    String? imageUrl,
  }) async {
    return api.itemsItemIdRemoteImagesDownloadPost(
      itemId: itemId,
      type: ItemsItemIdRemoteImagesDownloadPostType.values.firstWhereOrNull(
        (element) => element.value == type?.value,
      ),
      imageUrl: imageUrl,
    );
  }

  Future<Response> itemsItemIdImagesImageTypeDelete({
    required String? itemId,
    required ImageType? imageType,
    int? imageIndex,
  }) async {
    return api.itemsItemIdImagesImageTypeDelete(
      itemId: itemId,
      imageType: ItemsItemIdImagesImageTypeDeleteImageType.values.firstWhereOrNull(
        (element) => element.value == imageType?.value,
      ),
      imageIndex: imageIndex,
    );
  }

  bool get _offline => ref.read(offlineStateProvider);

  /// What a list request answers offline: nothing, straight away. Every one
  /// of these used to go out regardless and fail only after the request's
  /// retries, and the pages built on them - a show's next episode, the
  /// library's filters, a search's people - sat waiting for that first.
  Response<BaseItemDtoQueryResult> _emptyQuery() => Response(
        http.Response('', 202),
        const BaseItemDtoQueryResult(items: [], totalRecordCount: 0, startIndex: 0),
      );

  Future<Response<BaseItemDtoQueryResult>> usersUserIdItemsResumeGet({
    int? startIndex,
    int? limit,
    String? searchTerm,
    String? parentId,
    List<ItemFields>? fields,
    List<MediaType>? mediaTypes,
    bool? enableUserData,
    bool? enableTotalRecordCount,
    List<ImageType>? enableImageTypes,
    List<BaseItemKind>? excludeItemTypes,
    List<BaseItemKind>? includeItemTypes,
  }) async {
    if (_offline) return _emptyQuery();
    return api.userItemsResumeGet(
      userId: account?.id,
      searchTerm: searchTerm,
      parentId: parentId,
      limit: limit,
      fields: fields,
      mediaTypes: mediaTypes,
      enableTotalRecordCount: enableTotalRecordCount,
      enableImageTypes: enableImageTypes,
      enableUserData: enableUserData,
      includeItemTypes: includeItemTypes,
      excludeItemTypes: excludeItemTypes,
    );
  }

  Future<Response<List<BaseItemDto>>> usersUserIdItemsLatestGet({
    String? parentId,
    List<ItemFields>? fields,
    List<BaseItemKind>? includeItemTypes,
    bool? isPlayed,
    bool? enableImages,
    int? imageTypeLimit,
    List<ImageType>? enableImageTypes,
    bool? enableUserData,
    int? limit,
    bool? groupItems,
  }) async {
    if (_offline) return Response(http.Response('', 202), const <BaseItemDto>[]);
    return api.usersUserIdItemsLatestGet(
      parentId: parentId,
      userId: account?.id,
      fields: fields,
      includeItemTypes: includeItemTypes,
      isPlayed: isPlayed,
      enableImages: enableImages,
      imageTypeLimit: imageTypeLimit,
      enableImageTypes: enableImageTypes,
      enableUserData: enableUserData,
      limit: limit,
      groupItems: groupItems,
    );
  }

  Future<Response<List<RecommendationDto>>> moviesRecommendationsGet({
    String? parentId,
    List<ItemFields>? fields,
    int? categoryLimit,
    int? itemLimit,
  }) async {
    return api.moviesRecommendationsGet(
      userId: account?.id,
      parentId: parentId,
      fields: fields,
      categoryLimit: categoryLimit,
      itemLimit: itemLimit,
    );
  }

  Future<Response<BaseItemDtoQueryResult>> showsNextUpGet({
    int? startIndex,
    int? limit,
    String? parentId,
    String? seriesId,
    DateTime? nextUpDateCutoff,
    List<ItemFields>? fields,
    bool? enableUserData,
    List<ImageType>? enableImageTypes,
    int? imageTypeLimit,
    // A dashboard row wants what to watch next and not what you are halfway
    // through - that has its own row. Asking about one show is the other case:
    // there, the episode you are in the middle of is the answer.
    bool enableResumable = false,
  }) async {
    if (_offline) return _emptyQuery();
    return api.showsNextUpGet(
      userId: account?.id,
      parentId: parentId,
      seriesId: seriesId,
      limit: limit,
      fields: fields,
      enableResumable: enableResumable,
      enableRewatching: false,
      disableFirstEpisode: false,
      enableTotalRecordCount: false,
      nextUpDateCutoff: nextUpDateCutoff,
      enableImageTypes: enableImageTypes,
      enableUserData: enableUserData,
      imageTypeLimit: imageTypeLimit,
    );
  }

  Future<Response<BaseItemDtoQueryResult>> genresGet({
    String? parentId,
    List<ItemSortBy>? sortBy,
    List<SortOrder>? sortOrder,
    List<BaseItemKind>? includeItemTypes,
  }) async {
    if (_offline) return _emptyQuery();
    return api.genresGet(
      parentId: parentId,
      userId: account?.id,
      sortBy: sortBy,
      sortOrder: sortOrder,
      includeItemTypes: includeItemTypes,
      enableImages: false,
    );
  }

  Future<Response<BaseItemDtoQueryResult>> yearsGet({
    String? parentId,
    List<ItemSortBy>? sortBy,
    List<SortOrder>? sortOrder,
    List<BaseItemKind>? includeItemTypes,
  }) async {
    if (_offline) return _emptyQuery();
    return api.yearsGet(
      parentId: parentId,
      userId: account?.id,
      sortBy: sortBy,
      includeItemTypes: includeItemTypes,
      sortOrder: sortOrder,
      recursive: false,
      enableImages: false,
    );
  }

  /// A playback report the server refused, in the log: every caller lets the
  /// answer go, so a resume point that never moved left no trace of why.
  ///
  /// One with a [position] that did not arrive is kept, and sent once the
  /// server can be reached again (see [UnsentProgress]).
  Future<Response> _reported(String kind, String? itemId, Future<Response> call, {int? position}) async {
    final places = ref.read(toldPlacesProvider);
    final since = itemId == null || position == null ? null : places.moved(itemId, position);
    try {
      final response = await call;
      if (!response.isSuccessful) {
        _playbackLog.warning('Playback $kind report for $itemId refused: ${response.statusCode} ${response.error}');
        // The server's own trouble, or a proxy's in front of it. What it
        // refuses for good it would refuse again.
        if (response.statusCode >= 500) ref.read(unsentProgressProvider).keep(itemId, position, at: since);
      } else if (position != null) {
        if (itemId != null) places.told(itemId, position);
        ref.read(unsentProgressProvider).reached(itemId);
      }
      return response;
    } catch (error) {
      _playbackLog.warning('Playback $kind report for $itemId failed: $error');
      ref.read(unsentProgressProvider).keep(itemId, position, at: since);
      rethrow;
    }
  }

  /// Has the server throw away a conversion nobody needs any more, finished or
  /// not. Whether it did.
  Future<bool> stopConversion({required String deviceId, required String session}) async {
    // Without one it would stop every conversion of this device.
    if (session.isEmpty) return false;
    try {
      final answer = await api
          .videosActiveEncodingsDelete(deviceId: deviceId, playSessionId: session)
          .timeout(const Duration(seconds: 10));
      if (!answer.isSuccessful) _playbackLog.info('The server did not stop a conversion: ${answer.statusCode}');
      return answer.isSuccessful;
    } catch (error) {
      _playbackLog.info('Could not stop a conversion: $error');
      return false;
    }
  }

  Future<Response> sessionsPlayingPost({required PlaybackStartInfo? body}) async {
    if (ref.read(incognitoProvider)) return Response(http.Response("", 200), null);
    _playbackLog.info('Playback start reported for ${body?.itemId}');
    return _reported('start', body?.itemId, api.sessionsPlayingPost(body: body));
  }

  Future<Response> sessionsPlayingStoppedPost({
    required PlaybackStopInfo? body,
  }) async {
    if (ref.read(incognitoProvider)) return Response(http.Response("", 200), null);
    final positionTicks = body?.positionTicks;
    if (body != null && ref.read(toldPlacesProvider).isOld(body.itemId, positionTicks)) return _closeOldPlace(body);
    if (positionTicks != null) {
      ref
          .read(syncProvider.notifier)
          .updatePlaybackPosition(itemId: body?.itemId, position: Duration(milliseconds: positionTicks ~/ 10000));
    }
    _playbackLog.info('Playback stop reported for ${body?.itemId} at '
        '${positionTicks == null ? '-' : Duration(microseconds: positionTicks ~/ 10)}');
    return _reported('stop', body?.itemId, api.sessionsPlayingStoppedPost(body: body), position: positionTicks);
  }

  /// Ends the session of something that has not moved since the server was
  /// told where it stands (see [ToldPlaces]). As one that failed: the server
  /// then closes it and leaves what it has of the item alone.
  Future<Response> _closeOldPlace(PlaybackStopInfo body) async {
    final places = ref.read(toldPlacesProvider);
    if (places.isClosed(body.itemId)) return Response(http.Response("", 200), null);
    places.close(body.itemId!);
    _playbackLog.info('Playback stop reported for ${body.itemId}, which has not moved since its place was told');
    return _reported('stop', body.itemId, api.sessionsPlayingStoppedPost(body: body.copyWith(failed: true)));
  }

  /// Whether another app has moved [itemId] on from [ticks], which the server
  /// was told by this one. Only where the server keeps a place at all: near
  /// the start and the end it has none, whoever watched.
  Future<bool> _movedElsewhere(String itemId, int ticks) async {
    try {
      final item = (await api.itemsItemIdGet(userId: account?.id, itemId: itemId)).body;
      final runtime = item?.runTimeTicks ?? 0;
      final there = item?.userData?.playbackPositionTicks;
      if (there == null || runtime < const Duration(minutes: 5).inMicroseconds * 10) return false;
      if (ticks < runtime * 0.1 || ticks > runtime * 0.85) return false;
      return (there - ticks).abs() > const Duration(seconds: 5).inMicroseconds * 10;
    } catch (_) {
      return false;
    }
  }

  Future<Response> sessionsPlayingProgressPost({required PlaybackProgressInfo? body}) async {
    if (ref.read(incognitoProvider)) return Response(http.Response("", 200), null);
    final itemId = body?.itemId;
    final ticks = body?.positionTicks;
    // Paused, a cast is told of every minute, which took the place back from
    // whoever watched on elsewhere.
    if (itemId != null && ticks != null && body?.isPaused == true && ref.read(toldPlacesProvider).isOld(itemId, ticks)) {
      if (ref.read(toldPlacesProvider).isClosed(itemId) || await _movedElsewhere(itemId, ticks)) {
        return _closeOldPlace(
          PlaybackStopInfo(
            itemId: itemId,
            mediaSourceId: body?.mediaSourceId,
            playSessionId: body?.playSessionId,
            positionTicks: ticks,
          ),
        );
      }
    }
    return _reported('progress', body?.itemId, api.sessionsPlayingProgressPost(body: body), position: body?.positionTicks);
  }

  Future<Response<PlaybackInfoResponse>> itemsItemIdPlaybackInfoPost({
    required String? itemId,
    required PlaybackInfoDto? body,
  }) async =>
      api.itemsItemIdPlaybackInfoPost(
        itemId: itemId,
        userId: account?.id,
        enableDirectPlay: body?.enableDirectPlay,
        enableDirectStream: body?.enableDirectStream,
        enableTranscoding: body?.enableTranscoding,
        autoOpenLiveStream: body?.autoOpenLiveStream,
        maxStreamingBitrate: body?.maxStreamingBitrate,
        liveStreamId: body?.liveStreamId,
        startTimeTicks: body?.startTimeTicks,
        mediaSourceId: body?.mediaSourceId,
        audioStreamIndex: body?.audioStreamIndex,
        subtitleStreamIndex: body?.subtitleStreamIndex,
        body: body,
      );

  //VideosItemsStreamGet
  Future<Response<String>> videoStreamGet(
    String? itemId,
    String? container,
    int? maxHeight,
    int? maxBitRate,
  ) async {
    var response = await api.videosItemIdStreamContainerGet(
      itemId: itemId,
      container: container,
      enableAudioVbrEncoding: true,
      enableAutoStreamCopy: true,
      maxHeight: maxHeight,
      videoBitRate: maxBitRate,
      subtitleMethod: VideosItemIdStreamContainerGetSubtitleMethod.embed,
    );
    return response;
  }

  Future<Response<LyricDto?>> audioItemIdLyricsGet({
    required String? itemId,
  }) async {
    if (itemId == null || itemId.isEmpty) {
      return Response<LyricDto?>(
        http.Response("", 400),
        null,
      );
    }

    final isOffline = ref.read(connectivityStatusProvider.notifier).getConnectivityStates() == ConnectionState.offline;
    if (isOffline) {
      return _syncedLyricsResponse(itemId);
    }

    try {
      final response = await api.audioItemIdLyricsGet(itemId: itemId);
      return Response<LyricDto?>(response.base, response.body);
    } catch (_) {
      return _syncedLyricsResponse(itemId);
    }
  }

  Future<Response<BaseItemDtoQueryResult>> showsSeriesIdEpisodesGet({
    required String? seriesId,
    List<ItemFields>? fields,
    int? season,
    String? seasonId,
    bool? isMissing,
    String? adjacentTo,
    String? startItemId,
    int? startIndex,
    int? limit,
    bool? enableImages,
    int? imageTypeLimit,
    List<ImageType>? enableImageTypes,
    bool? enableUserData,
    ShowsSeriesIdEpisodesGetSortBy? sortBy,
  }) async {
    Future<Response<BaseItemDtoQueryResult>> fetchOfflineEpisodes() async {
      final seriesItem = await ref.read(syncProvider.notifier).getSyncedItem(seriesId);
      if (seriesItem != null) {
        final episodes = await ref.read(syncProvider.notifier).getNestedChildren(seriesItem)
          ..where((e) => e.itemModel is EpisodeModel);
        return Response<BaseItemDtoQueryResult>(
          http.Response("", 200),
          BaseItemDtoQueryResult(
            items: episodes.map((e) => e.data).nonNulls.toList(),
            totalRecordCount: episodes.length,
            startIndex: 0,
          ),
        );
      } else {
        return Response<BaseItemDtoQueryResult>(
          http.Response("", 400),
          const BaseItemDtoQueryResult(
            items: [],
            totalRecordCount: 0,
            startIndex: 0,
          ),
        );
      }
    }

    final isoffline = ref.read(connectivityStatusProvider.notifier).getConnectivityStates() == ConnectionState.offline;

    if (isoffline) {
      return fetchOfflineEpisodes();
    }

    try {
      var response = await api.showsSeriesIdEpisodesGet(
        seriesId: seriesId,
        userId: account?.id,
        fields: [
          ...?fields,
          ItemFields.parentid,
        ],
        isMissing: isMissing,
        limit: limit,
        sortBy: sortBy,
        enableUserData: enableUserData,
        startIndex: startIndex,
        adjacentTo: adjacentTo,
        startItemId: startItemId,
        season: season,
        seasonId: seasonId,
        enableImages: enableImages,
        enableImageTypes: enableImageTypes,
      );
      return response;
    } catch (e) {
      return fetchOfflineEpisodes();
    }
  }

  Future<List<ItemBaseModel>> fetchEpisodeFromShow({
    required String? seriesId,
    String? seasonId,
  }) async {
    final response = await showsSeriesIdEpisodesGet(seriesId: seriesId, seasonId: seasonId);
    return response.body?.items?.map((e) => ItemBaseModel.fromBaseDto(e, ref)).toList() ?? [];
  }

  Future<Response<List<BaseItemDto>>> itemsItemIdSpecialFeaturesGet({required String itemId}) async {
    final isOffline = ref.read(offlineStateProvider);
    if (isOffline) {
      return Response<List<BaseItemDto>>(http.Response("", 400), []);
    }
    return api.itemsItemIdSpecialFeaturesGet(itemId: itemId, userId: account?.id);
  }

  Future<Response<BaseItemDtoQueryResult>> itemsItemIdSimilarGet({
    String? itemId,
    int? limit,
  }) async {
    Future<Response<BaseItemDtoQueryResult>> fetchSimilarGet() async {
      return Response<BaseItemDtoQueryResult>(
        http.Response("", 400),
        const BaseItemDtoQueryResult(
          items: [],
          totalRecordCount: 0,
          startIndex: 0,
        ),
      );
    }

    final isOffline = ref.read(connectivityStatusProvider.notifier).getConnectivityStates() == ConnectionState.offline;

    if (isOffline) {
      return fetchSimilarGet();
    }

    try {
      return await api.itemsItemIdSimilarGet(userId: account?.id, itemId: itemId, limit: limit, fields: [
        ItemFields.parentid,
        ItemFields.candelete,
        ItemFields.candownload,
      ]);
    } catch (e) {
      return fetchSimilarGet();
    }
  }

  Future<Response<BaseItemDtoQueryResult>> usersUserIdItemsGet({
    String? parentId,
    List<ItemSortBy>? sortBy,
    List<SortOrder>? sortOrder,
    int? limit,
    bool? recursive,
    List<BaseItemKind>? includeItemTypes,
    bool? enableUserData,
    bool? enableImages,
    int? imageTypeLimit,
    bool? enableTotalRecordCount,
    List<ItemFields>? fields,
  }) async {
    if (_offline) return _emptyQuery();
    return api.usersUserIdItemsGet(
      parentId: parentId,
      fields: fields,
      userId: account?.id,
      recursive: recursive,
      sortBy: sortBy,
      sortOrder: sortOrder,
      includeItemTypes: includeItemTypes,
      limit: limit,
      enableUserData: enableUserData,
      enableImages: enableImages,
      imageTypeLimit: imageTypeLimit,
      enableTotalRecordCount: enableTotalRecordCount,
    );
  }

  Future<Response<dynamic>> playlistsPlaylistIdItemsPost({
    String? playlistId,
    List<String>? ids,
  }) async {
    return _inGroups(
      ids,
      (some) => api.playlistsPlaylistIdItemsPost(playlistId: playlistId, ids: some, userId: account?.id),
    );
  }

  /// [send] for [ids], a group after the other and in their order. The answer
  /// is the last one, or that of the group that failed: the rest is left then.
  Future<Response<dynamic>> _inGroups(
    List<String>? ids,
    Future<Response<dynamic>> Function(List<String>? some) send,
  ) async {
    if (ids == null || ids.length <= idsPerRequest) return send(ids);
    late Response<dynamic> response;
    for (final some in ids.slices(idsPerRequest)) {
      response = await send(some);
      if (!response.isSuccessful) break;
    }
    return response;
  }

  /// Makes a list of the first of [ids] with [create], and adds the rest to
  /// it. The answer is that of [create], or of what could not be added.
  Future<Response<dynamic>> _createWith(
    List<String>? ids, {
    required Future<Response<dynamic>> Function(List<String>? some) create,
    required Future<Response<dynamic>> Function(String id, List<String> rest) add,
  }) async {
    if (ids == null || ids.length <= idsPerRequest) return create(ids);
    final created = await create(ids.sublist(0, idsPerRequest));
    final id = switch (created.body) {
      PlaylistCreationResult(:final id) || CollectionCreationResult(:final id) => id,
      _ => null,
    };
    if (!created.isSuccessful || id == null) return created;
    final added = await add(id, ids.sublist(idsPerRequest));
    return added.isSuccessful ? created : added;
  }

  Future<Response<dynamic>> playlistsPost({
    String? name,
    List<String>? ids,
    required CreatePlaylistDto? body,
  }) async {
    return _createWith(
      ids,
      create: (some) => api.playlistsPost(name: name, ids: some, userId: account?.id, body: body),
      add: (id, rest) => playlistsPlaylistIdItemsPost(playlistId: id, ids: rest),
    );
  }

  Future<Response<List<AccountModel>>> usersPublicGet(
    CredentialsModel credentials,
  ) async {
    final response = await api.usersPublicGet();
    return response.copyWith(
      body: response.body?.map(
        (e) {
          var imageUrl = ref.read(imageUtilityProvider).urls.user(e.id ?? "");
          return AccountModel(
            name: e.name ?? "",
            credentials: credentials,
            id: e.id ?? "",
            avatar: imageUrl,
            lastUsed: DateTime.now(),
          );
        },
      ).toList(),
    );
  }

  Future<Response<List<AccountModel>>> getAllUsers() {
    return api.usersGet().then(
          (response) => response.copyWith(
            body: response.body?.map(
              (e) {
                var imageUrl = ref.read(imageUtilityProvider).urls.user(e.id ?? "");
                return AccountModel(
                  name: e.name ?? "",
                  credentials: CredentialsModel.createNewCredentials(),
                  id: e.id ?? "",
                  avatar: imageUrl,
                  policy: e.policy,
                  lastUsed: e.lastActivityDate ?? DateTime.now(),
                  hasPassword: e.hasPassword ?? false,
                  hasConfiguredPassword: e.hasConfiguredPassword ?? false,
                );
              },
            ).toList(),
          ),
        );
  }

  Future<List<DeviceInfoDto>?> getAllDevices() async {
    return (await api.devicesGet(
      userId: account?.id,
    ))
        .body
        ?.items;
  }

  Future<List<ParentalRating>?> getParentalRatings() async {
    return (await api.localizationParentalRatingsGet()).body;
  }

  Future<Response<UserDto>> createNewUser(CreateUserByName user) => api.usersNewPost(body: user);

  Future<Response<dynamic>> setUserPolicy({required String id, required UserPolicy? policy}) =>
      api.usersUserIdPolicyPost(
        userId: id,
        body: policy,
      );

  Future<Response<BaseItemDtoQueryResult>> libraryMediaFolders() => api.libraryMediaFoldersGet();

  Future<Response<AuthenticationResult>> usersAuthenticateByNamePost({
    required String userName,
    required String password,
  }) async {
    return api.usersAuthenticateByNamePost(body: AuthenticateUserByName(username: userName, pw: password));
  }

  Future<void> deleteUser(String userId) => api.usersUserIdDelete(userId: userId);

  Future<Response<ServerConfiguration>> systemConfigurationGet() => api.systemConfigurationGet();
  Future<Response<PublicSystemInfo>> systemInfoPublicGet() => api.systemInfoPublicGet();
  Future<Response<SystemInfo>> systemInfoGet() => api.systemInfoGet();

  Future<void> systemConfigurationPost(ServerConfiguration serverConfig) =>
      api.systemConfigurationPost(body: serverConfig);

  Future<Response<List<LocalizationOption>>> localizationOptions() => api.localizationOptionsGet();

  Future<void> libraryRefreshPost() => api.libraryRefreshPost();

  Future<void> systemRestartPost() => api.systemRestartPost();
  Future<void> systemShutdownPost() => api.systemShutdownPost();

  Future<Response<ItemCounts>> systemInfoCounts() => api.itemsCountsGet();

  Future<Response<SystemStorageDto>> getStorage() => api.systemInfoStorageGet();

  Future<Response<List<TaskInfo>>> getActiveTasks() => api.scheduledTasksGet();

  Future<Response<List<SessionInfoDto>>> getActiveSessions({
    int timeoutSeconds = 960,
  }) =>
      api.sessionsGet(
        activeWithinSeconds: timeoutSeconds,
      );

  Future<void> stopActiveTask(String taskId) => api.scheduledTasksRunningTaskIdDelete(taskId: taskId);
  Future<void> startTask(String taskId) => api.scheduledTasksRunningTaskIdPost(taskId: taskId);

  Future<Response<dynamic>> updateTaskTriggers(String taskId, {required List<TaskTriggerInfo> triggers}) =>
      api.scheduledTasksTaskIdTriggersPost(
        taskId: taskId,
        body: triggers,
      );

  Future<Response<UserSettings>> getCustomConfig() async {
    final response = await api.displayPreferencesDisplayPreferencesIdGet(
      displayPreferencesId: _userSettings,
      userId: account?.id ?? "",
      $client: _client,
    );
    final customPrefs = response.body?.customPrefs?.parseValues();
    final userPrefs = customPrefs != null ? UserSettings.fromJson(customPrefs) : UserSettings();
    return response.copyWith(
      body: userPrefs,
    );
  }

  Future<Response<dynamic>> setCustomConfig(UserSettings currentSettings) async {
    final currentDisplayPreferences = await api.displayPreferencesDisplayPreferencesIdGet(
      displayPreferencesId: _userSettings,
      $client: _client,
    );
    return api.displayPreferencesDisplayPreferencesIdPost(
      displayPreferencesId: 'usersettings',
      userId: account?.id ?? "",
      $client: _client,
      body: currentDisplayPreferences.body?.copyWith(
        customPrefs: currentSettings.toJson(),
      ),
    );
  }

  /// A copy of this app's settings kept with the account, under display
  /// preferences of their own, to restore on another device.
  Future<({String bundle, DateTime? savedAt, String device})?> getSettingsBackup() async {
    final response = await api.displayPreferencesDisplayPreferencesIdGet(
      displayPreferencesId: _settingsBackup,
      userId: account?.id ?? "",
      $client: _client,
    );
    final prefs = response.body?.customPrefs;
    final bundle = prefs?['bundle'];
    if (bundle is! String || bundle.isEmpty) return null;
    return (
      bundle: bundle,
      savedAt: DateTime.tryParse('${prefs?['savedAt'] ?? ''}'),
      device: '${prefs?['device'] ?? ''}',
    );
  }

  Future<Response<dynamic>> setSettingsBackup({required String bundle, required String device}) async {
    final current = await api.displayPreferencesDisplayPreferencesIdGet(
      displayPreferencesId: _settingsBackup,
      userId: account?.id ?? "",
      $client: _client,
    );
    final body = current.body ?? const DisplayPreferencesDto();
    return api.displayPreferencesDisplayPreferencesIdPost(
      displayPreferencesId: _settingsBackup,
      userId: account?.id ?? "",
      $client: _client,
      body: body.copyWith(
        customPrefs: {
          'bundle': bundle,
          'savedAt': DateTime.now().toIso8601String(),
          'device': device,
        },
      ),
    );
  }

  /// The settings-sync record of this account: its profiles, their history
  /// and the memories, as text by key. Null when the server cannot be asked.
  Future<Map<String, Object?>?> getSyncRecord() async {
    final owner = _syncDocumentOwner;
    final response = await api.displayPreferencesDisplayPreferencesIdGet(
      displayPreferencesId: _settingsSync,
      userId: account?.id ?? "",
      $client: _client,
    );
    if (!response.isSuccessful) return null;
    if (response.body case final body?) _syncDocument = (of: owner, body: body);
    return Map<String, Object?>.from(response.body?.customPrefs ?? const {});
  }

  /// The document the settings-sync record is kept in, as last read. The
  /// record is only one field of it, and the rest goes back as it came.
  ({String of, DisplayPreferencesDto body})? _syncDocument;

  String get _syncDocumentOwner => '${ref.read(serverUrlProvider)} ${account?.id}';

  /// Stores [prefs] as the whole settings-sync record: the server replaces
  /// every key with what it is sent, so it is always all of them.
  Future<bool> setSyncRecord(Map<String, String> prefs) async {
    // Every record written was read first, so the document it goes in is
    // already here.
    if (_syncDocument?.of != _syncDocumentOwner) await getSyncRecord();
    final known = _syncDocument;
    final body = known != null && known.of == _syncDocumentOwner ? known.body : const DisplayPreferencesDto();
    final response = await api.displayPreferencesDisplayPreferencesIdPost(
      displayPreferencesId: _settingsSync,
      userId: account?.id ?? "",
      $client: _client,
      body: body.copyWith(customPrefs: prefs),
    );
    return response.isSuccessful;
  }

  /// The labels of this account as they are on the server, as text by key.
  /// Null when the server cannot be asked; see `labels_provider.dart`.
  Future<Map<String, Object?>?> getLabels() async {
    final owner = _syncDocumentOwner;
    final response = await api.displayPreferencesDisplayPreferencesIdGet(
      displayPreferencesId: _labels,
      userId: account?.id ?? "",
      $client: _client,
    );
    if (!response.isSuccessful) return null;
    final body = response.body;
    if (body == null) return null;
    _labelsDocument = (of: owner, body: body);
    return Map<String, Object?>.from(body.customPrefs ?? const {});
  }

  /// The document the labels are in, as last read: they are only one field of
  /// it, and the rest goes back as it came.
  ({String of, DisplayPreferencesDto body})? _labelsDocument;

  /// Replaces them with [stored]. Only after [getLabels]: what is not in
  /// [stored] is gone.
  Future<bool> setLabels(Map<String, String> stored) async {
    final known = _labelsDocument;
    if (known == null || known.of != _syncDocumentOwner) return false;
    final response = await api.displayPreferencesDisplayPreferencesIdPost(
      displayPreferencesId: _labels,
      userId: account?.id ?? "",
      $client: _client,
      body: known.body.copyWith(customPrefs: stored),
    );
    return response.isSuccessful;
  }

  Future<Response> sessionsLogoutPost() => api.sessionsLogoutPost();

  Future<Response<String>> itemsItemIdDownloadGet({
    String? itemId,
  }) =>
      api.itemsItemIdDownloadGet(itemId: itemId);

  Future<Response> collectionsCollectionIdItemsPost({required String? collectionId, required List<String>? ids}) =>
      _inGroups(ids, (some) => api.collectionsCollectionIdItemsPost(collectionId: collectionId, ids: some));
  Future<Response> collectionsCollectionIdItemsDelete({required String? collectionId, required List<String>? ids}) =>
      _inGroups(ids, (some) => api.collectionsCollectionIdItemsDelete(collectionId: collectionId, ids: some));

  Future<Response> collectionsPost({String? name, List<String>? ids, String? parentId, bool? isLocked}) =>
      _createWith(
        ids,
        create: (some) => api.collectionsPost(name: name, ids: some, parentId: parentId, isLocked: isLocked),
        add: (id, rest) => collectionsCollectionIdItemsPost(collectionId: id, ids: rest),
      );

  /// The user's libraries. Offline there are none to ask for: answered at
  /// once with an empty list, rather than a request that has to fail first -
  /// the library search and the books waited out its retries before showing
  /// anything, or nothing.
  Future<Response<BaseItemDtoQueryResult>> usersUserIdViewsGet({
    bool? includeExternalContent,
    List<CollectionType>? presetViews,
    bool? includeHidden,
  }) async {
    if (_offline) return _emptyQuery();
    return api.userViewsGet(
      userId: account?.id,
      includeExternalContent: includeExternalContent,
      presetViews: presetViews,
      includeHidden: includeHidden,
    );
  }

  Future<Response<List<ExternalIdInfo>>> itemsItemIdExternalIdInfosGet({required String? itemId}) =>
      api.itemsItemIdExternalIdInfosGet(itemId: itemId);

  Future<Response<List<RemoteSearchResult>>> itemsRemoteSearchSeriesPost(
          {required SeriesInfoRemoteSearchQuery? body}) =>
      api.itemsRemoteSearchSeriesPost(body: body);

  Future<Response<List<RemoteSearchResult>>> itemsRemoteSearchMoviePost({required MovieInfoRemoteSearchQuery? body}) =>
      api.itemsRemoteSearchMoviePost(body: body);

  Future<Response<List<CultureDto>>> localizationCulturesGet() => api.localizationCulturesGet();
  Future<Response<List<CountryInfo>>> localizationCountriesGet() => api.localizationCountriesGet();
  Future<Response<List<VirtualFolderInfo>>> libraryVirtualFoldersGet() => api.libraryVirtualFoldersGet();

  Future<Response<LibraryOptionsResultDto>> librariesAvailableOptionsGet({
    LibrariesAvailableOptionsGetLibraryContentType? libraryContentType,
    bool? isNewLibrary,
  }) =>
      api.librariesAvailableOptionsGet(
        libraryContentType: libraryContentType,
        isNewLibrary: isNewLibrary,
      );

  Future<Response<dynamic>> itemsRemoteSearchApplyItemIdPost({
    required String? itemId,
    bool? replaceAllImages,
    required RemoteSearchResult? body,
  }) =>
      api.itemsRemoteSearchApplyItemIdPost(
        itemId: itemId,
        replaceAllImages: replaceAllImages,
        body: body,
      );

  Future<Response<BaseItemDtoQueryResult>> showsSeriesIdSeasonsGet({
    required String? seriesId,
    bool? enableUserData,
    bool? isMissing,
    List<ItemFields>? fields,
  }) async {
    Future<Response<BaseItemDtoQueryResult>> fetchOfflineSeasons() async {
      final seriesItem = await ref.read(syncProvider.notifier).getSyncedItem(seriesId);
      if (seriesItem != null) {
        final seasons = await ref.read(syncProvider.notifier).getChildren(seriesItem.id);
        return Response<BaseItemDtoQueryResult>(
          http.Response("", 200),
          BaseItemDtoQueryResult(
            items: seasons.map((e) => e.data).nonNulls.toList(),
            totalRecordCount: seasons.length,
            startIndex: 0,
          ),
        );
      } else {
        return Response<BaseItemDtoQueryResult>(
          http.Response("", 400),
          const BaseItemDtoQueryResult(
            items: [],
            totalRecordCount: 0,
            startIndex: 0,
          ),
        );
      }
    }

    final isOffline = ref.read(connectivityStatusProvider.notifier).getConnectivityStates() == ConnectionState.offline;
    if (isOffline) {
      return fetchOfflineSeasons();
    }

    try {
      final response = await api.showsSeriesIdSeasonsGet(
        seriesId: seriesId,
        isMissing: isMissing,
        enableUserData: enableUserData,
        fields: fields,
      );
      return response;
    } catch (e) {
      return fetchOfflineSeasons();
    }
  }

  Future<Response<QueryFilters>> itemsFilters2Get({
    String? parentId,
    List<BaseItemKind>? includeItemTypes,
    bool? isAiring,
    bool? isMovie,
    bool? isSports,
    bool? isKids,
    bool? isNews,
    bool? isSeries,
    bool? recursive,
  }) async {
    if (_offline) return Response(http.Response('', 202), const QueryFilters());
    return api.itemsFilters2Get(
      parentId: parentId,
      includeItemTypes: includeItemTypes,
      isAiring: isAiring,
      isMovie: isMovie,
      isSports: isSports,
      isKids: isKids,
      isNews: isNews,
      isSeries: isSeries,
      recursive: recursive,
    );
  }

  Future<Response<BaseItemDtoQueryResult>> studiosGet({
    int? startIndex,
    int? limit,
    String? searchTerm,
    String? parentId,
    List<ItemFields>? fields,
    List<BaseItemKind>? excludeItemTypes,
    List<BaseItemKind>? includeItemTypes,
    bool? isFavorite,
    bool? enableUserData,
    int? imageTypeLimit,
    List<ImageType>? enableImageTypes,
    String? userId,
    String? nameStartsWithOrGreater,
    String? nameStartsWith,
    String? nameLessThan,
    bool? enableImages,
    bool? enableTotalRecordCount,
  }) async {
    if (_offline) return _emptyQuery();
    return api.studiosGet(
      startIndex: startIndex,
      limit: limit,
      searchTerm: searchTerm,
      parentId: parentId,
      fields: fields,
      excludeItemTypes: excludeItemTypes,
      includeItemTypes: includeItemTypes,
      isFavorite: isFavorite,
      enableUserData: enableUserData,
      imageTypeLimit: imageTypeLimit,
      enableImageTypes: enableImageTypes,
      nameStartsWithOrGreater: nameStartsWithOrGreater,
      nameStartsWith: nameStartsWith,
      nameLessThan: nameLessThan,
      enableImages: enableImages,
      enableTotalRecordCount: enableTotalRecordCount,
    );
  }

  Future<Response<ServerQueryResult>> albumInstantMixGet({
    required String itemId,
    int? limit,
  }) async {
    final response = await api.albumsItemIdInstantMixGet(
      userId: account?.id,
      itemId: itemId,
      limit: limit,
      fields: rowItemFields(),
      enableImages: true,
      enableUserData: true,
      imageTypeLimit: 1,
      enableImageTypes: [ImageType.primary],
    );
    return response.copyWith(
      body: ServerQueryResult.fromBaseQuery(response.bodyOrThrow, ref),
    );
  }

  Future<Response<ServerQueryResult>> artistInstantMixGet({
    required String itemId,
    int? limit,
  }) async {
    final response = await api.artistsItemIdInstantMixGet(
      userId: account?.id,
      itemId: itemId,
      limit: limit,
      fields: rowItemFields(),
      enableImages: true,
      enableUserData: true,
      imageTypeLimit: 1,
      enableImageTypes: [ImageType.primary],
    );
    return response.copyWith(
      body: ServerQueryResult.fromBaseQuery(response.bodyOrThrow, ref),
    );
  }

  Future<Response<ServerQueryResult>> audioInstantMixGet({
    required String itemId,
    int? limit,
  }) async {
    final response = await api.songsItemIdInstantMixGet(
      userId: account?.id,
      itemId: itemId,
      limit: limit,
      fields: rowItemFields(),
      enableImages: true,
      enableUserData: true,
      imageTypeLimit: 1,
      enableImageTypes: [ImageType.primary],
    );
    return response.copyWith(
      body: ServerQueryResult.fromBaseQuery(response.bodyOrThrow, ref),
    );
  }

  Future<Response<ServerQueryResult>> playlistsPlaylistIdItemsGet({
    required String? playlistId,
    int? startIndex,
    int? limit,
    List<ItemFields>? fields,
    bool? enableImages,
    bool? enableUserData,
    int? imageTypeLimit,
    List<ImageType>? enableImageTypes,
  }) async {
    final isOffline = ref.read(offlineStateProvider);
    if (isOffline) {
      final syncedItem = await ref.read(syncProvider.notifier).getSyncedItem(playlistId);
      final nestedItems = await ref.read(syncProvider.notifier).getNestedChildren(syncedItem);
      return Response(
          http.Response("", 202),
          ServerQueryResult(
            items: nestedItems.map((e) => e.itemModel).nonNulls.toList(),
            totalRecordCount: nestedItems.length,
            startIndex: 0,
          ));
    }

    final response = await api.playlistsPlaylistIdItemsGet(
      playlistId: playlistId,
      userId: account?.id,
      startIndex: startIndex,
      limit: limit,
      fields: fields,
      enableImages: enableImages,
      enableUserData: enableUserData,
      imageTypeLimit: imageTypeLimit,
      enableImageTypes: enableImageTypes,
    );
    return response.copyWith(
      body: ServerQueryResult.fromBaseQuery(response.bodyOrThrow, ref),
    );
  }

  Future<Response> playlistsPlaylistIdItemsDelete({required String? playlistId, List<String>? entryIds}) =>
      _inGroups(entryIds, (some) => api.playlistsPlaylistIdItemsDelete(playlistId: playlistId, entryIds: some));

  Future<Response<UserDto>> usersMeGet() => api.usersMeGet();

  Future<Response> configuration() => api.systemConfigurationGet();

  Future<Response> itemsItemIdRefreshPost({
    required String? itemId,
    MetadataRefresh? metadataRefreshMode,
    MetadataRefresh? imageRefreshMode,
    bool? replaceAllMetadata,
    bool? replaceAllImages,
    bool? replaceTrickplayImages,
  }) =>
      api.itemsItemIdRefreshPost(
        itemId: itemId,
        metadataRefreshMode: metadataRefreshMode?.metadataRefreshMode,
        imageRefreshMode: imageRefreshMode?.imageRefreshMode,
        replaceAllMetadata: replaceAllMetadata,
        replaceAllImages: replaceAllImages,
        regenerateTrickplay: replaceTrickplayImages,
      );

  Future<Response<UserItemDataDto>> usersUserIdFavoriteItemsItemIdPost({
    required String? itemId,
  }) async {
    Response<UserItemDataDto>? response;
    try {
      response = await api.userFavoriteItemsItemIdPost(
        itemId: itemId,
        userId: account?.id,
      );
    } finally {
      await ref
          .read(syncProvider.notifier)
          .updateFavoriteItem(itemId, isFavorite: true, responseSuccessful: response?.isSuccessful ?? false);
    }
    return response;
  }

  Future<Response<UserItemDataDto>> usersUserIdFavoriteItemsItemIdDelete({
    required String? itemId,
  }) async {
    Response<UserItemDataDto>? response;
    try {
      response = await api.userFavoriteItemsItemIdDelete(
        itemId: itemId,
        userId: account?.id,
      );
    } finally {
      await ref
          .read(syncProvider.notifier)
          .updateFavoriteItem(itemId, isFavorite: false, responseSuccessful: response?.isSuccessful ?? false);
    }
    return response;
  }

  Future<Response<UserItemDataDto>> usersUserIdPlayedItemsItemIdPost({
    required String? itemId,
    DateTime? datePlayed,
  }) async {
    Response<UserItemDataDto>? response;
    try {
      response = await api.userPlayedItemsItemIdPost(itemId: itemId, userId: account?.id, datePlayed: datePlayed);
    } finally {
      await ref.read(syncProvider.notifier).updatePlayedItem(
            itemId,
            datePlayed: datePlayed,
            played: true,
            responseSuccessful: response?.isSuccessful ?? false,
          );
    }
    return response;
  }

  Future<Response<UserItemDataDto>> usersUserIdPlayedItemsItemIdDelete({
    required String? itemId,
  }) async {
    Response<UserItemDataDto>? response;
    try {
      response = await api.userPlayedItemsItemIdDelete(
        itemId: itemId,
        userId: account?.id,
      );
    } finally {
      await ref.read(syncProvider.notifier).updatePlayedItem(
            itemId,
            played: false,
            responseSuccessful: response?.isSuccessful ?? false,
          );
    }

    return response;
  }

  Future<Response<MediaSegmentsModel>?> mediaSegmentsGet({
    required String id,
  }) async {
    try {
      final response = await api.mediaSegmentsItemIdGet(itemId: id);
      final newSegments = response.body?.items?.map((e) => e.toSegment).toList() ?? [];
      return response.copyWith(
        body: MediaSegmentsModel(segments: newSegments),
      );
    } catch (e) {
      log(e.toString());
      return null;
    }
  }

  /// The item's trickplay, in the largest size the server has - or, on a
  /// television and while memory is short, the smallest: the previews are
  /// drawn small either way, and a television box has little memory to spare.
  /// [smallest] decides it instead, for a download kept for later.
  Future<Response<TrickPlayModel>?> getTrickPlay({
    required ItemBaseModel? item,
    bool? smallest,
    required Ref ref,
  }) async {
    try {
      if (item == null) return null;
      final sizes = item.overview.trickPlayInfo?.values;
      if (sizes == null || sizes.isEmpty) return null;
      final small = smallest ??
          (ref.read(argumentsStateProvider).leanBackMode ||
              ref.read(lowMemoryProvider).uses(LowMemoryPart.smallTrickplay));
      final trickPlayModel = TrickPlayModel.pick(sizes, smallest: small);
      if (trickPlayModel == null) return null;
      final response = await api.videosItemIdTrickplayWidthTilesM3u8Get(
        itemId: item.id,
        width: trickPlayModel.width,
      );

      final server = ref.read(serverUrlProvider);

      if (server == null) return null;

      final sanitizedUrls = response.bodyString
          .split('\n')
          .where((line) => line.isNotEmpty && !line.startsWith('#'))
          .map((line) => line.trim())
          .map((line) => Uri.parse(line).toString())
          .toList();

      return response.copyWith(
          body: trickPlayModel.copyWith(
              images: sanitizedUrls
                  .map(
                    (e) {
                      final parsed = Uri.tryParse(e);
                      if (parsed == null) return '';
                      if (parsed.hasScheme && parsed.host.isNotEmpty) {
                        return parsed.toString();
                      }
                      return buildServerUrl(
                        ref,
                        pathSegments: [
                          'Videos',
                          item.id,
                          'Trickplay',
                          trickPlayModel.width.toString(),
                          ...parsed.pathSegments.where((s) => s.isNotEmpty),
                        ],
                        queryParameters: parsed.queryParameters.isNotEmpty
                            ? {for (final entry in parsed.queryParameters.entries) entry.key: entry.value}
                            : null,
                      );
                    },
                  )
                  .where((e) => e.isNotEmpty)
                  .toList()));
    } catch (e) {
      log(e.toString());
      return null;
    }
  }

  Future<Response<List<SessionInfoDto>>> sessionsInfo(String deviceId) async => api.sessionsGet(deviceId: deviceId);

  /// Every session the server will show this user, not only this device's.
  Future<Response<List<SessionInfoDto>>> sessions() async => api.sessionsGet();

  Future<Response<bool>> quickConnect(String code) async => api.quickConnectAuthorizePost(code: code);

  Future<Response<bool>> quickConnectEnabled() async => api.quickConnectEnabledGet();

  Future<Response<BrandingOptionsDto>> getBranding() async => api.brandingConfigurationGet();

  Future<Response<dynamic>> deleteItem(String itemId) => api.itemsItemIdDelete(itemId: itemId);

  Future<UserConfiguration?> _updateUserConfiguration(UserConfiguration newUserConfiguration) async {
    if (account?.id == null) return null;

    final response = await api.usersConfigurationPost(
      userId: account!.id,
      body: newUserConfiguration,
    );

    if (response.isSuccessful) {
      return newUserConfiguration;
    }
    return null;
  }

  Future<UserConfiguration?> updateRememberAudioSelections() {
    final currentUserConfiguration = account?.userConfiguration;
    if (currentUserConfiguration == null) return Future.value(null);

    final updated = currentUserConfiguration.copyWith(
      rememberAudioSelections: !(currentUserConfiguration.rememberAudioSelections ?? false),
    );
    return _updateUserConfiguration(updated);
  }

  Future<UserConfiguration?> updateRememberSubtitleSelections() {
    final current = account?.userConfiguration;
    if (current == null) return Future.value(null);

    final updated = current.copyWith(
      rememberSubtitleSelections: !(current.rememberSubtitleSelections ?? false),
    );
    return _updateUserConfiguration(updated);
  }

  Future<UserConfiguration?> updateUserConfiguration(UserConfiguration newConfiguration) {
    return _updateUserConfiguration(newConfiguration);
  }

  Future<Response<QuickConnectResult>> quickConnectInitiate() async {
    return api.quickConnectInitiatePost();
  }

  Future<Response<QuickConnectResult>> quickConnectConnectGet({
    String? secret,
  }) async {
    return api.quickConnectConnectGet(secret: secret);
  }

  Future<Response<AuthenticationResult>> quickConnectAuthenticate(String secret) async {
    return api.usersAuthenticateWithQuickConnectPost(
      body: QuickConnectDto(secret: secret),
    );
  }

  Future<Response<dynamic>> resetPassword({
    required String userId,
  }) {
    return api.usersPasswordPost(
      userId: userId,
      body: const UpdateUserPassword(
        resetPassword: true,
      ),
    );
  }

  Future<Response<dynamic>> setNewPassword({
    String? userId,
    required String currentPassword,
    required String newPassword,
    required String confirmPassword,
  }) {
    return api.usersPasswordPost(
      userId: userId,
      body: UpdateUserPassword(
        currentPassword: currentPassword,
        newPw: newPassword,
        currentPw: confirmPassword,
      ),
    );
  }

  Future<void> userViewsViewIdDelete({required String viewId}) async {
    if (kDebugMode) {
      log("Deleting view with ID: $viewId");
      return;
    }
  }

  Future<Response<DefaultDirectoryBrowserInfoDto>> defaultDirectoryGet() => api.environmentDefaultDirectoryBrowserGet();

  Future<Response<List<FileSystemEntryInfo>>> getDriveLocations() => api.environmentDrivesGet();

  Future<Response<List<FileSystemEntryInfo>>> directoryContentsGet({
    required String? path,
    bool? includeFiles,
    bool? includeDirectories,
  }) {
    return api.environmentDirectoryContentsGet(
      path: path,
      includeFiles: includeFiles,
      includeDirectories: includeDirectories,
    );
  }

  Future<Response<String>> parentPathGet(
    String path,
  ) async {
    return api.environmentParentPathGet(
      path: path,
    );
  }

  Future<Response<dynamic>> virtualFoldersUpdate({
    required String id,
    required LibraryOptions? libraryOptions,
  }) {
    return api.libraryVirtualFoldersLibraryOptionsPost(
      body: UpdateLibraryOptionsDto(
        id: id,
        libraryOptions: libraryOptions,
      ),
    );
  }

  Future<Response<dynamic>> virtualFoldersPost({
    required VirtualFolderInfo newFolder,
    bool? refreshLibrary,
  }) {
    return api.libraryVirtualFoldersPost(
      name: newFolder.name ?? "",
      collectionType: switch (newFolder.collectionType) {
        CollectionTypeOptions.movies => LibraryVirtualFoldersPostCollectionType.movies,
        CollectionTypeOptions.tvshows => LibraryVirtualFoldersPostCollectionType.tvshows,
        CollectionTypeOptions.music => LibraryVirtualFoldersPostCollectionType.music,
        CollectionTypeOptions.books => LibraryVirtualFoldersPostCollectionType.books,
        CollectionTypeOptions.homevideos => LibraryVirtualFoldersPostCollectionType.homevideos,
        _ => LibraryVirtualFoldersPostCollectionType.mixed,
      },
      paths: newFolder.locations,
      refreshLibrary: refreshLibrary,
      body: AddVirtualFolderDto(
        libraryOptions: newFolder.libraryOptions,
      ),
    );
  }

  Future<Response<BaseItemDtoQueryResult>> liveTvChannelsGet({
    int? limit,
  }) async {
    return await api.liveTvChannelsGet(
      limit: limit,
      userId: account?.id,
      addCurrentProgram: true,
    );
  }

  Future<Response<BaseItemDtoQueryResult>> liveTvChannelPrograms({
    required List<String> channelIds,
    DateTime? minStartDate,
    DateTime? maxStartDate,
    DateTime? minEndDate,
    DateTime? maxEndDate,
  }) async {
    return await api.liveTvProgramsGet(
      channelIds: channelIds,
      userId: account?.id,
      minStartDate: minStartDate,
      maxStartDate: maxStartDate,
      minEndDate: minEndDate,
      maxEndDate: maxEndDate,
      enableUserData: false,
      sortBy: [ItemSortBy.startdate],
      fields: [
        ItemFields.overview,
        ItemFields.parentid,
      ],
      enableTotalRecordCount: false,
    );
  }

  Future<Response<LiveTvOptions>> getLiveTvConfiguration() async {
    final response = await api.systemConfigurationKeyGet(key: 'livetv');
    if (response.body == null) {
      return Response(response.base, null);
    }
    try {
      final jsonData = jsonDecode(response.body!) as Map<String, dynamic>;
      final liveTvOptions = LiveTvOptions.fromJsonFactory(jsonData);
      return Response(response.base, liveTvOptions);
    } catch (e) {
      log('Failed to parse LiveTvOptions: $e');
      return Response(response.base, null);
    }
  }

  Future<Response> updateLiveTvConfiguration(LiveTvOptions liveTvOptions) async {
    return api.systemConfigurationKeyPost(key: 'livetv', body: liveTvOptions);
  }

  // Tuner Hosts
  Future<Response<TunerHostInfo>> addTunerHost(TunerHostInfo tunerHost) async {
    return api.liveTvTunerHostsPost(body: tunerHost);
  }

  Future<Response> deleteTunerHost(String id) async {
    return api.liveTvTunerHostsDelete(id: id);
  }

  Future<Response<List<TunerHostInfo>>> discoverTuners({bool? newDevicesOnly}) async {
    return api.liveTvTunersDiscoverGet(newDevicesOnly: newDevicesOnly);
  }

  // Listing Providers
  Future<Response<ListingsProviderInfo>> addListingProvider(
    ListingsProviderInfo provider, {
    String? pw,
    bool? validateListings,
    bool? validateLogin,
  }) async {
    return api.liveTvListingProvidersPost(
      body: provider,
      pw: pw,
      validateListings: validateListings,
      validateLogin: validateLogin,
    );
  }

  Future<Response> deleteListingProvider(String id) async {
    return api.liveTvListingProvidersDelete(id: id);
  }

  /// Builds the URL for video streaming without making the HTTP request
  String buildVideoStreamUrl({
    required String itemId,
    required String container,
    bool? $static,
    String? params,
    String? tag,
    String? deviceProfileId,
    String? playSessionId,
    String? segmentContainer,
    int? segmentLength,
    int? minSegments,
    String? mediaSourceId,
    String? deviceId,
    String? audioCodec,
    bool? enableAutoStreamCopy,
    bool? allowVideoStreamCopy,
    bool? allowAudioStreamCopy,
    bool? breakOnNonKeyFrames,
    int? audioSampleRate,
    int? maxAudioBitDepth,
    int? audioBitRate,
    int? audioChannels,
    int? maxAudioChannels,
    String? profile,
    String? level,
    num? framerate,
    num? maxFramerate,
    bool? copyTimestamps,
    int? startTimeTicks,
    int? width,
    int? height,
    int? maxWidth,
    int? maxHeight,
    int? videoBitRate,
    int? subtitleStreamIndex,
    enums.VideosItemIdStreamContainerGetSubtitleMethod? subtitleMethod,
    int? maxRefFrames,
    int? maxVideoBitDepth,
    bool? requireAvc,
    bool? deInterlace,
    bool? requireNonAnamorphic,
    int? transcodingMaxAudioChannels,
    int? cpuCoreLimit,
    String? liveStreamId,
    bool? enableMpegtsM2TsMode,
    String? videoCodec,
    String? subtitleCodec,
    String? transcodeReasons,
    int? audioStreamIndex,
    int? videoStreamIndex,
    enums.VideosItemIdStreamContainerGetContext? context,
    Object? streamOptions,
    bool? enableAudioVbrEncoding,
  }) {
    final serverUrl =
        ref.read(authProvider).serverLoginModel?.tempCredentials.url ?? ref.read(userProvider)?.credentials.url ?? '';

    final baseUrl = serverUrl.endsWith('/') ? serverUrl.substring(0, serverUrl.length - 1) : serverUrl;
    final path = '/Videos/$itemId/stream.$container';

    // Build query parameters
    final queryParams = <String, String>{};

    if ($static != null) queryParams['static'] = $static.toString();
    if (params != null) queryParams['params'] = params;
    if (tag != null) queryParams['tag'] = tag;
    if (deviceProfileId != null) queryParams['deviceProfileId'] = deviceProfileId;
    if (playSessionId != null) queryParams['playSessionId'] = playSessionId;
    if (segmentContainer != null) queryParams['segmentContainer'] = segmentContainer;
    if (segmentLength != null) queryParams['segmentLength'] = segmentLength.toString();
    if (minSegments != null) queryParams['minSegments'] = minSegments.toString();
    if (mediaSourceId != null) queryParams['mediaSourceId'] = mediaSourceId;
    if (deviceId != null) queryParams['deviceId'] = deviceId;
    if (audioCodec != null) queryParams['audioCodec'] = audioCodec;
    if (enableAutoStreamCopy != null) queryParams['enableAutoStreamCopy'] = enableAutoStreamCopy.toString();
    if (allowVideoStreamCopy != null) queryParams['allowVideoStreamCopy'] = allowVideoStreamCopy.toString();
    if (allowAudioStreamCopy != null) queryParams['allowAudioStreamCopy'] = allowAudioStreamCopy.toString();
    if (breakOnNonKeyFrames != null) queryParams['breakOnNonKeyFrames'] = breakOnNonKeyFrames.toString();
    if (audioSampleRate != null) queryParams['audioSampleRate'] = audioSampleRate.toString();
    if (maxAudioBitDepth != null) queryParams['maxAudioBitDepth'] = maxAudioBitDepth.toString();
    if (audioBitRate != null) queryParams['audioBitRate'] = audioBitRate.toString();
    if (audioChannels != null) queryParams['audioChannels'] = audioChannels.toString();
    if (maxAudioChannels != null) queryParams['maxAudioChannels'] = maxAudioChannels.toString();
    if (profile != null) queryParams['profile'] = profile;
    if (level != null) queryParams['level'] = level;
    if (framerate != null) queryParams['framerate'] = framerate.toString();
    if (maxFramerate != null) queryParams['maxFramerate'] = maxFramerate.toString();
    if (copyTimestamps != null) queryParams['copyTimestamps'] = copyTimestamps.toString();
    if (startTimeTicks != null) queryParams['startTimeTicks'] = startTimeTicks.toString();
    if (width != null) queryParams['width'] = width.toString();
    if (height != null) queryParams['height'] = height.toString();
    if (maxWidth != null) queryParams['maxWidth'] = maxWidth.toString();
    if (maxHeight != null) queryParams['maxHeight'] = maxHeight.toString();
    if (videoBitRate != null) queryParams['videoBitRate'] = videoBitRate.toString();
    if (subtitleStreamIndex != null) queryParams['subtitleStreamIndex'] = subtitleStreamIndex.toString();
    if (subtitleMethod != null) queryParams['subtitleMethod'] = subtitleMethod.value.toString();
    if (maxRefFrames != null) queryParams['maxRefFrames'] = maxRefFrames.toString();
    if (maxVideoBitDepth != null) queryParams['maxVideoBitDepth'] = maxVideoBitDepth.toString();
    if (requireAvc != null) queryParams['requireAvc'] = requireAvc.toString();
    if (deInterlace != null) queryParams['deInterlace'] = deInterlace.toString();
    if (requireNonAnamorphic != null) queryParams['requireNonAnamorphic'] = requireNonAnamorphic.toString();
    if (transcodingMaxAudioChannels != null) {
      queryParams['transcodingMaxAudioChannels'] = transcodingMaxAudioChannels.toString();
    }
    if (cpuCoreLimit != null) queryParams['cpuCoreLimit'] = cpuCoreLimit.toString();
    if (liveStreamId != null) queryParams['liveStreamId'] = liveStreamId;
    if (enableMpegtsM2TsMode != null) queryParams['enableMpegtsM2TsMode'] = enableMpegtsM2TsMode.toString();
    if (videoCodec != null) queryParams['videoCodec'] = videoCodec;
    if (subtitleCodec != null) queryParams['subtitleCodec'] = subtitleCodec;
    if (transcodeReasons != null) queryParams['transcodeReasons'] = transcodeReasons;
    if (audioStreamIndex != null) queryParams['audioStreamIndex'] = audioStreamIndex.toString();
    if (videoStreamIndex != null) queryParams['videoStreamIndex'] = videoStreamIndex.toString();
    if (context != null) queryParams['context'] = context.value.toString();
    if (streamOptions != null) queryParams['streamOptions'] = streamOptions.toString();
    if (enableAudioVbrEncoding != null) queryParams['enableAudioVbrEncoding'] = enableAudioVbrEncoding.toString();

    // Build the query string
    final queryString =
        queryParams.entries.map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}').join('&');

    return queryString.isEmpty ? '$baseUrl$path' : '$baseUrl$path?$queryString';
  }
}

int _sortSyncedItems(BaseItemDto? aItem, BaseItemDto? bItem, List<ItemSortBy>? sortBy, List<SortOrder>? sortOrder) {
  final a = aItem;
  final b = bItem;
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;

  if (sortBy != null && sortBy.isNotEmpty) {
    for (int i = 0; i < sortBy.length; i++) {
      final sortField = sortBy[i];

      final order =
          (sortOrder != null && sortOrder.length > i) ? sortOrder[i] : (sortOrder?.firstOrNull ?? SortOrder.ascending);

      final isAscending = order != SortOrder.descending;
      int comp = 0;

      switch (sortField) {
        case ItemSortBy.name:
          comp = (a.name ?? '').compareTo(b.name ?? '');
          break;
        case ItemSortBy.sortname:
          comp = (a.sortName ?? '').compareTo(b.sortName ?? '');
          break;
        case ItemSortBy.premieredate:
          comp = (a.premiereDate ?? DateTime(0)).compareTo(b.premiereDate ?? DateTime(0));
          break;
        case ItemSortBy.datecreated:
          comp = (a.dateCreated ?? DateTime(0)).compareTo(b.dateCreated ?? DateTime(0));
          break;
        case ItemSortBy.communityrating:
          comp = (a.communityRating ?? 0.0).compareTo(b.communityRating ?? 0.0);
          break;
        case ItemSortBy.criticrating:
          comp = (a.criticRating ?? 0.0).compareTo(b.criticRating ?? 0.0);
          break;
        case ItemSortBy.runtime:
          comp = (a.runTimeTicks ?? 0).compareTo(b.runTimeTicks ?? 0);
          break;
        case ItemSortBy.productionyear:
          comp = (a.productionYear ?? 0).compareTo(b.productionYear ?? 0);
          break;
        case ItemSortBy.playcount:
          comp = (a.userData?.playCount ?? 0).compareTo(b.userData?.playCount ?? 0);
          break;
        case ItemSortBy.isfavoriteorliked:
          comp = ((a.userData?.isFavorite ?? false) ? 1 : 0).compareTo((b.userData?.isFavorite ?? false) ? 1 : 0);
          break;
        default:
          comp = 0;
          break;
      }

      if (comp != 0) {
        return isAscending ? comp : -comp;
      }
    }
    return 0;
  }
  return 0;
}

extension ParsedMap on Map<String, dynamic> {
  Map<String, dynamic> parseValues() {
    Map<String, dynamic> parsedMap = {};

    for (var entry in entries) {
      String key = entry.key;
      dynamic value = entry.value;

      if (value is String) {
        // Try to parse the string to a number or boolean
        if (int.tryParse(value) != null) {
          parsedMap[key] = int.tryParse(value);
        } else if (double.tryParse(value) != null) {
          parsedMap[key] = double.tryParse(value);
        } else if (value.toLowerCase() == 'true' || value.toLowerCase() == 'false') {
          parsedMap[key] = value.toLowerCase() == 'true';
        } else {
          parsedMap[key] = value;
        }
      } else {
        parsedMap[key] = value;
      }
    }

    return parsedMap;
  }
}

/// Looking up a single item where a missing one is no error to stop for: an
/// item someone else named (a remote play, a SyncPlay group, a cast picked
/// back up), which may be gone or not this user's.
extension ItemLookup on JellyService {
  /// The item [itemId] as the server has it now, or null when it cannot be
  /// had.
  Future<ItemBaseModel?> itemOrNull(String itemId) async {
    try {
      return (await usersUserIdItemsItemIdGet(itemId: itemId)).body;
    } catch (error) {
      Logger('Items').info('Could not fetch item $itemId: $error');
      return null;
    }
  }
}
