// The search's results are the only thing shown while typing: the grid of
// titles, and under it a row each for the people the search matches and what
// Seerr can find that the server has not got. The field's own drop-down of
// suggestions is gone; the rows follow the same pause in the typing as the
// grid, ask once per search, keep their answer until the next one is in, and
// drop an answer a newer search has overtaken.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/discover_search_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/search_extras_provider.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/library_search/widgets/suggestion_search_bar.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'harness/screen_app.dart';

final _people = find.byKey(const Key('search-people'));
final _discover = find.byKey(const Key('search-discover'));

/// Seerr's answer, a film it can find that the server has not got.
SeerrDashboardPosterModel _discoverPoster(String query) => SeerrDashboardPosterModel(
  id: 'seerr-$query',
  type: SeerrMediaType.movie,
  tmdbId: 7,
  title: 'Requestable $query',
  overview: '',
  images: ImagesData(),
  mediaStatus: SeerrMediaStatus.unknown,
  jellyfinItemId: null,
);

/// Discover asked through [asked], answering at once.
dynamic _discoverOverride(List<String> asked) => discoverSearchProvider.overrideWith((ref, query) async {
  if (query.trim().isEmpty) return const [];
  asked.add(query);
  return [_discoverPoster(query)];
});

Future<void> _typeQuickly(ScreenRender r, String text) async {
  for (var i = 1; i <= text.length; i++) {
    await r.tester.enterText(find.byType(TextField).first, text.substring(0, i));
    await r.tester.pump(const Duration(milliseconds: 90));
  }
}

/// A search the way a remote finishes one: the text, then done.
Future<void> _submit(ScreenRender r, String text) async {
  final field = r.tester.widget<TextField>(find.byType(TextField).first);
  field.controller!.text = text;
  field.onSubmitted!(text);
  await r.settle(rounds: 16);
}

void main() {
  searchGridRenders();

  renderScreen('search sections follow the typing, once', sizes: const [ScreenSize.desktop], (r) async {
    final discoverAsked = <String>[];
    await r.open('/search', seerr: true, overrides: [_discoverOverride(discoverAsked)]);
    final peopleAsked = <String>[];
    final otherSearches = <String>[];
    r.cat.responseDelay = (endpoint, args) {
      final term = args[#searchTerm] as String?;
      if (term == null || term.isEmpty) return null;
      if (endpoint == 'personsGet') {
        peopleAsked.add(term);
      } else if (endpoint != 'usersUserIdItemsGet' && endpoint != 'studiosGet') {
        otherSearches.add('$endpoint:$term');
      }
      return null;
    };

    await r.tester.tap(find.byType(TextField).first);
    await _typeQuickly(r, 'the');
    expect(peopleAsked, isEmpty, reason: 'nothing asked while the typing goes on');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 16);

    expect(peopleAsked, ['the'], reason: 'one people search, for the whole query');
    expect(discoverAsked, ['the'], reason: 'one Discover search, for the whole query');
    expect(otherSearches, isEmpty, reason: 'no second search of titles for a list of suggestions');
    expect(await r.scrollTo(_people), isTrue, reason: 'the people have a row');
    expect(await r.scrollTo(_discover), isTrue, reason: 'Discover has a row');
    expect(find.text('Requestable the'), findsWidgets);

    // The keyboard's suggestions are the grid's own titles: nothing asked.
    final key = r.tester.widget<SuggestionSearchBar>(find.byType(SuggestionSearchBar)).key!;
    final notifier = r.container.read(librarySearchProvider(key).notifier);
    final shown = await notifier.resultsFor('the');
    expect(shown.map((item) => item.id), r.container.read(librarySearchProvider(key)).posters.map((item) => item.id));
    expect(shown, isNotEmpty);
    expect(otherSearches, isEmpty);
  });

  renderScreen(
    'search sections hold their answer, drop stale ones and hide when empty',
    sizes: const [ScreenSize.phone, ScreenSize.desktop],
    (r) async {
      final answers = <String, Completer<SearchExtras>>{};
      SearchExtras people(List<String> names) =>
          (people: [for (final name in names) Person(id: 'p-$name', name: name)], studios: const []);
      await r.open(
        '/search',
        overrides: [
          searchExtrasProvider.overrideWith((ref, search) {
            if (search.query.trim().isEmpty) return (people: const <Person>[], studios: const <ItemBaseModel>[]);
            return (answers[search.query] ??= Completer<SearchExtras>()).future;
          }),
        ],
      );

      await _submit(r, 'the');
      answers['the']!.complete(people(['Ada Theron']));
      await r.settle(rounds: 4);
      expect(await r.scrollTo(_people), isTrue);
      expect(find.text('Ada Theron'), findsOneWidget);

      // A new search out: the row stays as it was until its answer is in.
      await _submit(r, 'theo');
      expect(answers['theo']!.isCompleted, isFalse);
      expect(find.text('Ada Theron'), findsOneWidget, reason: 'the last answer stays until the next is in');

      // Overtaken before it answers: its answer, late, is not shown.
      await _submit(r, 'theod');
      answers['theod']!.complete(people(['Theodora Fenn']));
      await r.settle(rounds: 4);
      answers['theo']!.complete(people(['Stale Answer']));
      await r.settle(rounds: 4);
      expect(find.text('Theodora Fenn'), findsOneWidget);
      expect(find.text('Stale Answer'), findsNothing, reason: 'an overtaken answer is dropped');

      // Nobody matches: no row, no heading.
      await _submit(r, 'theodx');
      answers['theodx']!.complete(people(const []));
      await r.settle(rounds: 4);
      expect(_people, findsNothing, reason: 'no row without people');
      expect(find.text('People'), findsNothing);

      // The field emptied: the page without a search, and no rows.
      await _submit(r, '');
      expect(_people, findsNothing);
      expect(_discover, findsNothing);
    },
  );

  // The Library tab's search pill opens the library's grid, and the field has
  // the selection once it lands: focused on the way in, the field was taken
  // down under the pill's flight and built again without it.
  renderScreen(
    'library search pill lands in the field',
    sizes: const [ScreenSize.phone, ScreenSize.desktop, ScreenSize.tv],
    (r) async {
      await r.open('/libraries');
      final pill = find.text('Search Movies...');
      expect(pill, findsOneWidget);
      await r.tester.tap(pill);
      await r.settle();
      expect(
        find.byWidgetPredicate((widget) => widget is LibrarySearchScreen && widget.parentId?.first == 'lib-movies'),
        findsOneWidget,
      );
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        focused?.findAncestorWidgetOfExactType<SuggestionSearchBar>(),
        isNotNull,
        reason: 'the search field has the selection after the transition',
      );
      if (!r.size.isTv) {
        expect(focused?.findAncestorWidgetOfExactType<EditableText>(), isNotNull, reason: 'with the caret in it');
        // Typing goes straight in.
        r.tester.testTextInput.enterText('nor');
        await r.tester.pump();
        expect(r.tester.widget<TextField>(find.byType(TextField).first).controller!.text, 'nor');
      }
    },
  );

  // A remote walks the results: down from the field through the titles to
  // the people and Discover, and back up.
  renderScreen('search sections by remote', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/search', seerr: true, overrides: [_discoverOverride([])]);
    await _submit(r, 'the');

    bool within(Finder row) {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null) return false;
      final rows = row.evaluate().toSet();
      var found = false;
      context.visitAncestorElements((element) {
        if (rows.contains(element)) found = true;
        return !found;
      });
      return found;
    }

    bool onPoster() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosterWidget>() != null &&
        !within(_people) &&
        !within(_discover);
    bool onField() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<SuggestionSearchBar>() != null;

    var sawPoster = false;
    for (var i = 0; i < 40 && !within(_people); i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
      sawPoster |= onPoster();
    }
    expect(sawPoster, isTrue, reason: 'down from the field walks the titles first');
    expect(within(_people), isTrue, reason: 'down past the titles reaches the people');
    await press(r, LogicalKeyboardKey.arrowRight);
    expect(within(_people), isTrue, reason: 'along the people row');
    for (var i = 0; i < 4 && !within(_discover); i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    expect(within(_discover), isTrue, reason: 'down from the people (past the studios) is Discover');
    for (var i = 0; i < 3 && !within(_people); i++) {
      await press(r, LogicalKeyboardKey.arrowUp);
    }
    expect(within(_people), isTrue, reason: 'up from Discover (past the studios) is the people');
    await press(r, LogicalKeyboardKey.arrowUp);
    expect(onPoster(), isTrue, reason: 'up from the people is the titles');
    for (var i = 0; i < 40 && !onField(); i++) {
      await press(r, LogicalKeyboardKey.arrowUp);
    }
    expect(onField(), isTrue, reason: 'and up to the field');
  });
}

/// The results for "the" while it is being typed, the field still in hand:
/// the grid, the people and Discover, and nothing over them.
void searchGridRenders() {
  renderScreen('searchgrid', sizes: const [ScreenSize.phone, ScreenSize.desktop, ScreenSize.tv], (r) async {
    await r.open('/search', seerr: true, overrides: [_discoverOverride([])]);
    if (r.size.isTv) {
      await _submit(r, 'the');
    } else {
      final panels = find.byType(LookPanel).evaluate().length;
      await r.tester.tap(find.byType(TextField).first);
      await _typeQuickly(r, 'the');
      await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
      await r.settle(rounds: 16);
      expect(find.byType(LookPanel), findsNWidgets(panels), reason: 'no drop-down panel while typing');
      expect(find.text('Series · 2019'), findsNothing, reason: 'no suggestion lines');
    }
    await r.capture('searchgrid_typing');
    expect(await r.scrollTo(_people), isTrue);
    await r.capture('searchgrid_people');
    expect(await r.scrollTo(_discover), isTrue);
    await r.capture('searchgrid_discover');
  });
}
