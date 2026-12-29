// A label's filters: what they let in, that they are kept as they are stored
// - also what a later version adds - and what a library's filters become.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/label_rule_filters.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/view_model.dart';

LabelFact fact(
  String id, {
  bool series = false,
  int? year,
  int? minutes,
  double? score,
  double? critics,
  String? age,
  List<String> genres = const [],
  List<String> tags = const [],
  List<String> studios = const [],
  bool played = false,
  bool started = false,
  bool favourite = false,
  DateTime? added,
  LabelRuleStatus? status,
}) => LabelFact(
  id: id,
  source: id,
  model: () => throw StateError('no card was asked for'),
  name: id,
  sortName: id,
  series: series,
  status: status,
  year: year,
  runTime: minutes == null ? null : Duration(minutes: minutes),
  score: score,
  critics: critics,
  age: age,
  genres: genres,
  tags: tags,
  studios: studios,
  played: played,
  started: started,
  favourite: favourite,
  added: added,
);

ViewModel view(String id, CollectionType type) => ViewModel(
  name: id,
  id: id,
  serverId: '',
  dateCreated: DateTime(2020),
  canDelete: false,
  canDownload: false,
  parentId: '',
  collectionType: type,
  playAccess: PlayAccess.full,
  recentlyAdded: const [],
  childCount: 0,
  imageData: null,
  path: null,
);

void main() {
  bool fits(LabelRule rule, LabelFact title) => rule.matcher(title);

  test('one of the genres, and all of the rest', () {
    final rule = LabelRule().withGenres(['Horror', 'Science-Fiction']).withScore(7);
    expect(fits(rule, fact('a', genres: ['horror'], score: 7)), isTrue);
    expect(fits(rule, fact('b', genres: ['Science Fiction'], score: 8)), isTrue);
    expect(fits(rule, fact('c', genres: ['Horror'], score: 6.9)), isFalse);
    expect(fits(rule, fact('d', genres: ['Comedy'], score: 9)), isFalse);
    expect(fits(rule, fact('e', genres: ['Horror'])), isFalse, reason: 'no score is not a high one');
  });

  test('each filter by itself', () {
    final rule = LabelRule();
    expect(fits(rule.withFavourite(true).withSeries(true), fact('a', favourite: true)), isFalse);
    expect(fits(rule.withFavourite(true).withSeries(true), fact('a', favourite: true, series: true)), isTrue);
    expect(fits(rule.withYears([(1980, 1989)]), fact('a', year: 1989)), isTrue);
    expect(fits(rule.withYears([(1980, 1989)]), fact('a', year: 1990)), isFalse);
    expect(fits(rule.withYears([(1980, null)]), fact('a')), isFalse);
    expect(fits(rule.withMinutes(90), fact('a', minutes: 90)), isTrue);
    expect(fits(rule.withMinutes(90), fact('a', minutes: 91)), isFalse);
    expect(fits(rule.withMinutes(90), fact('a')), isFalse);
    expect(fits(rule.withCritics(75), fact('a', critics: 75)), isTrue);
    expect(fits(rule.withCritics(75), fact('a', critics: 74)), isFalse);
    expect(fits(rule.withAges(['PG']), fact('a', age: 'R')), isFalse);
    expect(fits(rule.withStudios(['Pixar']), fact('a', studios: ['PIXAR'])), isTrue);
    expect(fits(rule.withText('mees'), fact('Meesterdief')), isTrue);
    expect(fits(rule.withWatched(LabelRuleWatched.unwatched), fact('a', played: true)), isFalse);
    expect(fits(rule.withWatched(LabelRuleWatched.unwatched), fact('a', started: true)), isTrue);
    expect(fits(rule.withWatched(LabelRuleWatched.started), fact('a', started: true)), isTrue);
    expect(fits(rule.withWatched(LabelRuleWatched.started), fact('a')), isFalse);
    expect(fits(rule.withWatched(LabelRuleWatched.watched), fact('a', played: true)), isTrue);
  });

  test('years apart, a long film, none of a genre, new, and a show that goes on', () {
    final rule = LabelRule();
    final years = rule.withYears([(2000, 2009), (1980, 1989)]);
    expect(LabelRule.read(years.json)!.years, [(1980, 1989), (2000, 2009)]);
    expect([for (final year in [1985, 1995, 2005]) fits(years, fact('a', year: year))], [true, false, true]);
    expect(years.withYears([(1980, 1989)]).json, {'y': 1980, 'z': 1989}, reason: 'one is kept as it always was');
    expect(fits(rule.withLonger(120), fact('a', minutes: 121)), isTrue);
    expect(fits(rule.withLonger(120), fact('a', minutes: 120)), isFalse);
    expect(fits(rule.withLonger(120), fact('a')), isFalse);
    final calm = rule.withNotGenres(['Science-Fiction']);
    expect(calm.isEmpty, isFalse);
    expect(fits(calm, fact('a', genres: ['Drama', 'Science Fiction'])), isFalse);
    expect(fits(calm, fact('a', genres: ['Drama'])), isTrue);
    final now = DateTime(2026, 12, 29);
    final fresh = rule.withDays(7).matcherWith(now: now);
    expect(fresh(fact('a', added: DateTime(2026, 12, 23))), isTrue);
    expect(fresh(fact('a', added: DateTime(2026, 12, 21))), isFalse);
    expect(fresh(fact('a')), isFalse);
    final running = rule.withStatus(LabelRuleStatus.continuing);
    expect(fits(running, fact('a', series: true, status: LabelRuleStatus.continuing)), isTrue);
    expect(fits(running, fact('a', series: true, status: LabelRuleStatus.ended)), isFalse);
    expect(fits(running, fact('a')), isFalse, reason: 'a film is no show');
  });

  test('in one label and not in another', () {
    final marks = {'kids': {'a', 'b'}, 'seen': {'b'}};
    final rule = LabelRule().withLabels(['kids']).withNotLabels(['seen']);
    final matches = rule.matcherWith(inLabel: (label) => marks[label] ?? const {});
    expect([for (final id in ['a', 'b', 'c']) matches(fact(id))], [true, false, false]);
    expect(LabelRule().withLabels(['gone']).matcherWith(inLabel: (_) => const {})(fact('a')), isFalse);
  });

  test('a rule that asks nothing lets nothing in', () {
    expect(LabelRule().isEmpty, isTrue);
    expect(LabelRule().withSeries(true).isEmpty, isTrue);
    expect(LabelRule.read({'k': 'movie'}), isNull);
    expect(LabelRule.read('nonsense'), isNull);
    expect(fits(LabelRule(), fact('a')), isFalse);
    // Nor does one only a later version understands.
    final later = LabelRule.read({'zz': 'awards'})!;
    expect(later.isEmpty, isFalse);
    expect(fits(later, fact('a')), isFalse);
  });

  test('equal when they say the same, and what is not known is kept', () {
    expect(
      LabelRule({
        'g': ['A'],
        'r': 7,
      }),
      LabelRule({
        'r': 7,
        'g': ['A'],
        't': <String>[],
      }),
    );
    expect(LabelRule().withScore(7.0), LabelRule({'r': 7}));
    final changed = LabelRule.read({'r': 7, 'zz': 'awards'})!.withScore(8);
    expect(changed.json, {'r': 8, 'zz': 'awards'});
    expect(LabelRule({'g': 'not a list', 'y': 'x'}).genres, isEmpty);
  });

  group('in a book', () {
    final now = DateTime(2026, 12, 27);
    final rule = LabelRule().withGenres(['Horror']);
    LabelBook book() =>
        LabelBook.empty.withFields('scary', {LabelFields.name: 'Eng', LabelFields.rule: rule.json}, now);

    test('it is stored and read back', () {
      final read = LabelBook.decode(book().encode());
      expect(read.label('scary')!.rule, rule);
      expect(read.label('scary'), book().label('scary'));
    });

    test('turned off, what was let in stays, and turned on again the filters decide', () {
      final later = now.add(const Duration(seconds: 1)), last = now.add(const Duration(seconds: 2));
      final marked = book().withMarks('scary', {
        'out': LabelMark.removed,
        'own': LabelMark.inside,
        'left': LabelMark.cleared,
      }, now);
      final off = marked.filled('scary', rule, ['new', 'out', 'own', 'left', 'old'], later);
      expect(off.label('scary')!.rule, isNull);
      expect(off.label('scary')!.keptRule, rule);
      expect({for (final entry in off.contents('scary')) entry.key}, {'new', 'own', 'left', 'old'});
      expect(off.contents('scary').first.key, 'new');
      final read = LabelBook.decode(off.encode());
      expect(read.contents('scary'), hasLength(4));
      expect(read.label('scary')!.keptRule, rule);

      final on = off.filling('scary', rule, last);
      expect(on.label('scary')!.rule, rule);
      expect(on.label('scary')!.keptRule, isNull);
      expect(on.contents('scary').single.key, 'own', reason: 'only what was put in by hand');
      expect(on.mark('scary', 'out')?.state, LabelMark.removed);
    });

    test('turned off here and changed there: the filters that stand decide', () {
      final off = book().filled('scary', rule, ['a', 'b'], now.add(const Duration(minutes: 1)));
      final other = LabelRule().withScore(7);
      final changed = book().withFields('scary', {LabelFields.rule: other.json}, now.add(const Duration(minutes: 5)));
      for (final both in [off.merge(changed), changed.merge(off)]) {
        expect(both.label('scary')!.rule, other);
        expect(both.contents('scary'), isEmpty);
        expect(both.labelsOf('a'), isEmpty);
        expect(both.contains('scary', 'a'), isFalse);
        // And turned off again only what those let in stays.
        final again = both.filled('scary', other, ['b', 'c'], now.add(const Duration(minutes: 9)));
        expect({for (final entry in again.contents('scary')) entry.key}, {'b', 'c'});
      }
    });

    test('merged, the label that stays takes the filters over', () {
      final both = book().withFields('plain', {LabelFields.name: 'Gewoon'}, now);
      final merged = both.merging('scary', 'plain', now.add(const Duration(seconds: 1)));
      expect(merged.label('plain')!.rule, rule);
      final kept = both.merging('scary', kWatchLaterId, now.add(const Duration(seconds: 1)));
      expect(kept.label(kWatchLaterId)?.rule, isNull, reason: 'Watch later is by hand');
    });

    test('what was taken out of the merged label stays out, unless it was put in the other', () {
      final both = book()
          .withMarks('scary', {'out': LabelMark.removed, 'both': LabelMark.removed}, now)
          .withFields('plain', {LabelFields.name: 'Gewoon'}, now)
          .withMarks('plain', {'both': LabelMark.inside}, now);
      final merged = both.merging('scary', 'plain', now.add(const Duration(seconds: 1)));
      expect(merged.mark('plain', 'out')?.state, LabelMark.removed);
      expect(merged.contains('plain', 'both'), isTrue);
      // Into one without its filters nothing has to be kept out.
      expect(both.merging('scary', kWatchLaterId, now).mark(kWatchLaterId, 'out'), isNull);
    });

    LabelContents of(LabelBook book, List<LabelFact> titles, {int? limit}) => LabelContents.filtered(
      book,
      book.label('scary')!,
      const LabelItemsState(),
      LabelMatches(titles: titles, total: titles.length),
      now,
      limit: limit,
    );
    List<String> ids(LabelContents contents) => LabelTitles.idsOf(contents.items);

    test('taken out by hand stays out, and no card is made for a row of thousands', () {
      final titles = [
        for (var i = 0; i < 3000; i++)
          fact(
            'f$i',
            genres: ['Horror'],
            added: DateTime(2020).add(Duration(hours: i)),
          ),
      ];
      final without = book().withMarks('scary', {'f2999': LabelMark.removed}, now);
      final row = of(without, titles, limit: 12);
      expect(row.items, hasLength(12));
      expect(ids(row), isNot(contains('f2999')));
      // At random: the first ones of the whole in the order of the day.
      final daily = without.withFields('scary', {LabelFields.sort: LabelSort.daily.name}, now);
      expect(ids(row), ids(of(daily, titles)).take(12));
      final newest = without.withFields('scary', {LabelFields.homeSort: LabelSort.added.name}, now);
      expect(ids(of(newest, titles, limit: 12)).first, 'f2998');
      expect(row.more, isTrue);
      expect(row.marked, 2999);
      expect(of(book(), titles), of(book(), titles));
    });

    test('a row has the first ones of the whole in every order, hidden ones left out', () {
      final titles = [
        for (var i = 0; i < 700; i++)
          fact(
            'f$i',
            year: 1950 + (i * 37) % 70,
            minutes: 60 + (i * 13) % 90,
            score: ((i * 7) % 100) / 10,
            played: i % 3 == 0,
            added: DateTime(2020).add(Duration(hours: (i * 31) % 500)),
          ),
      ];
      for (final watched in LabelWatched.values) {
        for (final sort in LabelSort.values) {
          final sorted = book().withFields('scary', {
            LabelFields.sort: sort.name,
            LabelFields.homeSort: sort.name,
            LabelFields.watched: watched.name,
          }, now);
          final row = of(sorted, titles, limit: 20);
          expect(ids(row), ids(of(sorted, titles)).take(20), reason: '$sort $watched');
          expect(row.watched.length, watched == LabelWatched.hide ? 234 : 0);
        }
      }
    });

    test('what is put in by hand stands among the rest, once', () {
      final titles = [fact('a', added: DateTime(2026)), fact('b', added: DateTime(2025))];
      final more = book().withMarks('scary', {'b': LabelMark.inside}, now);
      expect(ids(of(more, titles)), ['b', 'a'], reason: 'put in last');
      final missing = book().withMarks('scary', {'x': LabelMark.inside}, now);
      expect(of(missing, titles).wanted, ['x']);
      expect(of(missing, titles).marked, 3);
    });

    test('films and shows apart', () {
      final both = of(book(), [fact('a'), fact('b', series: true)]);
      expect(both.mixed, isTrue);
      expect(LabelTitles.idsOf(LabelTitles.ofKind(both.items, series: true)), ['b']);
      expect(of(book(), [fact('a')]).mixed, isFalse);
    });
  });

  group('out of a library', () {
    final libraries = [
      view('films', CollectionType.movies),
      view('kids', CollectionType.movies),
      view('shows', CollectionType.tvshows),
    ];

    test('its filters, and the kind for the libraries that hold only that', () {
      final rule = const LibraryFilterModel(
        genres: {'Horror': true, 'Comedy': false},
        itemFilters: {ItemFilter.isunplayed: true},
        years: {1984: true, 1980: true, 1981: true},
        minCommunityRating: 7,
        minCriticRating: 60,
      ).toLabelRule(shown: ['shows'], libraries: libraries);
      expect(rule.series, isTrue);
      expect(rule.libraries, isEmpty);
      expect(rule.genres, ['Horror']);
      expect(rule.watched, LabelRuleWatched.unwatched);
      expect(rule.years, [(1980, 1981), (1984, 1984)]);
      expect((rule.score, rule.critics), (7, 60));
    });

    test('one library of several of its kind is kept', () {
      final rule = const LibraryFilterModel(favourites: true).toLabelRule(shown: ['kids'], libraries: libraries);
      expect(rule.libraries, ['kids']);
      expect(rule.favourite, isTrue);
    });

    test('nothing on is no rule, and what a label cannot keep is told', () {
      expect(const LibraryFilterModel().toLabelRule(shown: ['films'], libraries: libraries).isEmpty, isTrue);
      expect(const LibraryFilterModel(nameStartsWith: 'A').hasMoreThanLabelRule(), isTrue);
      const labelled = LibraryFilterModel(labels: {'x': true});
      expect(labelled.hasMoreThanLabelRule(), isTrue, reason: 'one that fills itself');
      expect(labelled.hasMoreThanLabelRule(byHand: {'x'}), isFalse);
      expect(labelled.toLabelRule(shown: ['films'], libraries: libraries, byHand: {'x'}).labels, ['x']);
      expect(const LibraryFilterModel(sortingOption: SortingOptions.communityRating).labelSort, LabelSort.rating);
      expect(
        const LibraryFilterModel(
          types: {FladderItemType.series: true},
        ).toLabelRule(shown: const [], libraries: libraries).series,
        isTrue,
      );
    });
  });
}
