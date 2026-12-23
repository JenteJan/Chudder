import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/util/continue_row.dart';

EpisodeModel _episode(
  String id,
  String show, {
  DateTime? lastPlayed,
  int season = 1,
  int episode = 1,
  double progress = 0,
  bool played = false,
}) =>
    EpisodeModel(
      seriesName: show,
      season: season,
      episode: episode,
      episodeEnd: null,
      name: id,
      id: id,
      overview: const OverviewModel(),
      parentId: show,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: UserData(lastPlayed: lastPlayed, progress: progress, played: played),
      parentImages: null,
      mediaStreams: MediaStreamsModel(versionStreams: const []),
      canDownload: null,
      canDelete: null,
    );

MovieModel _movie(String id, {DateTime? lastPlayed}) => MovieModel(
      originalTitle: id,
      premiereDate: DateTime(2000),
      sortName: id,
      status: '',
      name: id,
      id: id,
      overview: const OverviewModel(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: UserData(lastPlayed: lastPlayed),
      parentImages: null,
      mediaStreams: MediaStreamsModel(versionStreams: const []),
      canDownload: null,
      canDelete: null,
    );

List<String> _ids(List<ItemBaseModel> items) => items.map((item) => item.id).toList();

void main() {
  // Next up asked with enableResumable: the episode you are in the middle of,
  // and the one after the one you finished.
  final midway = _episode('show-a-e2', 'show-a', lastPlayed: DateTime(2026, 9, 10));
  final following = _episode('show-b-e5', 'show-b');
  final film = _movie('film', lastPlayed: DateTime(2026, 9, 12));
  final nextUp = <ItemBaseModel>[midway, following];
  final resume = <ItemBaseModel>[film, midway];

  group('combineContinueRow', () {
    test('shows waiting on their next episode go where they were watched, not ahead of a later film', () {
      // Three shows whose next episode was never started head Next up, in the
      // server's order; the episodes before them were finished days ago. A
      // film was paused since.
      final shows = [for (final name in ['a', 'b', 'c']) _episode('show-$name-next', 'show-$name')];
      final film = _movie('film', lastPlayed: DateTime(2026, 12, 3));
      final row = combineContinueRow(
        shows,
        [film],
        showsPlayedAt: {
          'show-a': DateTime(2026, 11, 30),
          'show-b': DateTime(2026, 12, 1),
          'show-c': DateTime(2026, 11, 20),
        },
      );
      expect(_ids(row), ['film', 'show-b-next', 'show-a-next', 'show-c-next']);
    });

    test('the episode after the one just finished leads the row', () {
      // Finished show-x e1 tonight: Next Up offers e2, never started, so it
      // carries no date. A film was paused two days ago.
      final row = combineContinueRow(
        [_episode('show-x-e2', 'show-x'), _episode('show-y-e5', 'show-y', lastPlayed: DateTime(2026, 9, 10))],
        [_movie('film', lastPlayed: DateTime(2026, 9, 12))],
      );
      expect(_ids(row), ['show-x-e2', 'film', 'show-y-e5']);
    });

    test('an undated episode further down stays where the server put it', () {
      final row = combineContinueRow(
        [
          _episode('show-a-e2', 'show-a', lastPlayed: DateTime(2026, 9, 14)),
          _episode('show-b-e5', 'show-b'),
          _episode('show-c-e3', 'show-c', lastPlayed: DateTime(2026, 9, 8)),
        ],
        [_movie('film', lastPlayed: DateTime(2026, 9, 12))],
      );
      // Somewhere between the 14th and the 8th; taken as just under the 14th.
      expect(_ids(row), ['show-a-e2', 'show-b-e5', 'film', 'show-c-e3']);
    });

    test('the episode in progress speaks for its show, not an earlier unwatched one', () {
      final row = combineContinueRow(
        [_episode('show-e1', 'show')],
        [_episode('show-e2', 'show', lastPlayed: DateTime(2026, 10, 7))],
      );
      expect(_ids(row), ['show-e2']);
    });
  });

  group('combineContinueRow, which half-watched episodes', () {
    // Episodes 2 and 4 of one show left half-way, 4 the more recent; a film
    // in between.
    final e2 = _episode('e2', 'show', episode: 2, lastPlayed: DateTime(2026, 9, 10));
    final e4 = _episode('e4', 'show', episode: 4, lastPlayed: DateTime(2026, 9, 14));
    final film = _movie('film', lastPlayed: DateTime(2026, 9, 12));
    // Resume newest first; Next Up names the episode in progress.
    final resume = <ItemBaseModel>[e4, film, e2];

    test('where you left off by default: one card', () {
      expect(_ids(combineContinueRow([e4], resume)), ['e4', 'film']);
    });

    test("first unfinished in the show's order", () {
      expect(_ids(combineContinueRow([e4], resume, episodes: ContinueEpisodes.first)), ['film', 'e2']);
    });

    test('all unfinished', () {
      expect(_ids(combineContinueRow([e4], resume, episodes: ContinueEpisodes.all)), ['e4', 'film', 'e2']);
    });

    test('finished the last one: the next is the one card, beside everything under way only where asked', () {
      // Episode 5 finished last night: Next Up offers 6, never started.
      final e6 = _episode('e6', 'show', episode: 6);
      expect(_ids(combineContinueRow([e6], resume)), ['e6', 'film']);
      // The unfinished ones first, for who asked for that.
      expect(_ids(combineContinueRow([e6], resume, episodes: ContinueEpisodes.first)), ['film', 'e2']);
      expect(_ids(combineContinueRow([e6], [film], episodes: ContinueEpisodes.first)), ['e6', 'film']);
      expect(_ids(combineContinueRow([e6], resume, episodes: ContinueEpisodes.all)), ['e6', 'e4', 'film', 'e2']);
    });

    test('a later season counts as after', () {
      final s2e1 = _episode('s2e1', 'show', season: 2, episode: 1);
      expect(_ids(combineContinueRow([s2e1], resume)), ['s2e1', 'film']);
    });

    test('a skipped earlier episode does not join them', () {
      final e1 = _episode('e1', 'show', episode: 1);
      expect(_ids(combineContinueRow([e1], resume, episodes: ContinueEpisodes.all)), ['e4', 'film', 'e2']);
    });
  });

  group('which episode of a show, by when it was watched', () {
    EpisodeModel half(int number, DateTime at) =>
        _episode('e$number', 'show', episode: number, lastPlayed: at, progress: 40);
    final yesterday = DateTime(2026, 12, 22);
    final today = DateTime(2026, 12, 23);

    test('an old half-watched one carried on with since is the last watched, wherever Resume had it', () {
      final row = combineContinueRow([], [half(4, yesterday), half(2, today)]);
      expect(_ids(row), ['e2']);
    });

    test('the next episode stays out when one was left half-way after finishing', () {
      // Finished 5 yesterday, then went back into 2 today.
      final row = combineContinueRow([_episode('e6', 'show', episode: 6)], [half(2, today)],
          showsPlayedAt: {'show': today});
      expect(_ids(row), ['e2']);
    });

    test('the next episode is there after finishing one, though a later one was left half-way before', () {
      final row = combineContinueRow([_episode('e6', 'show', episode: 6)], [half(8, yesterday)],
          showsPlayedAt: {'show': today});
      expect(_ids(row), ['e6']);
    });

    test('an episode begun just now, known to Next up alone, is the last watched', () {
      final row = combineContinueRow([half(6, today)], [half(4, yesterday)], showsPlayedAt: {'show': today});
      expect(_ids(row), ['e6']);
    });

    test('seen long ago, the next episode still goes by when its show was watched', () {
      final row = combineContinueRow(
        [_episode('e6', 'show', episode: 6, lastPlayed: DateTime(2020))],
        [_movie('film', lastPlayed: yesterday)],
        showsPlayedAt: {'show': today},
      );
      expect(_ids(row), ['e6', 'film']);
    });

    test('a show watched before all the dates there are does not lead the row', () {
      final row = combineContinueRow(
        [_episode('old', 'old show'), _episode('e6', 'show', episode: 6)],
        [_movie('film', lastPlayed: yesterday)],
        showsPlayedAt: {'show': DateTime(2026, 12, 20)},
      );
      expect(_ids(row).first, 'film');
    });

    test('from the downloads, one episode a show: the one to go on with', () {
      final seen = _episode('e1', 'show', episode: 1, lastPlayed: today, played: true);
      final videos = [for (final n in [4, 3, 2]) _episode('e$n', 'show', episode: n), seen, _movie('film')];
      expect(_ids(downloadedNextUp(videos)), ['e2', 'film']);
      // Nothing offered beside the one left half-way.
      expect(_ids(downloadedNextUp([half(2, today), _episode('e3', 'show', episode: 3)])), isEmpty);
    });
  });

  test('an item in more than one of the lists is one card', () {
    final film = _movie('film', lastPlayed: DateTime(2026, 12, 22));
    expect(_ids(combineContinueRow([], [film, film])), ['film']);
  });

  group('in rows of their own', () {
    final yesterday = DateTime(2026, 12, 22);
    final e4 = _episode('e4', 'show', episode: 4, lastPlayed: yesterday, progress: 40);
    final e6 = _episode('e6', 'show', episode: 6);
    final film = _movie('film', lastPlayed: yesterday);
    final finishedOneSince = {'show': DateTime(2026, 12, 23)};

    test('one card a show over the two rows', () {
      final apart = splitContinueRows([e6], [e4, film], showsPlayedAt: finishedOneSince);
      expect(_ids(apart.resume), ['film']);
      expect(_ids(apart.nextUp), ['e6']);
    });

    test('everything under way, where asked', () {
      final apart =
          splitContinueRows([e6], [e4, film], episodes: ContinueEpisodes.all, showsPlayedAt: finishedOneSince);
      expect(_ids(apart.resume), ['e4', 'film']);
      expect(_ids(apart.nextUp), ['e6']);
    });

    test('with no Next up row, the show keeps the card it has', () {
      final apart = splitContinueRows([], [e4, film], showsPlayedAt: finishedOneSince);
      expect(_ids(apart.resume), ['e4', 'film']);
    });
  });

  group('libraryContinueRows', () {
    final rows = [
      RecommendedModel(name: const Continue(), posters: resume),
      RecommendedModel(name: const NextUp(), posters: nextUp),
      RecommendedModel(name: const Latest(), posters: [_movie('new')]),
    ];

    test('combined, one row in the place of both, films and episodes together', () {
      final result = libraryContinueRows(rows, combine: true);
      expect(result.map((row) => row.name.runtimeType), [Continue, Latest]);
      expect(_ids(result.first.posters), ['film', 'show-a-e2', 'show-b-e5']);
    });

    test('split, Next up leaves out what Continue already has', () {
      final result = libraryContinueRows(rows, combine: false);
      expect(result.map((row) => row.name.runtimeType), [Continue, NextUp, Latest]);
      expect(_ids(result[0].posters), ['film', 'show-a-e2']);
      expect(_ids(result[1].posters), ['show-b-e5']);
    });

    test('combined without anything to resume is still the one row', () {
      final result = libraryContinueRows([
        RecommendedModel(name: const NextUp(), posters: [following]),
      ], combine: true);
      expect(result.single.name, isA<Continue>());
      expect(_ids(result.single.posters), ['show-b-e5']);
    });
  });
}
