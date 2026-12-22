import 'dart:convert';

import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/util/synced_memory.dart';

/// Where the saved library filters are kept: one list for every account on
/// this device, each entry with its account.
const savedLibraryFiltersKey = 'savedLibraryFilters';

/// A library filter saved under a name - or one removed.
///
/// Removed is kept too (as no [filter]), so that it travels: a filter simply
/// left off one device's list would come back from the others'.
class SavedLibraryFilter implements SyncedMemoryEntry {
  const SavedLibraryFilter({required this.userId, required this.id, required this.at, this.filter});

  /// [filter] as it is kept: only the options that are on, since a library
  /// can have thousands of studios and tags that are off.
  SavedLibraryFilter.saved(LibraryFiltersModel filter, {required String userId, required DateTime at})
    : this(
        userId: userId,
        id: filter.id,
        at: at,
        filter: filter.copyWith(filter: filter.filter.onlyIncluded),
      );

  final String userId;

  /// The filter's own id, made up where it was first saved.
  final String id;

  @override
  final DateTime at;

  /// Null once it was removed.
  final LibraryFiltersModel? filter;

  @override
  String get key => '$userId:$id';

  @override
  Map<String, Object?> toMap() => {
    'userId': userId,
    'id': id,
    'savedAt': at.toUtc().toIso8601String(),
    // Plain maps all the way down, as it reads back: the sync compares them.
    'filter': jsonDecode(jsonEncode(filter)),
  };

  static SavedLibraryFilter? fromMap(Object? map) {
    if (map is! Map || map['id'] is! String) return null;
    final at = DateTime.tryParse('${map['savedAt']}');
    if (at == null) return null;
    try {
      final filter = map['filter'];
      return SavedLibraryFilter(
        userId: '${map['userId'] ?? ''}',
        id: map['id'] as String,
        at: at,
        filter: filter == null ? null : LibraryFiltersModel.fromJson(Map<String, dynamic>.from(filter as Map)),
      );
    } catch (_) {
      // A filter by something only a newer version of the app knows.
      return null;
    }
  }
}
