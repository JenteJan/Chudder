// Two small labels that said two things at once.
//
// A film watched before and started over carried the watched tick and its
// progress bar together - in Continue Watching above all, which is nothing
// but things being watched. The bar wins: the tick is for watched through.
//
// The season picker said "Season 1" (the server's name, or a fallback in
// English) over season posters that said "Seizoen 1". One name for a season,
// everywhere, in the app's language.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/watched_state.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';

MovieModel _film(UserData userData) => MovieModel(
  originalTitle: 'Film',
  premiereDate: DateTime(2000),
  sortName: 'Film',
  status: '',
  name: 'Film',
  id: 'film',
  overview: const OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: userData,
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

EpisodeModel _episode(int season) => EpisodeModel(
  seriesName: 'Show',
  season: season,
  episode: 1,
  episodeEnd: null,
  name: 'Pilot',
  id: 'e$season',
  overview: const OverviewModel(),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

SeasonModel _season(int number, String name) => SeasonModel(
  parentImages: null,
  seasonName: name,
  episodeCount: 10,
  seriesId: 'show',
  season: number,
  seriesName: 'Show',
  name: name,
  id: 's$number',
  overview: const OverviewModel(),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: 10,
  primaryRatio: null,
  userData: const UserData(),
  canDelete: null,
  canDownload: null,
);

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final nl = lookupAppLocalizations(const Locale('nl'));

  group('the watched tick', () {
    test('watched through: the tick, no bar', () {
      final film = _film(const UserData(played: true));
      expect(film.playedThrough, isTrue);
      expect(film.inProgress, isFalse);
      expect(film.watchedState(en), isA<Played>());
    });

    test('watched before and started over: the bar, no tick', () {
      final film = _film(const UserData(played: true, progress: 42));
      expect(film.inProgress, isTrue);
      expect(film.playedThrough, isFalse);
      expect(film.watchedState(en), isA<Unplayed>());
    });

    test('never watched, half way: the bar only', () {
      final film = _film(const UserData(progress: 42));
      expect(film.inProgress, isTrue);
      expect(film.watchedState(en), isA<Unplayed>());
    });
  });

  group('a season\'s name', () {
    test('the server\'s English name in the app\'s language', () {
      expect(seasonLabel(nl, 1, name: 'Season 1'), 'Seizoen 1');
      expect(seasonLabel(en, 1, name: 'Season 1'), 'Season 1');
    });

    test('a name of the show\'s own is kept', () {
      expect(seasonLabel(nl, 0, name: 'Specials'), 'Specials');
    });

    test('no name: the app\'s word and the number', () {
      expect(seasonLabel(nl, 3), 'Seizoen 3');
      expect(seasonLabel(nl, 3, name: ''), 'Seizoen 3');
    });

    test('the poster and the picker say the same', () {
      final season = _season(1, 'Season 1');
      expect(season.localizedName(nl), 'Seizoen 1');
      final names = seasonNamesFor(nl, [_episode(1), _episode(2)], [season]);
      expect(names, {1: 'Seizoen 1', 2: 'Seizoen 2'});
    });
  });
}
