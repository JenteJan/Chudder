import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:xid/xid.dart';

import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/routes/library_pages.dart';

part 'library_filters_model.freezed.dart';
part 'library_filters_model.g.dart';

@Freezed(copyWith: true)
abstract class LibraryFiltersModel with _$LibraryFiltersModel {
  const LibraryFiltersModel._();

  factory LibraryFiltersModel({
    required String id,
    required String name,
    required bool isFavourite,
    @Default(false) bool showInSideBar,
    @Default([]) List<String> ids,
    @Default([]) List<String> viewNames,
    @Default(LibraryFilterModel()) LibraryFilterModel filter,
  }) = _LibraryFiltersModel;

  factory LibraryFiltersModel.fromJson(Map<String, dynamic> json) => _$LibraryFiltersModelFromJson(json);

  factory LibraryFiltersModel.fromLibrarySearch(
    String name,
    LibrarySearchModel searchModel, {
    bool? isFavourite,
    String? id,
    bool showInSideBar = false,
    List<String>? viewNames,
  }) {
    return LibraryFiltersModel(
      id: id ?? Xid().toString(),
      name: name,
      isFavourite: isFavourite ?? false,
      ids: searchModel.currentIds,
      filter: searchModel.filters,
      showInSideBar: showInSideBar,
      viewNames: viewNames ?? [],
    );
  }

  bool containsSameIds(List<String> otherIds) => ids.length == otherIds.length && Set.from(ids).containsAll(otherIds);

  /// On the route beside the libraries' ids (see [navigateTo]), so the page
  /// can tell which filter it is.
  Key get navKey => Key("filter-$id");

  /// Opens this filter from the bar, on the Library tab with the libraries
  /// (see [showLibraryPage]).
  Future<void> navigateTo(BuildContext context) async {
    showLibraryPage(
      context.router.root,
      LibrarySearchRoute(parentId: [...ids, navKey.toString()]).withFilter(filter),
    );
  }

  IconData get icon => IconsaxPlusLinear.document_filter;
  IconData get selectedIcon => IconsaxPlusBold.document_filter;
}

extension OpenedLibraryFilter on List<LibraryFiltersModel> {
  /// The one whose [LibraryFiltersModel.navigateTo] made a route with
  /// [parentIds].
  LibraryFiltersModel? openedBy(List<String> parentIds) =>
      firstWhereOrNull((filter) => parentIds.contains(filter.navKey.toString()));
}
