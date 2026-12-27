// What a search can be for (the "Search for" chip's options per page), and
// how the keyboard's suggestions are ranked: the likeliest thing being typed
// toward, by the name first, then by what the user already reaches for.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/util/search_relevance.dart';

MovieModel _movie(String name, {UserData userData = const UserData(), double? rating}) => MovieModel(
  originalTitle: name,
  premiereDate: DateTime(2000),
  sortName: name,
  status: "",
  name: name,
  id: name,
  overview: OverviewModel(communityRating: rating),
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

/// A pill as the search field ranks one: a title, or a person by name.
typedef _Pill = ({String name, SearchCandidate candidate});

_Pill _title(MovieModel movie) => (name: movie.name, candidate: SearchCandidate.of(movie));
_Pill _person(String name) => (name: name, candidate: SearchCandidate(name: name, type: FladderItemType.person));
_Pill _studio(String name) =>
    (name: name, candidate: SearchCandidate(name: name, type: FladderItemType.folder, studio: true));

List<String> _ranked(List<_Pill> pills, String query) =>
    rankByLikelihood(pills, query, (pill) => pill.candidate).map((pill) => pill.name).toList();

void main() {
  group('search for: the options a page offers', () {
    test('the Search tab with Seerr: every kind', () {
      expect(searchKindsFor((people: true, studios: true, labels: true, discover: true)), SearchKind.values);
    });

    test('no Seerr: no Discover', () {
      expect(searchKindsFor((people: true, studios: true, labels: false, discover: false)), [
        SearchKind.all,
        SearchKind.titles,
        SearchKind.people,
        SearchKind.studios,
      ]);
    });

    test('a library: no Studios row, so no Studios', () {
      expect(searchKindsFor((people: true, studios: false, labels: false, discover: true)), [
        SearchKind.all,
        SearchKind.titles,
        SearchKind.people,
        SearchKind.discover,
      ]);
    });

    test('a library with its kinds ticked: no People row either', () {
      expect(searchKindsFor((people: false, studios: false, labels: false, discover: false)), [SearchKind.all, SearchKind.titles]);
    });

    test('only everything and titles ask for the titles', () {
      expect(
        [
          for (final kind in SearchKind.values)
            if (kind.showsTitles) kind,
        ],
        [SearchKind.all, SearchKind.titles],
      );
    });
  });

  group('keyboard suggestions: likeliest first', () {
    test('exact, then starting with it, then a word starting with it, then holding it', () {
      expect(
        _ranked([
          _title(_movie('Atlantis')),
          _title(_movie('The Lantern Keeper')),
          _title(_movie('Lantern')),
          _title(_movie('Lanterns of the North')),
        ], 'lantern'),
        ['Lantern', 'Lanterns of the North', 'The Lantern Keeper', 'Atlantis'],
      );
      expect(_ranked([_title(_movie('Atlantis')), _title(_movie('The Lantern')), _title(_movie('Lanterns'))], 'lan'), [
        'Lanterns',
        'The Lantern',
        'Atlantis',
      ]);
    });

    test('a person whose name starts with the query comes before titles that only hold it', () {
      expect(_ranked([_title(_movie('Shanahan Story')), _title(_movie('Ohana Beach')), _person('Hana Sato')], 'hana'), [
        'Hana Sato',
        'Ohana Beach',
        'Shanahan Story',
      ]);
    });

    test('a studio starting with the query beats a title holding it', () {
      expect(_ranked([_title(_movie('The Northlight Diaries')), _studio('Northlight Pictures')], 'northl'), [
        'Northlight Pictures',
        'The Northlight Diaries',
      ]);
    });

    test('on an equal match, titles before people', () {
      expect(_ranked([_person('Maya Lindqvist'), _title(_movie('Maya'))], 'may'), ['Maya', 'Maya Lindqvist']);
      expect(_ranked([_person('Maya Lindqvist'), _title(_movie('Mayan Gold'))], 'may'), [
        'Mayan Gold',
        'Maya Lindqvist',
      ]);
    });

    test('then what the user reaches for: favourite, in progress, played, rating - not the alphabet', () {
      final pills = [
        _title(_movie('The Aardvark')),
        _title(_movie('The Rated', rating: 8.5)),
        _title(_movie('The Played', userData: UserData(playCount: 3, lastPlayed: DateTime(2020)))),
        _title(_movie('The Resumed', userData: const UserData(progress: 40))),
        _title(_movie('The Loved', userData: const UserData(isFavourite: true))),
      ];
      expect(_ranked(pills, 'the'), ['The Loved', 'The Resumed', 'The Played', 'The Rated', 'The Aardvark']);
    });

    test('played more recently before played more often', () {
      final pills = [
        _title(_movie('Night One', userData: UserData(playCount: 9, lastPlayed: DateTime(2019)))),
        _title(_movie('Night Two', userData: UserData(playCount: 1, lastPlayed: DateTime(2026)))),
      ];
      expect(_ranked(pills, 'night'), ['Night Two', 'Night One']);
    });
  });
}
