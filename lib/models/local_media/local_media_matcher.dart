import 'dart:math' as math;

import 'package:collection/collection.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_name_parser.dart';

/// Something a local file could be: a film or a show, from the user's library
/// or from the server's metadata providers.
class LocalMatchCandidate {
  const LocalMatchCandidate({
    required this.source,
    required this.name,
    required this.isSeries,
    this.id,
    this.year,
    this.overview,
    this.imageUrl,
    this.backdropUrl,
    this.providerIds = const {},
    this.providerName,
  });

  final LocalMatchSource source;

  /// The library item's id; null for a remote result.
  final String? id;
  final String name;
  final bool isSeries;
  final int? year;
  final String? overview;
  final String? imageUrl;
  final String? backdropUrl;
  final Map<String, String> providerIds;

  /// Where a remote result came from: "TheMovieDb".
  final String? providerName;

  @override
  String toString() => 'LocalMatchCandidate(${source.name} $name ($year)${isSeries ? ' series' : ''} $id)';
}

/// An episode of a show in the library.
class LocalEpisodeCandidate {
  const LocalEpisodeCandidate({
    required this.id,
    required this.name,
    this.season,
    this.episode,
    this.episodeEnd,
    this.overview,
  });

  final String id;
  final String name;
  final int? season;
  final int? episode;
  final int? episodeEnd;
  final String? overview;
}

/// What the matcher asks the server. A fake in the tests; the app's is in
/// `local_media_provider.dart`.
abstract class LocalMatchApi {
  /// Films ([series] false) or shows in the user's libraries whose names
  /// contain [query], the server's way (punctuation and accents ignored).
  Future<List<LocalMatchCandidate>> searchLibrary(String query, {required bool series});

  /// A show's episodes, of one season or all of them.
  Future<List<LocalEpisodeCandidate>> libraryEpisodes(String seriesId, {int? season});

  /// Whether the server's metadata search may be asked. Jellyfin 10.9 and
  /// later let any signed-in user search; an older server, or one that said
  /// no, is not asked again.
  bool get canSearchRemote;

  Future<List<LocalMatchCandidate>> searchRemote(String query, {int? year, required bool series});
}

/// How alike two titles are, 0 to 1, after [normaliseTitle]: the better of
/// shared words and spelling.
double titleSimilarity(String a, String b) {
  final x = normaliseTitle(a);
  final y = normaliseTitle(b);
  if (x.isEmpty || y.isEmpty) return 0;
  if (x == y) return 1;
  final xs = x.split(' ').toSet();
  final ys = y.split(' ').toSet();
  final dice = 2 * xs.intersection(ys).length / (xs.length + ys.length);
  final longest = math.max(x.length, y.length);
  final spelling = 1 - _editDistance(x, y) / longest;
  return math.max(dice, spelling);
}

int _editDistance(String a, String b) {
  var previous = List<int>.generate(b.length + 1, (index) => index);
  var current = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    current[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      current[j] = math.min(math.min(current[j - 1] + 1, previous[j] + 1), previous[j - 1] + cost);
    }
    final swap = previous;
    previous = current;
    current = swap;
  }
  return previous[b.length];
}

/// A candidate's score for a parsed name, and whether it is good enough to
/// take without asking.
({double score, bool confident}) scoreCandidate(ParsedMediaName parsed, LocalMatchCandidate candidate) {
  final similarity = titleSimilarity(parsed.title, candidate.name);
  final wanted = parsed.year;
  final got = candidate.year;
  final yearKnown = wanted != null && got != null;
  final yearDiff = yearKnown ? (wanted - got).abs() : 0;
  // A year off by one is a release date read the other side of New Year; more
  // is another film of the same name ("Dune" 1984 and 2021).
  final yearAgrees = !yearKnown || yearDiff <= 1;
  var score = similarity;
  if (yearKnown) score += yearDiff == 0 ? 0.08 : (yearDiff == 1 ? 0.03 : -0.3);
  final confident = (similarity >= 0.92 && yearAgrees) || (similarity >= 0.8 && yearKnown && yearDiff == 0);
  return (score: score, confident: confident);
}

/// Finds what local files are: in the user's library first, then through the
/// server's metadata providers, and otherwise not at all.
class LocalMediaMatcher {
  const LocalMediaMatcher(this.api);

  final LocalMatchApi api;

  /// The best match for [parsed], or a [LocalMatchSource.none] match when
  /// nothing was close enough to take without asking.
  Future<LocalMediaMatch> match(ParsedMediaName parsed) async {
    if (parsed.title.trim().isEmpty) return const LocalMediaMatch.none(pinned: false);
    final series = parsed.isEpisode;

    final library = await _safe(() => api.searchLibrary(parsed.title, series: series));
    final libraryBest = _best(parsed, library);
    if (libraryBest != null) return resolve(libraryBest, parsed);

    if (api.canSearchRemote) {
      final remote = await _safe(() => api.searchRemote(parsed.title, year: parsed.year, series: series));
      final remoteBest = _best(parsed, remote);
      if (remoteBest != null) return resolve(remoteBest, parsed);
    }
    return const LocalMediaMatch.none(pinned: false);
  }

  /// Everything [query] finds, library before remote, best first - for the
  /// user to pick from.
  Future<List<LocalMatchCandidate>> candidates(String query, {int? year, required bool series}) async {
    final parsed = ParsedMediaName(title: query, year: year);
    final library = await _safe(() => api.searchLibrary(query, series: series));
    final remote =
        api.canSearchRemote ? await _safe(() => api.searchRemote(query, year: year, series: series)) : <LocalMatchCandidate>[];
    int byScore(LocalMatchCandidate a, LocalMatchCandidate b) =>
        scoreCandidate(parsed, b).score.compareTo(scoreCandidate(parsed, a).score);
    return [
      ...library.sorted(byScore),
      ..._withoutDuplicates(remote).sorted(byScore),
    ];
  }

  /// [candidate] as a match for a file read as [parsed]: for a show in the
  /// library, the episode the file is, when the library has it.
  Future<LocalMediaMatch> resolve(LocalMatchCandidate candidate, ParsedMediaName parsed, {bool pinned = false}) async {
    if (!candidate.isSeries) {
      return LocalMediaMatch(
        source: candidate.source,
        itemId: candidate.source == LocalMatchSource.library ? candidate.id : null,
        name: candidate.name,
        year: candidate.year,
        overview: candidate.overview,
        imageUrl: candidate.imageUrl,
        backdropUrl: candidate.backdropUrl,
        providerIds: candidate.providerIds,
        providerName: candidate.providerName,
        pinned: pinned,
      );
    }
    LocalEpisodeCandidate? episode;
    final seriesId = candidate.id;
    if (candidate.source == LocalMatchSource.library && seriesId != null && parsed.episode != null) {
      episode = await findEpisode(seriesId, parsed);
    }
    return LocalMediaMatch(
      source: candidate.source,
      itemId: episode?.id,
      seriesId: candidate.source == LocalMatchSource.library ? seriesId : null,
      name: episode?.name ?? parsed.episodeTitle,
      seriesName: candidate.name,
      year: candidate.year,
      overview: episode?.overview ?? candidate.overview,
      imageUrl: candidate.imageUrl,
      backdropUrl: candidate.backdropUrl,
      season: episode?.season ?? parsed.season,
      episode: episode?.episode ?? parsed.episode,
      providerIds: candidate.providerIds,
      providerName: candidate.providerName,
      isEpisode: true,
      pinned: pinned,
    );
  }

  /// The library episode a file numbered as [parsed] is. Without a season
  /// ("Show - 27", the anime way) the number is tried as an episode of the
  /// first season, then counted through all seasons in order.
  Future<LocalEpisodeCandidate?> findEpisode(String seriesId, ParsedMediaName parsed) async {
    final number = parsed.episode;
    if (number == null) return null;
    bool covers(LocalEpisodeCandidate e) =>
        e.episode == number || (e.episode != null && e.episodeEnd != null && e.episode! <= number && number <= e.episodeEnd!);

    if (parsed.season != null) {
      final episodes = await _safe(() => api.libraryEpisodes(seriesId, season: parsed.season));
      return episodes.firstWhereOrNull((e) => (e.season == null || e.season == parsed.season) && covers(e));
    }
    final all = await _safe(() => api.libraryEpisodes(seriesId));
    final inFirst = all.firstWhereOrNull((e) => e.season == 1 && covers(e));
    if (inFirst != null) return inFirst;
    final regular = all.where((e) => (e.season ?? 1) > 0).toList()
      ..sort((a, b) {
        final bySeason = (a.season ?? 0).compareTo(b.season ?? 0);
        return bySeason != 0 ? bySeason : (a.episode ?? 0).compareTo(b.episode ?? 0);
      });
    return number >= 1 && number <= regular.length ? regular[number - 1] : null;
  }

  LocalMatchCandidate? _best(ParsedMediaName parsed, List<LocalMatchCandidate> candidates) {
    LocalMatchCandidate? best;
    double bestScore = -1;
    for (final candidate in candidates) {
      final scored = scoreCandidate(parsed, candidate);
      if (!scored.confident) continue;
      // A result with a picture over one without, at the same score: two
      // providers often return the same film.
      final score = scored.score + (candidate.imageUrl != null ? 0.001 : 0);
      if (score > bestScore) {
        best = candidate;
        bestScore = score;
      }
    }
    return best;
  }

  /// The providers each return the same film; the first one with a picture
  /// is kept.
  List<LocalMatchCandidate> _withoutDuplicates(List<LocalMatchCandidate> candidates) {
    final kept = <String, LocalMatchCandidate>{};
    for (final candidate in candidates) {
      final key = '${normaliseTitle(candidate.name)}|${candidate.year}';
      final existing = kept[key];
      if (existing == null || (existing.imageUrl == null && candidate.imageUrl != null)) kept[key] = candidate;
    }
    return kept.values.toList();
  }

  Future<List<T>> _safe<T>(Future<List<T>> Function() call) async {
    try {
      return await call();
    } catch (_) {
      return const [];
    }
  }
}
