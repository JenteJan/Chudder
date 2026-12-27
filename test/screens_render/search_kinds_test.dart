// What a search is for: everything (the titles' grid with people, studios
// and Discover in rows under it), or one kind alone as the page's grid -
// asking the server for that kind only. And the keyboard's suggestions: the
// likeliest of what the page found, people and studios among the titles,
// following what the search is for.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/discover_search_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/suggestion_search_bar.dart';
import 'package:chudder/screens/shared/media/people_row.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/widgets/keyboard/alpha_numeric_keyboard.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';
import 'package:chudder/widgets/shared/anchored_popover.dart';

import 'harness/screen_app.dart';

final _peopleRow = find.byKey(const Key('search-people'));
final _discoverRow = find.byKey(const Key('search-discover'));
final _peopleGrid = find.byKey(const Key('search-kind-people'));
final _studiosGrid = find.byKey(const Key('search-kind-studios'));

dynamic _discoverOverride() => discoverSearchProvider.overrideWith((ref, query) async {
  if (query.trim().isEmpty) return const [];
  return [
    SeerrDashboardPosterModel(
      id: 'seerr-$query',
      type: SeerrMediaType.movie,
      tmdbId: 7,
      title: 'Requestable $query',
      overview: '',
      images: ImagesData(),
      mediaStatus: SeerrMediaStatus.unknown,
      jellyfinItemId: null,
    ),
  ];
});

/// A search the way a remote finishes one: the text, then done.
Future<void> _submit(ScreenRender r, String text) async {
  final field = r.tester.widget<TextField>(find.byType(TextField).first);
  field.controller!.text = text;
  field.onSubmitted!(text);
  await r.settle(rounds: 16);
}

Key _pageKey(ScreenRender r) => r.tester.widget<SuggestionSearchBar>(find.byType(SuggestionSearchBar)).key!;

LibrarySearchNotifier _page(ScreenRender r) => r.container.read(librarySearchProvider(_pageKey(r)).notifier);

Future<void> _searchFor(ScreenRender r, SearchKind kind) async {
  _page(r).setSearchKind(kind);
  await r.settle(rounds: 16);
}

/// The suggestions the app's keyboard would show for [query] now.
Future<List<KeyboardSuggestion>> _pills(ScreenRender r, String query) async {
  final field = r.tester.widget<OutlinedTextField>(find.byType(OutlinedTextField).first);
  List<KeyboardSuggestion>? pills;
  Future.value(field.keyboardSuggestions!(query)).then((value) => pills = value);
  for (var i = 0; i < 20 && pills == null; i++) {
    await r.settle(rounds: 2);
  }
  return pills ?? const [];
}

bool _within(Finder area) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final targets = area.evaluate().toSet();
  if (targets.contains(context)) return true;
  var found = false;
  context.visitAncestorElements((element) {
    if (targets.contains(element)) found = true;
    return !found;
  });
  return found;
}

void main() {
  // The Search tab for a title word and for a person's name: everything,
  // then people alone, then studios alone.
  renderScreen('searchkinds', sizes: const [ScreenSize.desktop, ScreenSize.tv], (r) async {
    await r.open('/search', seerr: true, overrides: [_discoverOverride()]);
    for (final (query, name) in [('the', 'the'), ('Hana', 'person')]) {
      await _submit(r, query);
      await r.capture('searchkinds_${name}_all');
      await _searchFor(r, SearchKind.people);
      expect(_peopleGrid, findsOneWidget, reason: 'people are the grid');
      expect(_peopleRow, findsNothing, reason: 'and no row of them under it');
      expect(_discoverRow, findsNothing, reason: 'nor anything else');
      expect(find.text('Hana Sato'), findsWidgets);
      await r.capture('searchkinds_${name}_people');
      await _searchFor(r, SearchKind.studios);
      expect(_studiosGrid, findsOneWidget);
      expect(find.text('Northlight Pictures'), findsOneWidget);
      await r.capture('searchkinds_${name}_studios');
      await _searchFor(r, SearchKind.all);
    }
  });

  renderScreen('search for people asks for no titles', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/search', seerr: true, overrides: [_discoverOverride()]);
    await _searchFor(r, SearchKind.people);
    final asked = <String>[];
    r.cat.responseDelay = (endpoint, args) {
      final term = args[#searchTerm] as String?;
      if (term != null && term.isNotEmpty) asked.add('$endpoint:$term');
      return null;
    };
    await r.tester.tap(find.byType(TextField).first);
    await r.tester.enterText(find.byType(TextField).first, 'the');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 16);
    expect(asked, ['personsGet:the'], reason: 'one request, for the people alone');
    expect(_peopleGrid, findsOneWidget);
    expect(r.container.read(librarySearchProvider(_pageKey(r))).posters, isEmpty);

    // The choice holds while typing on.
    await r.tester.enterText(find.byType(TextField).first, 'theo');
    await r.tester.pump(LibrarySearchNotifier.liveSearchDelay);
    await r.settle(rounds: 16);
    expect(asked, ['personsGet:the', 'personsGet:theo']);
    expect(r.container.read(librarySearchProvider(_pageKey(r))).searchKind, SearchKind.people);

    // Back to everything: the titles are asked for again.
    await _searchFor(r, SearchKind.all);
    expect(asked, contains('usersUserIdItemsGet:theo'));

    // Cleared, the search is for everything again.
    await _searchFor(r, SearchKind.people);
    await _submit(r, '');
    expect(r.container.read(librarySearchProvider(_pageKey(r))).searchKind, SearchKind.all);
  });

  renderScreen('search for: the chip offers the page own kinds', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/search', seerr: true, overrides: [_discoverOverride()]);
    final chip = find.text('Search for');
    expect(chip, findsOneWidget, reason: 'the Search tab has the chip from the start');
    await r.tester.tap(chip);
    await r.settle(rounds: 6);
    final popover = find.byType(PopoverOption);
    expect(
      [
        for (final option in r.tester.widgetList<PopoverOption>(popover))
          find
              .descendant(of: find.byWidget(option), matching: find.byType(Text))
              .evaluate()
              .map((e) => (e.widget as Text).data)
              .join(),
      ],
      ['Everything', 'Titles', 'People', 'Studios', 'Labels', 'Discover'],
    );
    await r.tester.tap(find.descendant(of: popover, matching: find.text('People')));
    await r.settle(rounds: 6);
    expect(r.container.read(librarySearchProvider(_pageKey(r))).searchKind, SearchKind.people);
    expect(find.text('People'), findsWidgets, reason: 'the chip says what the search is for');

    // A library: no studios, and people only with no kinds ticked.
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies']));
    expect(find.text('Search for'), findsNothing, reason: 'no chip in a library until something is searched');
    await _submit(r, 'the');
    expect(find.text('Search for'), findsOneWidget);
    await r.tester.tap(find.text('Search for'));
    await r.settle(rounds: 6);
    final labels = [
      for (final option in r.tester.widgetList<PopoverOption>(find.byType(PopoverOption)))
        find
            .descendant(of: find.byWidget(option), matching: find.byType(Text))
            .evaluate()
            .map((e) => (e.widget as Text).data)
            .join(),
    ];
    expect(labels, isNot(contains('Studios')), reason: 'a library has no Studios row');
    expect(labels.take(2), ['Everything', 'Titles']);
  });

  renderScreen('keyboard pills: likeliest, and following the search for', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/search', seerr: true, overrides: [_discoverOverride()]);
    await _submit(r, 'hana');
    var pills = await _pills(r, 'hana');
    expect(pills, isNotEmpty);
    expect(pills.first.text, 'Hana Sato', reason: 'a person named for what is typed beats titles that only hold it');
    expect(pills.first.value, isA<Person>());

    await _submit(r, 'the');
    pills = await _pills(r, 'the');
    expect(pills.length, 5, reason: 'as many pills as before');
    expect(
      pills.every((pill) => pill.text.toLowerCase().startsWith('the')),
      isTrue,
      reason: 'titles starting with it before titles holding it: ${pills.map((p) => p.text)}',
    );

    await _searchFor(r, SearchKind.people);
    pills = await _pills(r, 'the');
    expect(pills, isNotEmpty);
    expect(pills.every((pill) => pill.value is Person), isTrue, reason: 'searching for people, the pills are people');

    await _searchFor(r, SearchKind.studios);
    pills = await _pills(r, 'the');
    expect(pills.every((pill) => pill.value is ItemBaseModel && (pill.value as ItemBaseModel).isStudio), isTrue);

    await _searchFor(r, SearchKind.titles);
    pills = await _pills(r, 'the');
    expect(pills.every((pill) => pill.value is ItemBaseModel && !(pill.value as ItemBaseModel).isStudio), isTrue);
  });

  // The keyboard's pills on a television, typed toward a person.
  renderScreen('searchkinds_keyboard', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/search', seerr: true, overrides: [_discoverOverride()]);
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 8);
    expect(isKeyboardOpen.value, isTrue);
    for (final key in 'hana'.split('')) {
      await r.tester.tap(
        find.descendant(of: find.byType(AlphaNumericKeyboard), matching: find.text(key)).first,
        warnIfMissed: false,
      );
      await r.tester.pump(const Duration(milliseconds: 60));
    }
    await r.settle(rounds: 24);
    expect(find.text('Hana Sato'), findsWidgets);
    await r.capture('searchkinds_keyboard_person');
  });

  // A remote: from the field down to the chip, People picked, and the grid
  // of faces walked like the grid of titles.
  renderScreen('search for people by remote', sizes: const [ScreenSize.tv], (r) async {
    await r.open('/search', seerr: true, overrides: [_discoverOverride()]);
    // Enough people for a few lines of faces.
    r.cat.people.addAll([
      for (var i = 0; i < 30; i++)
        BaseItemDto(id: 'extra-$i', name: 'Theo Extra $i', type: BaseItemKind.person, serverId: 'server'),
    ]);
    await _submit(r, 'the');
    final chip = find.ancestor(of: find.text('Search for'), matching: find.byType(AnchoredPopover));
    bool onField() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<SuggestionSearchBar>() != null;
    for (var i = 0; i < 12 && !onField(); i++) {
      await press(r, LogicalKeyboardKey.arrowUp);
    }
    expect(onField(), isTrue);
    // Down to the filter row's first chip (sort), then along it.
    await press(r, LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 4 && !_within(chip); i++) {
      await press(r, LogicalKeyboardKey.arrowRight);
    }
    expect(_within(chip), isTrue, reason: 'the chip is reachable along the filter row');
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 6);
    for (
      var i = 0;
      i < 6 && !_within(find.ancestor(of: find.text('People'), matching: find.byType(PopoverOption)));
      i++
    ) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    await press(r, LogicalKeyboardKey.select);
    await r.settle(rounds: 16);
    expect(r.container.read(librarySearchProvider(_pageKey(r))).searchKind, SearchKind.people);
    expect(_peopleGrid, findsOneWidget);

    bool onFace() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PersonCard>() != null;
    for (var i = 0; i < 8 && !onFace(); i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    expect(onFace(), isTrue, reason: 'down from the chips is the grid of people');
    String? face() =>
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PersonCard>()?.person.name;
    final first = face();
    await press(r, LogicalKeyboardKey.arrowRight);
    expect(face(), isNot(first), reason: 'right moves along the grid');
    final rowTop = r.tester.getRect(find.ancestor(of: find.text(face()!), matching: find.byType(PersonCard)).first).top;
    await press(r, LogicalKeyboardKey.arrowDown);
    expect(onFace(), isTrue);
    final below = r.tester.getRect(find.ancestor(of: find.text(face()!), matching: find.byType(PersonCard)).first).top;
    expect(below, greaterThan(rowTop), reason: 'down goes to the next line of faces');
    await press(r, LogicalKeyboardKey.arrowUp);
    await press(r, LogicalKeyboardKey.arrowUp);
    expect(onFace(), isFalse, reason: 'up from the top line leaves the grid for the chips');
  });
}
