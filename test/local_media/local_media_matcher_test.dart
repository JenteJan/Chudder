import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_matcher.dart';
import 'package:chudder/models/local_media/local_media_name_parser.dart';

/// A library and a metadata provider in memory. Searches behave as the
/// server's do: a name contains the query, punctuation and case ignored.
class FakeMatchApi implements LocalMatchApi {
  FakeMatchApi({
    this.films = const [],
    this.shows = const [],
    this.episodes = const {},
    this.remoteFilms = const [],
    this.remoteShows = const [],
    this.remoteAllowed = true,
  });

  final List<LocalMatchCandidate> films;
  final List<LocalMatchCandidate> shows;
  final Map<String, List<LocalEpisodeCandidate>> episodes;
  final List<LocalMatchCandidate> remoteFilms;
  final List<LocalMatchCandidate> remoteShows;
  final bool remoteAllowed;

  final calls = <String>[];

  bool _contains(String name, String query) => normaliseTitle(name).contains(normaliseTitle(query));

  @override
  bool get canSearchRemote => remoteAllowed;

  @override
  Future<List<LocalMatchCandidate>> searchLibrary(String query, {required bool series}) async {
    calls.add('library:${series ? 'series' : 'movie'}:$query');
    return (series ? shows : films).where((c) => _contains(c.name, query)).toList();
  }

  @override
  Future<List<LocalEpisodeCandidate>> libraryEpisodes(String seriesId, {int? season}) async {
    calls.add('episodes:$seriesId:${season ?? 'all'}');
    return (episodes[seriesId] ?? const []).where((e) => season == null || e.season == season).toList();
  }

  @override
  Future<List<LocalMatchCandidate>> searchRemote(String query, {int? year, required bool series}) async {
    calls.add('remote:${series ? 'series' : 'movie'}:$query');
    return (series ? remoteShows : remoteFilms).where((c) => _contains(c.name, query)).toList();
  }
}

LocalMatchCandidate libraryFilm(String id, String name, int? year) =>
    LocalMatchCandidate(source: LocalMatchSource.library, id: id, name: name, year: year, isSeries: false);

LocalMatchCandidate libraryShow(String id, String name, int? year) =>
    LocalMatchCandidate(source: LocalMatchSource.library, id: id, name: name, year: year, isSeries: true);

LocalMatchCandidate remote(String name, int? year, {bool series = false, String? image}) => LocalMatchCandidate(
      source: LocalMatchSource.remote,
      name: name,
      year: year,
      isSeries: series,
      imageUrl: image,
      providerName: 'TheMovieDb',
      providerIds: const {'Tmdb': '1'},
    );

void main() {
  final library = FakeMatchApi(
    films: [
      libraryFilm('bbb', 'Big Buck Bunny', 2008),
      libraryFilm('llamigos', 'Caminandes: Llamigos', 2016),
      libraryFilm('dune84', 'Dune', 1984),
      libraryFilm('dune21', 'Dune', 2021),
      libraryFilm('haxan', 'Häxan', 1922),
      libraryFilm('matrix', 'The Matrix', 1999),
      libraryFilm('matrix2', 'The Matrix Reloaded', 2003),
    ],
    shows: [
      libraryShow('pioneer', 'Pioneer One', 2010),
      libraryShow('frieren', 'Frieren: Beyond Journey\'s End', 2023),
    ],
    episodes: {
      'pioneer': [
        const LocalEpisodeCandidate(id: 'p101', name: 'Earthfall', season: 1, episode: 1),
        const LocalEpisodeCandidate(id: 'p102', name: 'The Man From Mars', season: 1, episode: 2),
        const LocalEpisodeCandidate(id: 'p103', name: 'Alone in the Night', season: 1, episode: 3),
        const LocalEpisodeCandidate(id: 'p201', name: 'Second', season: 2, episode: 1),
      ],
      'frieren': [
        for (var i = 1; i <= 28; i++) LocalEpisodeCandidate(id: 'f1-$i', name: 'Episode $i', season: 1, episode: i),
        for (var i = 1; i <= 10; i++) LocalEpisodeCandidate(id: 'f2-$i', name: 'S2 Episode $i', season: 2, episode: i),
      ],
    },
    remoteFilms: [
      remote('Sintel', 2010),
      remote('Sintel', 2010, image: 'https://image.example/sintel.jpg'),
      remote('Tears of Steel', 2012),
    ],
    remoteShows: [remote('Breaking Bad', 2008, series: true)],
  );
  final matcher = LocalMediaMatcher(library);

  group('library first', () {
    test('a film by its release name is the library item, id and all', () async {
      final match = await matcher.match(parseMediaPath('Big.Buck.Bunny.2008.1080p.BluRay.x264.mkv'));
      expect(match.source, LocalMatchSource.library);
      expect(match.itemId, 'bbb');
      expect(match.isLibraryItem, isTrue);
      expect(match.pinned, isFalse);
    });

    test('punctuation the file name could not have still matches', () async {
      final match = await matcher.match(parseMediaPath('Caminandes.Llamigos.2016.mkv'));
      expect(match.itemId, 'llamigos');
    });

    test('accents the file name left out still match', () async {
      final match = await matcher.match(parseMediaPath('Haxan (1922).mkv'));
      expect(match.itemId, 'haxan');
    });

    test('the year picks between films of one name', () async {
      expect((await matcher.match(parseMediaPath('Dune.2021.2160p.mkv'))).itemId, 'dune21');
      expect((await matcher.match(parseMediaPath('Dune (1984).mkv'))).itemId, 'dune84');
    });

    test('a year off by one still matches; one far off does not', () async {
      expect((await matcher.match(parseMediaPath('The.Matrix.2000.mkv'))).itemId, 'matrix');
      final wrong = await matcher.match(parseMediaPath('The.Matrix.2019.mkv'));
      expect(wrong.itemId, isNull);
    });

    test('a longer title that only contains the name is not taken', () async {
      final match = await matcher.match(parseMediaPath('The.Matrix.Reloaded.2003.mkv'));
      expect(match.itemId, 'matrix2');
    });

    test('an episode is found through its show, season and number', () async {
      final match = await matcher.match(parseMediaPath('Pioneer.One.S01E02.mp4'));
      expect(match.source, LocalMatchSource.library);
      expect(match.isEpisode, isTrue);
      expect(match.seriesId, 'pioneer');
      expect(match.itemId, 'p102');
      expect(match.name, 'The Man From Mars');
      expect(match.season, 1);
      expect(match.episode, 2);
      expect(library.calls, contains('episodes:pioneer:1'));
    });

    test('an episode the library lacks keeps the show, without an item to report to', () async {
      final match = await matcher.match(parseMediaPath('/tv/Pioneer One/Season 3/05.mkv'));
      expect(match.source, LocalMatchSource.library);
      expect(match.seriesId, 'pioneer');
      expect(match.itemId, isNull);
      expect(match.isLibraryItem, isFalse);
      expect(match.season, 3);
      expect(match.episode, 5);
    });

    test('an absolute number counts on through the seasons', () async {
      final api = FakeMatchApi(shows: [libraryShow('frieren', 'Frieren', 2023)], episodes: library.episodes);
      final match = await LocalMediaMatcher(api).match(parseMediaPath('[SubsPlease] Frieren - 30 (1080p).mkv'));
      expect(match.itemId, 'f2-2');
      final early = await LocalMediaMatcher(api).match(parseMediaPath('[SubsPlease] Frieren - 12 (1080p).mkv'));
      expect(early.itemId, 'f1-12');
    });
  });

  group('then the providers', () {
    test('a film not in the library is looked up remotely, the copy with a picture first', () async {
      final match = await matcher.match(parseMediaPath('Sintel.2010.1080p.mkv'));
      expect(match.source, LocalMatchSource.remote);
      expect(match.itemId, isNull);
      expect(match.name, 'Sintel');
      expect(match.imageUrl, 'https://image.example/sintel.jpg');
      expect(match.providerName, 'TheMovieDb');
    });

    test('a show not in the library is looked up remotely, keeping the file\'s numbers', () async {
      final match = await matcher.match(parseMediaPath('Breaking.Bad.S02E05.720p.mkv'));
      expect(match.source, LocalMatchSource.remote);
      expect(match.seriesName, 'Breaking Bad');
      expect(match.isEpisode, isTrue);
      expect(match.season, 2);
      expect(match.episode, 5);
      expect(match.seriesId, isNull);
    });

    test('remote search is not asked when the server does not allow it', () async {
      final api = FakeMatchApi(remoteFilms: [remote('Sintel', 2010)], remoteAllowed: false);
      final match = await LocalMediaMatcher(api).match(parseMediaPath('Sintel.2010.mkv'));
      expect(match.source, LocalMatchSource.none);
      expect(api.calls.any((call) => call.startsWith('remote')), isFalse);
    });

    test('nothing close enough leaves the file by its name, unpinned', () async {
      final match = await matcher.match(parseMediaPath('Holiday.Video.2019.mp4'));
      expect(match.source, LocalMatchSource.none);
      expect(match.pinned, isFalse);
    });

    test('a failing server is the same as no answer', () async {
      final match = await LocalMediaMatcher(_ThrowingApi()).match(parseMediaPath('Sintel.2010.mkv'));
      expect(match.source, LocalMatchSource.none);
    });
  });

  group('picking by hand', () {
    test('candidates list the library before the providers, best first', () async {
      final found = await matcher.candidates('Dune', year: 2021, series: false);
      expect(found.first.id, 'dune21');
      expect(found.map((c) => c.source).toSet(), {LocalMatchSource.library});
    });

    test('a chosen show resolves the episode from the numbers given', () async {
      final match = await matcher.resolve(
        libraryShow('pioneer', 'Pioneer One', 2010),
        const ParsedMediaName(title: 'Pioneer One', season: 1, episode: 3),
        pinned: true,
      );
      expect(match.itemId, 'p103');
      expect(match.pinned, isTrue);
    });
  });

  group('scores', () {
    test('titles compare without case, punctuation and articles', () {
      expect(titleSimilarity('The Matrix', 'matrix'), 1);
      expect(titleSimilarity('Caminandes: Llamigos', 'Caminandes Llamigos'), 1);
      expect(titleSimilarity('Matrix', 'Matrix Reloaded'), lessThan(0.9));
    });

    test('a match round-trips through storage', () {
      const match = LocalMediaMatch(
        source: LocalMatchSource.library,
        itemId: 'x',
        seriesId: 's',
        name: 'Name',
        seriesName: 'Show',
        year: 2001,
        season: 1,
        episode: 2,
        providerIds: {'Tmdb': '5'},
        providerName: 'TheMovieDb',
        isEpisode: true,
        pinned: true,
      );
      expect(LocalMediaMatch.fromJson(match.toJson()), match);
    });
  });
}

class _ThrowingApi implements LocalMatchApi {
  @override
  bool get canSearchRemote => true;

  @override
  Future<List<LocalEpisodeCandidate>> libraryEpisodes(String seriesId, {int? season}) => throw Exception('offline');

  @override
  Future<List<LocalMatchCandidate>> searchLibrary(String query, {required bool series}) => throw Exception('offline');

  @override
  Future<List<LocalMatchCandidate>> searchRemote(String query, {int? year, required bool series}) =>
      throw Exception('offline');
}
