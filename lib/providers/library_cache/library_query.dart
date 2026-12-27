import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/library_search/library_sort.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/providers/library_cache/library_entry.dart';
import 'package:chudder/util/map_bool_helper.dart';

/// The kinds of thing that hold nothing of their own to watch: the server
/// works out whether one is played, in progress or of a rating from what is
/// in it, which a library kept on the device does not hold.
const _leafTypes = {'Movie', 'Episode', 'Audio', 'Book', 'Video', 'MusicVideo', 'AudioBook', 'Photo'};

/// A library's page under its filters, worked out from the library as it is
/// kept on the device (see `LibraryCache`) the way the server would answer
/// the same request: what [LibrarySearchNotifier] asks for, in [filters].
///
/// [answerable] says whether the answer would be the server's own - never a
/// part of it shown as the whole. A query the device cannot answer exactly
/// goes to the server alone, as every query did before.
class LocalLibraryQuery {
  LocalLibraryQuery(this.filters);

  final LibraryFilterModel filters;

  /// The server's kinds the query asks for.
  late final Set<String> types = {
    for (final type in filters.types.included)
      for (final kind in type.dtoKind) ?kind.value,
  };

  bool get _collectionsTicked => filters.types[FladderItemType.boxset] == true;

  /// Whether the server would show each collection in place of the films it
  /// holds, where it is set to - as it decides in Folder.AllowBoxSetCollapsing:
  /// only for a query with none of these filters and none of these sorts.
  /// A search never folds.
  bool get mayFoldCollections =>
      _collectionsTicked &&
      filters.searchQuery.trim().isEmpty &&
      filters.favourites == null &&
      filters.itemFilters.included.isEmpty &&
      filters.genres.included.isEmpty &&
      filters.studios.included.isEmpty &&
      filters.years.included.isEmpty &&
      filters.tags.included.isEmpty &&
      filters.officialRatings.included.isEmpty &&
      filters.minCommunityRating == null &&
      filters.minCriticRating == null &&
      !const {SortingOptions.communityRating, SortingOptions.runTime}.contains(filters.sortingOption);

  /// Whether a library kept with every thing of [keptTypes], which does
  /// ([folds] true) or does not ([folds] false) show collections in place of
  /// their films - null when that is not known yet - answers this exactly.
  /// [foldedKept]: whether which collections, and for which films, is kept.
  bool answerable({required Set<String> keptTypes, required bool? folds, bool foldedKept = false}) {
    if (filters.sortingOption == SortingOptions.random) return false;
    if (filters.filtersHere) return false;
    // Kept whole, every level down: a folder's own children are not.
    if (filters.recursive != true) return false;
    final wanted = types.difference(const {'BoxSet'});
    if (wanted.isEmpty || !keptTypes.containsAll(wanted)) return false;
    // Which collections show goes by every kind the library has: of some of
    // them only, the server alone knows.
    if (mayFoldCollections && folds != false && !(folds == true && foldedKept && wanted.containsAll(keptTypes))) {
      return false;
    }
    final leavesOnly = wanted.every(_leafTypes.contains);
    if (!leavesOnly && (filters.itemFilters.included.isNotEmpty || filters.officialRatings.included.isNotEmpty)) {
      return false;
    }
    // Watched and unwatched at once: the server goes by the last it reads.
    final itemFilters = filters.itemFilters.included.toSet();
    if (itemFilters.containsAll(const {ItemFilter.isplayed, ItemFilter.isunplayed})) return false;
    for (final filter in itemFilters) {
      if (!const {ItemFilter.isplayed, ItemFilter.isunplayed, ItemFilter.isresumable}.contains(filter)) return false;
    }
    return true;
  }

  /// The things of [entries] - by name, as [LibraryEntry.compareNames] has
  /// them - the query matches, in the server's order.
  List<LibraryEntry> run(Iterable<LibraryEntry> entries) {
    final matches = entries.where(_matcher(filters.nameStartsWith)).toList();
    final ascending = filters.sortOrder == SortingOrder.ascending;
    // By name they are in order already: comparing ten thousand names is most
    // of what the page a library opens on would cost.
    if (filters.sortingOption == SortingOptions.sortName) {
      return ascending ? matches : matches.reversed.toList();
    }
    final keyed = [for (final entry in matches) (entry, keyOf(entry, filters.sortingOption))];
    keyed.sort((a, b) {
      final result = LibrarySorter.compareKeys(a.$2, b.$2);
      return ascending ? result : -result;
    });
    return [for (final (entry, _) in keyed) entry];
  }

  /// How many of [entries] the query matches under each of [letters], were
  /// it narrowed to that one: see [matchesLetter].
  Map<String, int> letterCounts(Iterable<LibraryEntry> entries, Iterable<String> letters) {
    final counts = {for (final letter in letters) letter: 0};
    final byUnit = {for (final letter in letters) letter.toLowerCase().codeUnitAt(0): letter};
    for (final entry in entries.where(_matcher(null))) {
      final sortName = entry.nameKey.sortName;
      final letter = matchesLetter(sortName, '#')
          ? '#'
          : sortName.isEmpty
          ? null
          : byUnit[sortName.codeUnitAt(0)];
      if (letter != null && counts.containsKey(letter)) counts[letter] = counts[letter]! + 1;
    }
    return counts;
  }

  /// Whether a thing is one the query asks for, under [letter].
  bool Function(LibraryEntry entry) _matcher(String? letter) {
    final wanted = types;
    final genres = {for (final genre in filters.genres.included) cleanSearchText(genre)};
    final studios = {for (final studio in filters.studios.included) studio.name.toLowerCase()};
    final tags = {for (final tag in filters.tags.included) cleanSearchText(tag)};
    final years = filters.years.included.toSet();
    final ratings = filters.officialRatings.included.toSet();
    final itemFilters = filters.itemFilters.included.toSet();
    final favourite = filters.favourites;
    final score = filters.minCommunityRating, critics = filters.minCriticRating;
    final search = filters.searchQuery.trim();
    final cleanTerm = cleanSearchText(search);
    final lowerTerm = search.toLowerCase();

    // Each name cleaned once, however many things carry it.
    final cleaned = <String, String>{};
    String clean(String name) => cleaned[name] ??= cleanSearchText(name);

    bool matches(LibraryEntry entry) {
      if (!wanted.contains(entry.type)) return false;
      if (favourite != null && entry.userData.favourite != favourite) return false;
      if (itemFilters.contains(ItemFilter.isplayed) && !entry.userData.played) return false;
      if (itemFilters.contains(ItemFilter.isunplayed) && entry.userData.played) return false;
      if (itemFilters.contains(ItemFilter.isresumable) && entry.userData.positionTicks <= 0) return false;
      if (genres.isNotEmpty && !entry.genres.any((genre) => genres.contains(clean(genre)))) return false;
      if (studios.isNotEmpty && !entry.studios.any((studio) => studios.contains(studio.toLowerCase()))) return false;
      if (tags.isNotEmpty && !entry.tags.any((tag) => tags.contains(clean(tag)))) return false;
      if (years.isNotEmpty && !years.contains(entry.year)) return false;
      if (ratings.isNotEmpty && !ratings.contains(entry.officialRating)) return false;
      if (score != null && (entry.communityRating ?? -1) < score) return false;
      if (critics != null && (entry.criticRating ?? -1) < critics) return false;
      if (search.isNotEmpty &&
          !entry.cleanName.contains(cleanTerm) &&
          !(entry.originalTitle?.toLowerCase().contains(lowerTerm) ?? false)) {
        return false;
      }
      if (letter != null && !matchesLetter(entry.nameKey.sortName, letter)) return false;
      return true;
    }

    return matches;
  }

  /// [entry]'s place in [option]'s order: see [librarySortKey].
  static LibrarySortKey keyOf(LibraryEntry entry, SortingOptions option) {
    final user = entry.userData;
    final runtime = entry.runTimeTicks;
    return librarySortKey(
      option,
      name: entry.nameKey.name,
      sortName: entry.nameKey.sortName,
      communityRating: entry.communityRating,
      parentalRating: entry.officialRating,
      dateAdded: entry.dateAdded,
      dateLastContentAdded: entry.dateLastMediaAdded,
      favourite: user.favourite,
      lastPlayed: user.lastPlayed,
      folder: entry.isFolder,
      playCount: user.touched ? user.playCount : null,
      productionYear: entry.year,
      premiere: entry.premiere,
      runTime: runtime == null ? null : Duration(microseconds: runtime ~/ 10),
    );
  }

  /// Whether [sortName] (lower case) is under [letter] on the letter strip,
  /// as the server's NameStartsWith and NameLessThan go by the sort name:
  /// starting with it - or, for a name that starts with a number, the number
  /// as typed, without the noughts that pad it - and `#` for everything that
  /// sorts ahead of A.
  static bool matchesLetter(String sortName, String letter) {
    if (letter == '#') return sortName.compareTo('a') < 0;
    final prefix = letter.toLowerCase();
    if (sortName.startsWith(prefix)) return true;
    var start = 0;
    while (start < sortName.length && sortName.codeUnitAt(start) == 0x30) {
      start++;
    }
    return start > 0 && sortName.startsWith(prefix, start);
  }
}
