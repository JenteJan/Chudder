import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/util/map_bool_helper.dart';

part 'library_filter_model.freezed.dart';
part 'library_filter_model.g.dart';

@Freezed(copyWith: true)
abstract class LibraryFilterModel with _$LibraryFilterModel {
  const LibraryFilterModel._();

  const factory LibraryFilterModel({
    @Default("") String searchQuery,
    @Default({}) Map<String, bool> genres,
    @Default({
      ItemFilter.isplayed: false,
      ItemFilter.isunplayed: false,
      ItemFilter.isresumable: false,
    })
    @Default({})
    Map<ItemFilter, bool> itemFilters,
    @StudioEncoder() @Default({}) Map<Studio, bool> studios,
    @Default({}) Map<String, bool> tags,
    @Default({}) Map<int, bool> years,
    @Default({}) Map<String, bool> officialRatings,

    /// Languages by code, found by the app rather than the server: the one a
    /// title was made in, and those of its audio and subtitle tracks. See
    /// `languageIndexProvider`.
    @Default({}) Map<String, bool> originalLanguages,
    @Default({}) Map<String, bool> audioLanguages,
    @Default({}) Map<String, bool> subtitleLanguages,

    /// The account's own labels, by id: what is in one the app knows, not the
    /// server.
    @Default({}) Map<String, bool> labels,

    /// The least the audience gives a title, out of ten, and Rotten Tomatoes,
    /// in percent.
    double? minCommunityRating,
    double? minCriticRating,
    @Default({
      FladderItemType.audio: false,
      FladderItemType.boxset: false,
      FladderItemType.book: false,
      FladderItemType.collectionFolder: false,
      FladderItemType.episode: false,
      FladderItemType.folder: false,
      FladderItemType.movie: false,
      FladderItemType.musicAlbum: false,
      FladderItemType.musicVideo: false,
      FladderItemType.photo: false,
      FladderItemType.person: false,
      FladderItemType.photoAlbum: false,
      FladderItemType.series: false,
      FladderItemType.video: false,
    })
    Map<FladderItemType, bool> types,
    @Default(SortingOptions.sortName) SortingOptions sortingOption,
    @Default(SortingOrder.ascending) SortingOrder sortOrder,
    bool? favourites,
    @Default(true) bool hideEmptyShows,
    @Default(false) bool? recursive,
    @Default(GroupBy.none) GroupBy groupBy,
    @Default(false) bool isDefault,

    /// One letter, or `#` for titles starting with a digit or a symbol. Not
    /// saved with a filter: it is a way of getting somewhere, not a view.
    String? nameStartsWith,
  }) = _LibraryFilterModel;

  /// Whether anything is switched on, or set to other than its default.
  ///
  /// The same answer as comparing against [defaultFilter], without making
  /// one: that is a copy of every map - a library has thousands of studios -
  /// and then a comparison of them entry by entry, and the library page asks
  /// each time it rebuilds, which is in the middle of a scroll whenever a page
  /// of results arrives or the bar under it comes back into view.
  bool get hasActiveFilters =>
      narrows ||
      types.containsValue(true) ||
      filtersHere ||
      _withoutOptions(this) != _withoutOptions(const LibraryFilterModel());

  /// Whether the server is to leave titles out, rather than only put them in
  /// another order. Not for a language, which the app sees to, nor for every
  /// kind ticked, as the page of a folder or a playlist opens.
  bool get narrows {
    bool anyOn(Map<Object?, bool> map) => map.values.contains(true);
    return searchQuery.isNotEmpty ||
        favourites == true ||
        nameStartsWith != null ||
        minCommunityRating != null ||
        minCriticRating != null ||
        anyOn(genres) ||
        anyOn(tags) ||
        anyOn(officialRatings) ||
        anyOn(years) ||
        anyOn(studios) ||
        anyOn(itemFilters) ||
        (anyOn(types) && !const LibraryFilterModel().types.keys.every((type) => types[type] == true));
  }

  /// [filter] with nothing in its maps, leaving only what is not an option to
  /// switch on or off.
  static LibraryFilterModel _withoutOptions(LibraryFilterModel filter) => filter.copyWith(
        genres: const {},
        tags: const {},
        officialRatings: const {},
        originalLanguages: const {},
        audioLanguages: const {},
        subtitleLanguages: const {},
        labels: const {},
        years: const {},
        studios: const {},
        itemFilters: const {},
        types: const {},
      );

  /// Whether a language is asked for: the server cannot, so the app filters.
  bool get hasLanguageFilters =>
      originalLanguages.values.contains(true) ||
      audioLanguages.values.contains(true) ||
      subtitleLanguages.values.contains(true);

  /// Whether a label is asked for.
  bool get hasLabelFilters => labels.values.contains(true);

  /// Whether something is asked for that the server knows nothing of: every
  /// title the rest matches is fetched by id then, and narrowed here.
  bool get filtersHere => hasLanguageFilters || hasLabelFilters;

  /// This filter as far as the server goes.
  LibraryFilterModel get asServer => copyWith(
        originalLanguages: const {},
        audioLanguages: const {},
        subtitleLanguages: const {},
        labels: const {},
      );

  /// Every option as it is in [this], on or off, changed by [change].
  LibraryFilterModel _mapOptions(Map<T, bool> Function<T>(Map<T, bool> options) change) => copyWith(
        genres: change(genres),
        itemFilters: change(itemFilters),
        studios: change(studios),
        tags: change(tags),
        years: change(years),
        officialRatings: change(officialRatings),
        originalLanguages: change(originalLanguages),
        audioLanguages: change(audioLanguages),
        subtitleLanguages: change(subtitleLanguages),
        labels: change(labels),
        types: change(types),
      );

  /// This filter with only the options that are on: the same filter, without
  /// the thousands of studios and tags a library has that are off.
  LibraryFilterModel get onlyIncluded =>
      _mapOptions(<T>(options) => {for (final option in options.included) option: true});

  /// The options this library has, none of them on: what a saved filter is
  /// loaded onto, as it only says what is on.
  LibraryFilterModel get allOff => _mapOptions(<T>(options) => options.setAll(false));

  LibraryFilterModel loadModel(LibraryFilterModel model) {
    return copyWith(
      searchQuery: model.searchQuery,
      // Union rather than replaceMap for the open-ended key sets: replaceMap
      // drops any selection whose key isn't already in the loaded option
      // list, which silently discarded e.g. a genre arriving from a detail
      // screen's genre chip before (or without) the view's genres loading.
      genres: {...genres, ...model.genres},
      itemFilters: itemFilters.replaceMap(model.itemFilters),
      studios: studios.replaceMap(model.studios),
      tags: {...tags, ...model.tags},
      years: {...years.setAll(false), ...model.years},
      officialRatings: officialRatings.replaceMap(model.officialRatings),
      originalLanguages: {...originalLanguages, ...model.originalLanguages},
      audioLanguages: {...audioLanguages, ...model.audioLanguages},
      subtitleLanguages: {...subtitleLanguages, ...model.subtitleLanguages},
      labels: {...labels, ...model.labels},
      minCommunityRating: model.minCommunityRating,
      minCriticRating: model.minCriticRating,
      types: types.replaceMap(model.types),
      sortingOption: model.sortingOption,
      sortOrder: model.sortOrder,
      favourites: model.favourites,
      hideEmptyShows: model.hideEmptyShows,
      recursive: model.recursive,
      groupBy: model.groupBy,
      nameStartsWith: model.nameStartsWith,
    );
  }

  factory LibraryFilterModel.fromJson(Map<String, dynamic> json) => _$LibraryFilterModelFromJson(json);

  @override
  bool operator ==(covariant LibraryFilterModel other) {
    if (identical(this, other)) return true;
    return listEquals(other.genres.included, genres.included) &&
        listEquals(other.studios.included, studios.included) &&
        listEquals(other.tags.included, tags.included) &&
        listEquals(other.years.included, years.included) &&
        listEquals(other.officialRatings.included, officialRatings.included) &&
        listEquals(other.originalLanguages.included, originalLanguages.included) &&
        listEquals(other.audioLanguages.included, audioLanguages.included) &&
        listEquals(other.subtitleLanguages.included, subtitleLanguages.included) &&
        listEquals(other.labels.included, labels.included) &&
        other.minCommunityRating == minCommunityRating &&
        other.minCriticRating == minCriticRating &&
        listEquals(other.types.included, types.included) &&
        listEquals(other.itemFilters.included, itemFilters.included) &&
        other.sortingOption == sortingOption &&
        other.sortOrder == sortOrder &&
        other.favourites == favourites &&
        other.recursive == recursive &&
        other.groupBy == groupBy &&
        other.hideEmptyShows == hideEmptyShows &&
        other.nameStartsWith == nameStartsWith &&
        other.searchQuery == searchQuery;
  }

  @override
  int get hashCode {
    return itemFilters.hashCode ^
        genres.hashCode ^
        studios.hashCode ^
        tags.hashCode ^
        years.hashCode ^
        officialRatings.hashCode ^
        originalLanguages.hashCode ^
        audioLanguages.hashCode ^
        subtitleLanguages.hashCode ^
        labels.hashCode ^
        minCommunityRating.hashCode ^
        minCriticRating.hashCode ^
        types.hashCode ^
        sortingOption.hashCode ^
        sortOrder.hashCode ^
        favourites.hashCode ^
        recursive.hashCode ^
        groupBy.hashCode ^
        nameStartsWith.hashCode ^
        hideEmptyShows.hashCode;
  }

  LibraryFilterModel get defaultFilter => LibraryFilterModel(
        genres: genres.setAll(false),
        tags: tags.setAll(false),
        officialRatings: officialRatings.setAll(false),
        originalLanguages: originalLanguages.setAll(false),
        audioLanguages: audioLanguages.setAll(false),
        subtitleLanguages: subtitleLanguages.setAll(false),
        labels: labels.setAll(false),
        years: years.setAll(false),
        studios: studios.setAll(false),
        itemFilters: itemFilters.setAll(false),
        types: types.setAll(false),
      );

  LibraryFilterModel clear() {
    return defaultFilter;
  }
}

class StudioEncoder implements JsonConverter<Map<Studio, bool>, String> {
  const StudioEncoder();

  @override
  Map<Studio, bool> fromJson(String json) {
    final decodedMap = jsonDecode(json) as Map<dynamic, dynamic>;
    final studios = decodedMap.map((key, value) => MapEntry(Studio.fromJson(key), value as bool));
    return studios;
  }

  @override
  String toJson(Map<Studio, bool> studios) => jsonEncode(studios.map((key, value) => MapEntry(key.toJson(), value)));
}

extension LibrarySearchRouteExtension on LibrarySearchRoute {
  LibrarySearchRoute withFilter(LibraryFilterModel model) {
    return LibrarySearchRoute(
      parentId: args?.parentId,
      favourites: model.favourites,
      sortOrder: model.sortOrder,
      sortingOptions: model.sortingOption,
      types: model.types,
      genres: model.genres,
      studios: model.studios,
      itemFilters: model.itemFilters,
      tags: model.tags,
      years: model.years,
      recursive: model.recursive,
      isDefault: model.isDefault,
      query: model.searchQuery,
    );
  }
}
