import 'dart:math' as math;

import 'package:chudder/providers/library_cache/library_entry.dart';

// The rows a library kept whole on the device makes of itself, worked out
// from its things alone: no request, so they are there on the frame the
// library is. Plain functions of the things, the same for the Library tab,
// Home's genre rows and a page's More like this.

/// A row needs at least this many things to be shown at all.
const kStoreRowMinItems = 4;

/// How many things a row of the device's holds: what fills the screen and
/// more, not the server's sixty. Each poster is a model to make when the
/// rows first show - 24 a row keeps the whole page to a few hundred - and
/// where the server answers for the same row its sixty replace these.
const kStoreRowItems = 24;

/// How many genre rows the Library tab shows of a library.
const kStoreGenreRows = 5;

/// How many of a page's More like this the device guesses before the server
/// answers.
const kStoreSimilarItems = 24;

/// How long it takes for something played to count half as much towards
/// which genres get a row.
const _genreHalfLife = Duration(days: 60);

/// One genre's row: its name and its things.
typedef StoreGenreRow = ({String genre, List<String> ids});

/// The rows one library makes of itself, as ids of its things. A row with
/// fewer than [kStoreRowMinItems] things is left empty.
class StoreRows {
  const StoreRows({
    this.latest = const [],
    this.resume = const [],
    this.favourites = const [],
    this.recentlyPlayed = const [],
    this.genres = const [],
    this.highlyRated = const [],
    this.similarSource,
    this.similar = const [],
  });

  /// Newest first: what was added last, a show by its newest episode.
  final List<String> latest;

  /// Films part-way through, the one played last first. Only a library of
  /// films: a show's episodes are not kept.
  final List<String> resume;

  /// The favourites, by name.
  final List<String> favourites;

  /// What was played, the latest first; a show once, by its latest episode.
  final List<String> recentlyPlayed;

  /// A few genres, the ones watched most and most recently first, and one
  /// for something else.
  final List<StoreGenreRow> genres;

  /// What is rated highly and has not been watched yet, the best first.
  final List<String> highlyRated;

  /// What [similar] is like: the thing finished last. Null with no row.
  final String? similarSource;
  final List<String> similar;
}

/// The kinds of thing of a library the rows are made of, as the server
/// names them ("Movie", "Series", "MusicAlbum").
bool _ofKinds(LibraryEntry entry, Set<String> kinds) => kinds.contains(entry.type);

/// Whether the account has started [entry]: a show any episode of.
bool storeStarted(LibraryEntry entry) {
  final data = entry.userData;
  return data.played || (data.percentage ?? 0) > 0 || data.playCount > 0 || data.lastPlayed != null;
}

/// Stable within a day for a library: the rows dealt from it, and the ones
/// kept for the next session's first frame, agree until the day is over.
int storeRowsSeed(String libraryId, DateTime now) {
  final day = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  var hash = day;
  for (final unit in libraryId.codeUnits) {
    hash = (hash * 31 + unit) & 0x3fffffff;
  }
  return hash;
}

List<String> _ids(Iterable<LibraryEntry> entries, int limit) => [for (final entry in entries.take(limit)) entry.id];

List<String> _enough(List<String> ids) => ids.length < kStoreRowMinItems ? const [] : ids;

/// [entries]' rows. [kinds]: the kinds of thing the library's rows show.
/// [playedShows]: a library of shows' shows by when they were last played
/// (see `LibraryMeta.played`). [shown]: the library with its collections in
/// place of their films, where the server lists what is new that way - empty
/// where it does but which is not known, and Latest is left to it.
/// [withSimilar]: whether to make the row of
/// things like the one finished last, where the server has none of its own.
StoreRows buildStoreRows(
  List<LibraryEntry> entries, {
  required Set<String> kinds,
  List<LibraryEntry>? shown,
  List<String> playedShows = const [],
  required int seed,
  required DateTime now,
  int genreRows = kStoreGenreRows,
  bool withSimilar = false,
}) {
  final own = [
    for (final entry in entries)
      if (_ofKinds(entry, kinds)) entry,
  ];
  final shows = kinds.contains('Series');
  final byId = shows ? {for (final entry in own) entry.id: entry} : const <String, LibraryEntry>{};

  // As the server is asked for it: by when something was last added to each,
  // which a film has none of, then by when it was added itself.
  final never = DateTime(0);
  final listed = shown == null
      ? own
      : [
          for (final entry in shown)
            if (_ofKinds(entry, {...kinds, 'BoxSet'})) entry,
        ];
  final latest = _top(listed, (a, b) {
    var order = (b.dateLastMediaAdded ?? never).compareTo(a.dateLastMediaAdded ?? never);
    if (order == 0) order = (b.dateAdded ?? never).compareTo(a.dateAdded ?? never);
    return order != 0 ? order : LibraryEntry.compareNames(b, a);
  });

  final resume = _top(
    own.where((entry) => entry.type == 'Movie' && entry.userData.positionTicks > 0 && !entry.userData.played),
    (a, b) => (b.userData.lastPlayed ?? DateTime(0)).compareTo(a.userData.lastPlayed ?? DateTime(0)),
  );

  final favourites = _top(own.where((entry) => entry.userData.favourite), LibraryEntry.compareNames);

  final played = _recentlyPlayed(own, byId, playedShows: shows ? playedShows : null);

  final similarSource = withSimilar ? _lastFinished(played) : null;
  final similar = similarSource == null ? const <String>[] : similarIds(similarSource, own, limit: kStoreRowItems);

  final highlyRated = _top(own.where((entry) => !storeStarted(entry) && _rating(entry) >= 7.0), (a, b) {
    final order = _rating(b).compareTo(_rating(a));
    return order != 0 ? order : LibraryEntry.compareNames(a, b);
  });

  return StoreRows(
    latest: _enough(_ids(latest, kStoreRowItems)),
    resume: _ids(resume, kStoreRowItems),
    favourites: _ids(favourites, kStoreRowItems),
    recentlyPlayed: _enough(_ids(played, kStoreRowItems)),
    genres: storeGenreRows(own, playedShows: shows ? playedShows : null, seed: seed, now: now, rows: genreRows),
    highlyRated: _enough(_ids(highlyRated, kStoreRowItems)),
    similarSource: similar.length < kStoreRowMinItems ? null : similarSource?.id,
    similar: _enough(similar),
  );
}

/// A rating out of ten: the community's, or the critics' scaled down.
double _rating(LibraryEntry entry) => entry.communityRating ?? (entry.criticRating ?? 0) / 10;

/// What was played, the latest first. Shows by [playedShows]' order, as the
/// server keeps it; anything else by its own last-played date.
List<LibraryEntry> _recentlyPlayed(
  List<LibraryEntry> own,
  Map<String, LibraryEntry> byId, {
  List<String>? playedShows,
}) {
  if (playedShows != null) {
    return [
      for (final id in playedShows)
        if (byId[id] case final entry? when storeStarted(entry)) entry,
    ];
  }
  return _top(
    own.where((entry) => entry.userData.lastPlayed != null),
    (a, b) => b.userData.lastPlayed!.compareTo(a.userData.lastPlayed!),
  );
}

/// The first [count] of [items] in [compare]'s order, as a stable sort of
/// all of them would have them, without sorting the rest: a row takes a few
/// dozen of a library of thousands.
List<T> _top<T>(Iterable<T> items, int Function(T a, T b) compare, {int count = kStoreRowItems}) {
  final top = <T>[];
  for (final item in items) {
    if (top.length == count && compare(item, top.last) >= 0) continue;
    var low = 0;
    var high = top.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (compare(item, top[middle]) < 0) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    top.insert(low, item);
    if (top.length > count) top.removeLast();
  }
  return top;
}

/// Of [played], the latest first, the latest one watched to its end - or
/// for shows, which say only how much of them was watched, the latest.
LibraryEntry? _lastFinished(List<LibraryEntry> played) {
  for (final entry in played) {
    if (entry.type == 'Series' || entry.userData.played) return entry;
  }
  return null;
}

/// How much each genre of [own] has been watched: each thing played adds
/// to its genres, the more the more recently - and a favourite a little.
/// Shows go by their place in [playedShows].
Map<String, double> storeGenreWeights(List<LibraryEntry> own, {List<String>? playedShows, required DateTime now}) {
  final rank = {for (final (index, id) in (playedShows ?? const <String>[]).indexed) id: index};
  final weights = <String, double>{};
  for (final entry in own) {
    if (entry.genres.isEmpty) continue;
    var weight = 0.0;
    final last = entry.userData.lastPlayed;
    final place = rank[entry.id];
    if (playedShows != null && place != null && storeStarted(entry)) {
      // A show has no date of its own: one place down the list counts as a
      // week older.
      weight = math.pow(0.5, place * 7 / _genreHalfLife.inDays).toDouble();
    } else if (last != null) {
      final days = now.difference(last).inHours / 24;
      weight = math.pow(0.5, math.max(0, days) / _genreHalfLife.inDays).toDouble();
    } else if (storeStarted(entry)) {
      // Played, but not when.
      weight = 0.15;
    }
    if (entry.userData.favourite) weight += 0.3;
    if (weight == 0) continue;
    // Once each, should the server name one twice.
    for (final genre in entry.genres.toSet()) {
      weights[genre] = (weights[genre] ?? 0) + weight;
    }
  }
  return weights;
}

/// [rows] genre rows of [own]: the genres watched most first (see
/// [storeGenreWeights]), and the last one any other genre, dealt by [seed]
/// - all of them dealt so with nothing watched yet. Each row what has not
/// been watched first, shuffled by [seed], and a thing in an earlier row
/// after the rest. Only genres with at least [kStoreRowMinItems] things.
List<StoreGenreRow> storeGenreRows(
  List<LibraryEntry> own, {
  List<String>? playedShows,
  required int seed,
  required DateTime now,
  int rows = kStoreGenreRows,
}) {
  if (rows <= 0) return const [];
  final byGenre = <String, List<LibraryEntry>>{};
  for (final entry in own) {
    for (final genre in entry.genres.toSet()) {
      (byGenre[genre] ??= []).add(entry);
    }
  }
  final eligible = [
    for (final MapEntry(key: genre, value: entries) in byGenre.entries)
      if (entries.length >= kStoreRowMinItems) genre,
  ]..sort();
  if (eligible.isEmpty) return const [];

  final random = math.Random(seed);
  final weights = storeGenreWeights(own, playedShows: playedShows, now: now);
  final watched = [
    for (final genre in eligible)
      if ((weights[genre] ?? 0) > 0) genre,
  ]..sort((a, b) => weights[b]!.compareTo(weights[a]!));
  final chosen = watched.take(math.max(0, rows - 1)).toList();
  // Something else: one genre not watched as much, or with nothing watched
  // yet, every row dealt.
  final others = [
    for (final genre in eligible)
      if (!chosen.contains(genre)) genre,
  ]..shuffle(random);
  chosen.addAll(others.take(rows - chosen.length));

  final used = <String>{};
  final result = <StoreGenreRow>[];
  for (final genre in chosen) {
    final entries = [...byGenre[genre]!]..shuffle(random);
    // Not watched and in no row above first, then watched, then the ones
    // already in a row - each group in the shuffle's order.
    final groups = List.generate(4, (_) => <LibraryEntry>[]);
    for (final entry in entries) {
      groups[(used.contains(entry.id) ? 2 : 0) + (entry.userData.played ? 1 : 0)].add(entry);
    }
    final ids = _ids(groups.expand((group) => group), kStoreRowItems);
    used.addAll(ids);
    result.add((genre: genre, ids: ids));
  }
  return result;
}

/// How alike [b] is to [a], from what both are kept with: shared genres
/// most, then studio, keywords, how close their years are, and a little of
/// [b]'s rating. Zero when they share no genre, studio or two keywords.
double storeSimilarity(LibraryEntry a, Set<String> genres, Set<String> studios, Set<String> tags, LibraryEntry b) {
  var sharedGenres = 0;
  for (final genre in b.genres) {
    if (genres.contains(genre)) sharedGenres++;
  }
  var sharedStudio = false;
  for (final studio in b.studios) {
    if (studios.contains(studio)) {
      sharedStudio = true;
      break;
    }
  }
  var sharedTags = 0;
  for (final tag in b.tags) {
    if (tags.contains(tag)) sharedTags++;
  }
  if (sharedGenres == 0 && !sharedStudio && sharedTags < 2) return 0;
  final union = genres.length + b.genres.length - sharedGenres;
  var score = union == 0 ? 0.0 : 4.0 * sharedGenres / union;
  if (sharedStudio) score += 1;
  score += 0.4 * math.min(sharedTags, 5);
  final years = a.year != null && b.year != null ? (a.year! - b.year!).abs() : null;
  if (years != null) score += math.max(0, 1 - years / 20);
  score += 0.5 * (_rating(b) / 10).clamp(0, 1);
  return score;
}

/// The things of [candidates] most like [source], best first: the device's
/// guess at More like this. Things of its own kind only.
List<String> similarIds(LibraryEntry source, Iterable<LibraryEntry> candidates, {int limit = kStoreSimilarItems}) {
  final genres = source.genres.toSet();
  final studios = source.studios.toSet();
  final tags = source.tags.toSet();
  final scored = <(double, LibraryEntry)>[];
  for (final entry in candidates) {
    if (entry.type != source.type || entry.id == source.id) continue;
    final score = storeSimilarity(source, genres, studios, tags, entry);
    if (score > 0) scored.add((score, entry));
  }
  final best = _top(scored, (a, b) {
    final order = b.$1.compareTo(a.$1);
    return order != 0 ? order : LibraryEntry.compareNames(a.$2, b.$2);
  }, count: limit);
  return [for (final (_, entry) in best) entry.id];
}
