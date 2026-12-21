import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';

/// Where an item falls in one of the library's sort orders, worked out once:
/// the value the order is by, the one that breaks its ties, then the sort
/// name and the name, which break every order's ties on the server.
///
/// Numbers only, before the names, so comparing two keys is a few number
/// comparisons in the common case - a merge compares each item a few times,
/// and dates parsed or names folded on every comparison added up.
final class LibrarySortKey {
  const LibrarySortKey(this.first, this.second, this.sortName, this.name);

  /// Null where the server has nothing, which it sorts ahead of every value.
  final num? first;
  final num? second;
  final String sortName;
  final String name;
}

/// Compares items the way the server orders a library for [option] and
/// [order], so the pages of several libraries can be merged into the one
/// order the server would have given them as one library.
///
/// The server's order, checked against a real Jellyfin 12 for every option
/// (see test/providers/library_sort_merge_test.dart): the option's values
/// with missing ones first, then the sort name, then the name - every one of
/// them reversed for a descending sort, the tie-breakers too.
class LibrarySorter {
  LibrarySorter(this.option, this.order);

  final SortingOptions option;
  final SortingOrder order;

  /// By item id: an item is compared many times and keyed once.
  final Map<String, LibrarySortKey> _keys = {};

  LibrarySortKey keyOf(ItemBaseModel item) => _keys[item.id] ??= sortKeyFor(item, option);

  int compare(ItemBaseModel a, ItemBaseModel b) {
    final result = compareKeys(keyOf(a), keyOf(b));
    return order == SortingOrder.ascending ? result : -result;
  }

  /// Forgets the keys of items no longer held, for a long-lived sorter.
  void clear() => _keys.clear();

  static int compareKeys(LibrarySortKey a, LibrarySortKey b) {
    var result = _compareNum(a.first, b.first);
    if (result != 0) return result;
    result = _compareNum(a.second, b.second);
    if (result != 0) return result;
    result = a.sortName.compareTo(b.sortName);
    if (result != 0) return result;
    return a.name.compareTo(b.name);
  }

  static int _compareNum(num? a, num? b) {
    if (a == null) return b == null ? 0 : -1;
    if (b == null) return 1;
    return a.compareTo(b);
  }
}

/// [item]'s key for [option]: see [LibrarySortKey].
LibrarySortKey sortKeyFor(ItemBaseModel item, SortingOptions option) {
  final overview = item.overview;
  final userData = item.userData;
  return librarySortKey(
    option,
    name: item.name,
    sortName: sortNameOf(item),
    communityRating: overview.communityRating,
    parentalRating: overview.parentalRating,
    dateAdded: overview.dateAdded,
    dateLastContentAdded: overview.dateLastContentAdded,
    favourite: userData.isFavourite,
    lastPlayed: userData.lastPlayed,
    folder: _folderTypes.contains(item.type),
    playCount: _hasUserData(item) ? userData.playCount : null,
    productionYear: overview.productionYear,
    premiere: overview.premiereDate,
    runTime: overview.runTime,
  );
}

/// The key for [option] of a thing with these values, wherever they were read
/// from - a model, or a library kept on the device. [sortName] as
/// [sortNameFrom] makes it; [playCount] null for a thing never touched.
LibrarySortKey librarySortKey(
  SortingOptions option, {
  required String name,
  required String sortName,
  double? communityRating,
  String? parentalRating,
  DateTime? dateAdded,
  DateTime? dateLastContentAdded,
  bool favourite = false,
  DateTime? lastPlayed,
  bool folder = false,
  int? playCount,
  int? productionYear,
  DateTime? premiere,
  Duration? runTime,
}) {
  int? time(DateTime? date) => date?.microsecondsSinceEpoch;
  final (num? first, num? second) = switch (option) {
    SortingOptions.sortName || SortingOptions.random => (null, null),
    SortingOptions.communityRating => (communityRating, null),
    SortingOptions.parentalRating => (parentalRatingScore(parentalRating), null),
    SortingOptions.dateAdded => (time(dateAdded), null),
    // The server keeps "never" as the first day of year 1 and leaves it out of
    // what it sends for a film: the two sort together.
    SortingOptions.dateLastContentAdded => (time(dateLastContentAdded) ?? _yearOne, null),
    SortingOptions.favorite => (favourite ? 1 : 0, null),
    SortingOptions.datePlayed => (time(lastPlayed), null),
    SortingOptions.folders => (folder ? 1 : 0, null),
    // Something never touched has no play count at all on the server, and
    // goes ahead of things played and then marked unplayed, which have 0.
    SortingOptions.playCount => (playCount, null),
    SortingOptions.releaseDate => (productionYear, time(premiere)),
    SortingOptions.runTime => (runTime?.inMicroseconds, null),
  };
  return LibrarySortKey(first, second, sortName, name.toLowerCase());
}

final int _yearOne = DateTime.utc(1).microsecondsSinceEpoch;

const _folderTypes = {
  FladderItemType.boxset,
  FladderItemType.collectionFolder,
  FladderItemType.folder,
  FladderItemType.musicAlbum,
  FladderItemType.musicArtist,
  FladderItemType.photoAlbum,
  FladderItemType.playlist,
  FladderItemType.season,
  FladderItemType.series,
};

bool _hasUserData(ItemBaseModel item) {
  final data = item.userData;
  return data.played ||
      data.isFavourite ||
      data.playCount > 0 ||
      data.lastPlayed != null ||
      data.playbackPositionTicks > 0;
}

/// The name an item sorts under, as the server has it: the sort name it sent
/// - with numbers padded, so 9 comes before 10 - or, where it sent none, the
/// name made into one the way Jellyfin makes them: lower case, without a
/// leading "the", "a" or "an".
String sortNameOf(ItemBaseModel item) => sortNameFrom(
  item.overview.sortName ??
      switch (item) {
        MovieModel(:final sortName) => sortName,
        SeriesModel(:final sortName) => sortName,
        _ => null,
      },
  item.name,
);

/// [sortNameOf] for a thing the server sent [serverSortName] and [name] for.
String sortNameFrom(String? serverSortName, String itemName) {
  if (serverSortName != null && serverSortName.isNotEmpty) return serverSortName.toLowerCase();
  final name = itemName.toLowerCase().trimLeft();
  for (final article in const ['the ', 'a ', 'an ']) {
    if (name.startsWith(article)) return name.substring(article.length).trimLeft();
  }
  return name;
}

/// How strict a parental rating is, as near as the app can tell to the score
/// the server sorts by: an age for the ratings that carry one ("NL-12",
/// "FSK-16", "15"), the score Jellyfin gives the common American and British
/// ones, and null for unrated or unknown, which the server sorts first.
///
/// The server reads the score from rating tables for every country; this
/// covers the ratings a library is made of in practice. One it does not know
/// sorts with the unrated, out of the server's place but never lost.
double? parentalRatingScore(String? rating) {
  if (rating == null) return null;
  var value = rating.trim().toUpperCase();
  if (value.isEmpty) return null;
  // A country in front: "NL-12", "DE-FSK 16", "GB-15".
  final country = RegExp(r'^[A-Z]{2}-').firstMatch(value);
  if (country != null) value = value.substring(country.end);
  final known = _ratingScores[value];
  if (known != null) return known;
  if (_unrated.contains(value)) return null;
  final age = RegExp(r'(\d+)').firstMatch(value);
  return age != null ? double.parse(age.group(1)!) : null;
}

const _unrated = {'NR', 'UR', 'UNRATED', 'NOT RATED', 'NOTRATED', 'N/A'};

const _ratingScores = <String, double>{
  'AL': 0,
  'ALL': 0,
  'A': 0,
  'U': 0,
  'G': 0,
  'E': 0,
  'TV-Y': 0,
  'TV-G': 0,
  'TV-Y7': 7,
  'TV-Y7-FV': 7,
  'PG': 10,
  'TV-PG': 10,
  'PG-13': 13,
  'TV-14': 14,
  'R': 17,
  'TV-MA': 17,
  'NC-17': 18,
  'X': 18,
  'XXX': 1000,
};
