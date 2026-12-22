import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/providers/synced_memory_list.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/saved_library_filter.dart';
import 'package:chudder/util/synced_memory.dart';

/// Every library filter saved here - and every one removed, see
/// [SavedLibraryFilter] - every account's.
final savedLibraryFiltersProvider = NotifierProvider<SavedLibraryFilters, List<SavedLibraryFilter>>(
  SavedLibraryFilters.new,
);

class SavedLibraryFilters extends SyncedMemoryList<SavedLibraryFilter> {
  @override
  String get storageKey => savedLibraryFiltersKey;

  @override
  SavedLibraryFilter? decode(Object? map) => SavedLibraryFilter.fromMap(map);

  @override
  List<SavedLibraryFilter> build() {
    ref.watch(userProvider.select((user) => user?.id));
    return read();
  }

  /// The list, with the filters the signed-in account saved before they
  /// travelled, which were kept with its login. They count as older than any
  /// change made since, so one removed elsewhere stays removed.
  @override
  List<SavedLibraryFilter> read() {
    final stored = super.read();
    final user = ref.read(userProvider);
    if (user == null) return stored;
    final known = {for (final entry in stored) entry.key};
    final earlier = [
      for (final filter in user.libraryFilters)
        SavedLibraryFilter.saved(filter, userId: user.id, at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)),
    ].where((entry) => !known.contains(entry.key)).toList();
    if (earlier.isEmpty) return stored;
    final all = mergeLatest(stored, earlier, keep: keep);
    store(all);
    return all;
  }

  void save(LibraryFiltersModel filter) {
    final userId = this.userId;
    if (userId == null) return;
    put(SavedLibraryFilter.saved(filter, userId: userId, at: DateTime.now().toUtc()));
  }

  void remove(String id) {
    final userId = this.userId;
    if (userId == null) return;
    put(SavedLibraryFilter(userId: userId, id: id, at: DateTime.now().toUtc()));
  }
}

/// The signed-in account's saved filters, in the order they were first saved:
/// their ids sort by when they were made, on whichever device.
final userLibraryFilters = Provider<List<LibraryFiltersModel>>((ref) {
  final userId = ref.watch(userProvider.select((user) => user?.id));
  return [
    for (final entry in ref.watch(savedLibraryFiltersProvider))
      if (entry.userId == userId) ?entry.filter,
  ].sortedBy((filter) => filter.id);
});
