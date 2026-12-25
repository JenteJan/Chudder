// The Library tab's own page: the library cards, then one row of buttons -
// "Search Movies...", "Show full library", and the admin's "Scan library" and
// "Local files" - then the library's rows. The Recommended / Favorites /
// Genres toggles that sat in that row are gone: the page always shows all of
// it, and the grid's own Favorites and Genres chips narrow the whole library.
//
// "Show full library" opens the library's grid the way the search pill does,
// in place over the tab's page, but to look through rather than to type: the
// field is left alone. Back is the tab's page, on the same library.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/library_screen_provider.dart' show libraryScreenProvider;
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/library_search/widgets/suggestion_search_bar.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/widgets/shared/button_group.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import '../dpad/dpad_walk.dart' show focusNodeIn;
import 'harness/screen_app.dart';

final _fullLibrary = find.text('Show full library');
final _fullLibraryButton = find.ancestor(of: _fullLibrary, matching: find.byType(LookButton)).first;

/// The buttons under the library cards.
Finder get _buttonRow => find.ancestor(of: _fullLibrary, matching: find.byType(ListView)).first;

Finder _grid(String library) =>
    find.byWidgetPredicate((widget) => widget is LibrarySearchScreen && (widget.parentId?.contains(library) ?? false));

List<String?> _libraryStack(ScreenRender r) => r.router
    .innerRouterOf<TabsRouter>(HomeRoute.name)!
    .stackRouterOfIndex(HomeTabs.library.index)!
    .stack
    .map((page) => page.name)
    .toList();

BuildContext? get _focused => FocusManager.instance.primaryFocus?.context;

/// Picks [library]'s card on the tab's page, as a tap does.
Future<void> _pick(ScreenRender r, String library) async {
  final card = find.descendant(of: find.byType(LibraryRow), matching: find.byKey(Key(library)));
  await r.tester.tap(card);
  await r.settle();
  expect(r.container.read(libraryScreenProvider).selectedViewModel?.id, library);
}

/// The genre whose row holds the selection.
String? get _focusedGenre {
  String? genre;
  _focused?.visitAncestorElements((element) {
    if (element.widget.key case ValueKey<String>(:final value) when value.startsWith('lib-genre-')) {
      genre = value.substring('lib-genre-'.length);
    }
    return genre == null;
  });
  return genre;
}

void main() {
  // The genre rows come six at a time, the next as the page nears its end:
  // the remote going down reaches every one of them, in order, over a server
  // that takes its time.
  renderScreen('library tab genres', sizes: const [ScreenSize.tv], (r) async {
    r.cat.responseDelay = (endpoint, _) => endpoint == 'itemsGet' ? const Duration(milliseconds: 200) : null;
    await r.open('/libraries');
    await r.settle(rounds: 40);
    expect(r.container.read(libraryScreenProvider).genres, hasLength(6), reason: 'every genre was asked for at once');

    focusNodeIn(_fullLibraryButton).requestFocus();
    await r.tester.pump();
    final walked = <String>[];
    for (var press = 0; press < 40; press++) {
      await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 0; i < 3; i++) {
        await r.tester.pump(const Duration(milliseconds: 100));
      }
      final genre = _focusedGenre;
      if (genre != null && walked.lastOrNull != genre) walked.add(genre);
    }
    final genres = {for (final item in r.cat.all) ...?item.genres}.toList()..sort();
    expect(genres.length, greaterThan(12));
    expect(walked, genres);
  });

  renderScreen('library tab page', sizes: const [ScreenSize.phone, ScreenSize.desktop, ScreenSize.tv], (r) async {
    await r.open('/libraries');
    expect(find.byType(LibraryScreen), findsOneWidget);
    // The toggles are gone, with nothing left in their place.
    expect(find.byType(ExpressiveButtonGroup), findsNothing);
    expect(find.text('Recommended'), findsNothing);
    // The row: search, the whole library, then the rest.
    expect(find.text('Search Movies...'), findsOneWidget);
    expect(_fullLibrary, findsOneWidget);
    // A phone's row scrolls sideways, and builds only what is on screen.
    if (r.size != ScreenSize.phone) {
      expect(find.descendant(of: _buttonRow, matching: find.text('Scan library')), findsOneWidget);
      expect(find.descendant(of: _buttonRow, matching: find.text('Local files')), findsOneWidget);
      final x = [
        for (final label in ['Search Movies...', 'Show full library', 'Scan library', 'Local files'])
          r.tester.getCenter(find.text(label)).dx,
      ];
      expect(x, orderedEquals([...x]..sort()), reason: 'in that order');
    }
    await r.capture('libtab');

    // Opened from the button: the grid, the field left alone.
    // Into view along a phone's row, and kept clear of the page's top bar.
    Scrollable.ensureVisible(r.tester.element(_fullLibraryButton), alignment: 0.5).ignore();
    await r.settle();
    await r.tester.tap(_fullLibraryButton);
    await r.settle();
    expect(_grid('lib-movies'), findsOneWidget);
    expect(
      _focused?.findAncestorWidgetOfExactType<SuggestionSearchBar>(),
      isNull,
      reason: 'the search field does not have the selection',
    );
    await r.capture('libtab_full');
  });

  renderScreen('show full library', sizes: const [ScreenSize.desktop, ScreenSize.tv], (r) async {
    await r.open('/libraries');
    await _pick(r, 'lib-shows');

    if (r.size.isTv) {
      // OK on the button, as a remote presses it.
      focusNodeIn(_fullLibraryButton).requestFocus();
      await r.settle(rounds: 2);
      await press(r, LogicalKeyboardKey.select);
    } else {
      await r.tester.tap(_fullLibraryButton);
    }
    await r.settle();

    expect(_libraryStack(r), [LibraryRoute.name, LibrarySearchRoute.name], reason: 'in place on the Library tab');
    final grid = _grid('lib-shows');
    expect(grid, findsOneWidget, reason: "the picked library's grid");
    expect(r.tester.widget<LibrarySearchScreen>(grid).focusSearch, isFalse);
    expect(
      _focused?.findAncestorWidgetOfExactType<SuggestionSearchBar>(),
      isNull,
      reason: 'the search field does not have the selection',
    );
    expect(_focused?.findAncestorWidgetOfExactType<EditableText>(), isNull, reason: 'no caret in the field');
    if (r.size.isTv) {
      expect(
        _focused?.findAncestorWidgetOfExactType<PosterWidget>(),
        isNotNull,
        reason: 'a remote lands on the grid, as a library from the side bar does',
      );
    }

    // Back: the tab's page, on the same library.
    await r.tester.binding.handlePopRoute();
    await r.settle();
    expect(_libraryStack(r), [LibraryRoute.name]);
    expect(find.byType(LibraryScreen, skipOffstage: true), findsOneWidget);
    expect(r.container.read(libraryScreenProvider).selectedViewModel?.id, 'lib-shows');
    expect(r.tester.widget<LibraryRow>(find.byType(LibraryRow)).selectedView?.id, 'lib-shows');
    expect(find.text('Search Shows...'), findsOneWidget);
  });
}
