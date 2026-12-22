import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/providers/saved_library_filters_provider.dart';

part 'library_filters_provider.g.dart';

@riverpod
class LibraryFilters extends _$LibraryFilters {
  @override
  List<LibraryFiltersModel> build(List<String> ids) => ref.watch(
        userLibraryFilters.select((filters) => filters.where((element) => element.containsSameIds(ids)).toList()),
      );

  void removeFilter(LibraryFiltersModel model) => ref.read(savedLibraryFiltersProvider.notifier).remove(model.id);

  void saveFilter(LibraryFiltersModel model) => ref.read(savedLibraryFiltersProvider.notifier).save(model);

  void deleteAllFilters() {
    for (final filter in ref.read(userLibraryFilters)) {
      ref.read(savedLibraryFiltersProvider.notifier).remove(filter.id);
    }
  }
}
