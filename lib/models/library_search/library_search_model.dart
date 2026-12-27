import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';

part 'library_search_model.freezed.dart';

@Freezed(copyWith: true)
abstract class LibrarySearchModel with _$LibrarySearchModel {
  const factory LibrarySearchModel({
    @Default(false) bool loading,
    @Default(false) bool selecteMode,
    @Default(<ItemBaseModel, bool>{}) Map<ItemBaseModel, bool> folderOverwrite,
    @Default(<ViewModel, bool>{}) Map<ViewModel, bool> views,
    @Default(<ItemBaseModel>[]) List<ItemBaseModel> posters,
    @Default(<ItemBaseModel>[]) List<ItemBaseModel> selectedPosters,
    @Default(LibraryFilterModel()) LibraryFilterModel filters,
    @Default(<String, int>{}) Map<String, int> lastIndices,
    @Default(<String, int>{}) Map<String, int> libraryItemCounts,
    @Default(false) bool fetchingItems,

    /// Whether the page's first load has put its libraries and filters in
    /// place. Until then a change to either is the page setting itself up,
    /// not somebody asking for different results. See [shouldRefresh].
    @Default(false) bool initialized,

    /// The filter lists still on their way from the server. Their chips hold
    /// their place in the row meanwhile (see [LibraryFilterChips]), rather
    /// than pushing the rest along when they arrive.
    @Default(<FilterList>{}) Set<FilterList> pendingFilterLists,

    /// What the search is for: see [SearchKind]. The page's own, for the one
    /// search, never stored.
    @Default(SearchKind.all) SearchKind searchKind,
  }) = _LibrarySearchModel;
}

/// The filter lists that come from the server after the page has opened.
enum FilterList { genres, years, studios }

extension LibrarySearchModelX on LibrarySearchModel {
  bool get hasActiveFilters => filters.hasActiveFilters;

  /// Whether a search is for people, studios or Discover rather than the
  /// titles: none of them are asked for then, nor anything only the titles
  /// need (see [SearchKind.showsTitles]).
  bool get searchesOtherKind =>
      searchKind.ownGrid && (searchKind.showsWithoutQuery || filters.searchQuery.trim().isNotEmpty);

  int get totalItemCount {
    if (libraryItemCounts.isEmpty) return posters.length;
    int totalCount = 0;
    for (var item in libraryItemCounts.values) {
      totalCount += item;
    }
    return totalCount;
  }

  /// Whether the server has more titles than the page has loaded. Not by the
  /// count alone: a title in two folders is shown once, and one taken out
  /// stays counted.
  bool get hasMoreToLoad => !allDoneFetching && totalItemCount > posters.length;

  bool get allDoneFetching {
    if (libraryItemCounts.isEmpty) return false;
    if (libraryItemCounts.length != lastIndices.length) {
      return false;
    } else {
      for (var item in libraryItemCounts.entries) {
        if (lastIndices[item.key] != item.value) {
          return false;
        }
      }
    }
    return true;
  }

  String searchBarTitle(BuildContext context) {
    if (folderOverwrite.isNotEmpty) {
      return "${context.localized.search} ${folderOverwrite.included.map((e) => e.name).join(",")}...";
    }
    return views.included.length == 1
        ? "${context.localized.search} ${views.included.first.name}..."
        : "${context.localized.search} ${context.localized.library(2)}...";
  }

  List<ItemBaseModel> get activePosters => selectedPosters.isNotEmpty ? selectedPosters : posters;

  bool get showOpenMultiple {
    if (totalItemCount == 0) return false;
    if (selectedPosters.isNotEmpty) {
      return selectedPosters.none(
        (element) => !{
          FladderItemType.folder,
          FladderItemType.photoAlbum,
          FladderItemType.musicAlbum,
          FladderItemType.musicArtist,
          FladderItemType.series,
          FladderItemType.season,
        }.contains(element.type),
      );
    }
    return false;
  }

  bool get showPlayButtons {
    if (totalItemCount == 0) return false;
    if (activePosters.isNotEmpty) {
      return activePosters.any(
        (element) => {...FladderItemType.playable, FladderItemType.folder}.contains(element.type),
      );
    }
    return filters.types.included.isEmpty ||
        filters.types.included.containsAny(
          {...FladderItemType.playable, FladderItemType.folder},
        );
  }

  bool get showGalleryButtons {
    if (totalItemCount == 0) return false;
    if (activePosters.isNotEmpty) {
      return activePosters.any(
        (element) =>
            {...FladderItemType.galleryItem, FladderItemType.photoAlbum, FladderItemType.folder}.contains(element.type),
      );
    }
    return filters.types.included.isEmpty ||
        filters.types.included.containsAny(
          {...FladderItemType.galleryItem, FladderItemType.photoAlbum, FladderItemType.folder},
        );
  }

  bool get showMusicButtons {
    if (totalItemCount == 0) return false;
    if (activePosters.isNotEmpty) {
      return activePosters.any(
        (element) => {...FladderItemType.musicPlayable, FladderItemType.folder}.contains(element.type),
      );
    }
    return filters.types.included.isEmpty ||
        filters.types.included.containsAny(
          {...FladderItemType.musicPlayable, FladderItemType.folder},
        );
  }

  LibrarySearchModel resetLazyLoad() {
    return copyWith(
      selectedPosters: [],
      lastIndices: const {},
      libraryItemCounts: const {},
    );
  }

  LibrarySearchModel fullReset() {
    return copyWith(
      posters: [],
      selectedPosters: [],
      lastIndices: const {},
      libraryItemCounts: const {},
    );
  }

  LibrarySearchModel setFiltersToDefault() {
    return copyWith(
      filters: const LibraryFilterModel(),
    );
  }

  (int? min, int? max) get yearRange {
    final years = filters.years.included;
    if (years.isEmpty) return (null, null);
    return (
      years.reduce((value, element) => value < element ? value : element),
      years.reduce((value, element) => value > element ? value : element)
    );
  }

  (int min, int max) get availableYearRange {
    final years = filters.years.keys;
    if (years.isEmpty) return (DateTime.now().year - 100, DateTime.now().year + 10);
    return (
      years.reduce((value, element) => value < element ? value : element),
      years.reduce((value, element) => value > element ? value : element)
    );
  }

  List<String> get currentIds => folderOverwrite.isNotEmpty
      ? folderOverwrite.included.map((e) => e.id).toList()
      : views.included.map((e) => e.id).toList();

  /// Whether going from this state to [other] changes what the page should
  /// show, so it has to ask the server again.
  ///
  /// Not while the first load is still putting the libraries and filters in
  /// place: it set both on the way to its first page, and each counted as a
  /// change, so every page that opened loaded its first page a second time
  /// half a second after it had drawn it.
  bool shouldRefresh(LibrarySearchModel other) {
    if (!initialized) return false;
    return !const DeepCollectionEquality().equals(folderOverwrite, other.folderOverwrite) ||
        // The libraries searched, not every one the picker offers: one added
        // unticked from the server's list changes no result.
        !const DeepCollectionEquality().equals(views.included, other.views.included) ||
        filters != other.filters ||
        // Into or out of a kind that has no titles: they are asked for, or
        // let go of.
        searchKind.showsTitles != other.searchKind.showsTitles;
  }
}
