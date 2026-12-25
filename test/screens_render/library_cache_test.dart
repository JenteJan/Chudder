// A library kept whole on the device: once it has been fetched, its grid
// filters, sorts, jumps to a letter and searches its titles at once, with no
// spinner, while the server is asked the same - and the server's answer then
// replaces what was shown, things taken off the server going, the remote's
// selection staying on its poster. What the device cannot answer exactly
// goes to the server alone. The Library tab's rows come from the same store.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

import 'harness/screen_app.dart';

List<String> _gridIds() => [
  for (final element
      in find.descendant(of: find.byType(LibrarySearchScreen), matching: find.byType(PosterWidget)).evaluate())
    (element.widget as PosterWidget).poster.id,
];

bool _rowsShown() =>
    find.descendant(of: find.byType(LibraryScreen), matching: find.byType(PosterWidget)).evaluate().isNotEmpty;

bool get _spinnerShown =>
    find.byType(RefreshProgressIndicator).evaluate().isNotEmpty ||
    find.byWidgetPredicate((w) => w is LookSpinnerOverlay && w.loading).evaluate().isNotEmpty;

/// A request for every id of a library, rather than for a page of it.
bool _isListing((String, Map<Symbol, dynamic>) request) =>
    request.$1 == 'usersUserIdItemsGet' && request.$2[#enableImages] == false && request.$2[#limit] == null;

/// Frames, with the disk and the isolates given their turn between them.
Future<void> _frames(ScreenRender r, int count) async {
  for (var i = 0; i < count; i++) {
    await r.tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await r.tester.pump(const Duration(milliseconds: 16));
  }
}

ScreenRender _render(WidgetTester tester, ScreenSize size) =>
    ScreenRender(tester, look: ButtonLook.values.first, size: size);

/// A database file of its own for one test.
Future<File> _databaseFile(WidgetTester tester) async {
  final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('library_cache_')))!;
  addTearDown(() {
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      // The system's temp folder is swept.
    }
  });
  return File('${folder.path}/library_cache.sqlite');
}

/// Opens the app on the dashboard with the library cache in [file].
Future<LibraryCacheDatabase> _open(ScreenRender r, File file) async {
  final db = LibraryCacheDatabase(NativeDatabase(file));
  await r.open('/dashboard', overrides: [libraryCacheDatabaseProvider.overrideWithValue(db)]);
  return db;
}

Future<void> _close(ScreenRender r, LibraryCacheDatabase db) async {
  await r.close();
  await r.tester.runAsync(db.close);
}

LibraryCache _cache(ScreenRender r) => r.container.read(libraryCacheProvider);

LibrarySearchNotifier _page(ScreenRender r) =>
    r.container.read(librarySearchProvider(const Key('lib-movies')).notifier);

/// Opens the films' grid and waits for the whole library to be kept.
Future<void> _openFilmsKept(ScreenRender r) async {
  r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
  for (var i = 0; i < 200 && !(_cache(r).peekList('lib-movies')?.complete ?? false); i++) {
    await _frames(r, 2);
  }
  expect(_cache(r).peekList('lib-movies')?.complete, isTrue, reason: 'the films kept whole');
  await r.settle(rounds: 20);
}

/// The films the fake server has, by id, that [test] says yes to, in its
/// sort-name order.
List<String> _films(ScreenRender r, bool Function(BaseItemDto film) test) {
  final films = r.cat.all.where((item) => item.type == BaseItemKind.movie && test(item)).toList()
    ..sort((a, b) => (a.sortName ?? a.name!).toLowerCase().compareTo((b.sortName ?? b.name!).toLowerCase()));
  return [for (final film in films) film.id!];
}

void main() {
  testWidgets('a filter, a sort, a letter and a typed title answer at once, and the server confirms', (tester) async {
    final file = await _databaseFile(tester);
    final r = _render(tester, ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      await _openFilmsKept(r);
      final page = _page(r);
      expect(page.answersLocally, isTrue);

      // From here every request takes five seconds.
      r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
      final dramas = _films(r, (film) => film.genres?.contains('Drama') ?? false);

      page.toggleGenre('Drama');
      await _frames(r, 3);
      expect(_gridIds(), dramas, reason: 'the dramas, before the server answered');
      expect(_spinnerShown, isFalse, reason: 'no spinner over them');

      page.setSortBy(SortingOptions.dateAdded);
      page.setSortOrder(SortingOrder.descending);
      await _frames(r, 3);
      final newest = [...dramas]..sort((a, b) => r.cat.get(b).dateCreated!.compareTo(r.cat.get(a).dateCreated!));
      expect(_gridIds(), newest, reason: 'newest first at once');

      page.setSortBy(SortingOptions.sortName);
      page.setSortOrder(SortingOrder.ascending);
      page.toggleGenre('Drama');
      page.setNameStartsWith('T');
      await _frames(r, 3);
      expect(_gridIds(), _films(r, (film) => film.name!.startsWith('T')), reason: 'the letter at once');
      expect(_spinnerShown, isFalse);

      page.setNameStartsWith(null);
      await _frames(r, 3);
      page.searchAsTyped('lant');
      await _frames(r, 3);
      expect(_gridIds(), ['movie-0'], reason: 'the title as it is typed');

      // The server's answer comes, and changes nothing that was right.
      await r.settle(rounds: 80);
      expect(_gridIds(), ['movie-0']);
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('the server\'s answer replaces the kept one: what was taken off it goes', (tester) async {
    final file = await _databaseFile(tester);
    var r = _render(tester, ScreenSize.desktop);
    var db = await _open(r, file);
    try {
      await _openFilmsKept(r);
    } finally {
      await _close(r, db);
    }

    r = _render(tester, ScreenSize.desktop);
    db = await _open(r, file);
    try {
      // Taken off the server since the last session.
      r.cat.byId.remove('movie-3');
      r.cat.responseDelay = (_, _) => const Duration(seconds: 3);
      r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
      await _frames(r, 20);
      expect(_gridIds(), contains('movie-0'), reason: 'the kept films, before the server answered');
      expect(_gridIds(), contains('movie-3'), reason: 'as they were kept');
      expect(_spinnerShown, isFalse, reason: 'no spinner over them');

      await r.settle(rounds: 60);
      expect(_gridIds(), isNot(contains('movie-3')), reason: 'the answer won: what is gone went');
      // The count differed, so the library is listed again behind it.
      for (var i = 0; i < 100 && _cache(r).peekList('lib-movies')?['movie-3'] != null; i++) {
        await _frames(r, 4);
      }
      expect(_cache(r).peekList('lib-movies')?['movie-3'], isNull, reason: 'and went from the device');
      expect(_gridIds(), contains('movie-0'));
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('a library the server folds into its collections answers folded, at once', (tester) async {
    final file = await _databaseFile(tester);
    var r = _render(tester, ScreenSize.desktop);
    r.cat.foldsCollections = true;
    var db = await _open(r, file);
    try {
      await _openFilmsKept(r);
      for (var i = 0; i < 100 && _cache(r).peekList('lib-movies')?.foldedEntries == null; i++) {
        await _frames(r, 2);
      }
      expect(_cache(r).peekList('lib-movies')!.folds, isTrue);
    } finally {
      await _close(r, db);
    }

    // Another session, and a server that takes its time.
    r = _render(tester, ScreenSize.desktop);
    r.cat.foldsCollections = true;
    db = await _open(r, file);
    try {
      final behind = r.cat.collectionMembers;
      final shown = _films(r, (film) => !behind.contains(film.id));
      // The genres to pick from come at once, the films late.
      r.cat.responseDelay = (name, _) => name.toLowerCase().contains('itemsget') ? const Duration(seconds: 5) : null;
      r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
      await _frames(r, 20);
      expect(_spinnerShown, isFalse);
      expect(_gridIds().toSet(), {...shown, 'boxset-0'}, reason: 'the collection in place of its films');
      final page = _page(r);
      expect(page.answersLocally, isTrue);
      expect(page.letterCounts(const ['L', 'T']), {
        'L': 0,
        'T': _films(r, (film) => shown.contains(film.id) && film.name!.startsWith('T')).length + 1,
      });

      page.setNameStartsWith('T');
      await _frames(r, 3);
      expect(_gridIds(), contains('boxset-0'), reason: 'by the collection\'s own name');
      expect(_gridIds(), isNot(contains('movie-0')), reason: 'a film in it is behind it');

      // A genre stops the server folding: the films themselves.
      page.setNameStartsWith(null);
      page.toggleGenre('Drama');
      await _frames(r, 3);
      expect(_gridIds(), _films(r, (film) => film.genres!.contains('Drama')));
      page.toggleGenre('Drama');

      // And the server agrees with all of it.
      final before = [..._gridIds()];
      await _frames(r, 3);
      final local = [..._gridIds()];
      expect(local, isNot(before));
      await r.settle(rounds: 80);
      expect(_gridIds().toSet(), local.toSet());
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('a server that fails a sync is not asked again without a pause', (tester) async {
    final file = await _databaseFile(tester);
    final r = _render(tester, ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      await _openFilmsKept(r);
      final view = _page(r).state.views.keys.firstWhere((view) => view.id == 'lib-movies');
      r.cat.fails = (_, args) => args[#enableImages] == false;
      r.cat.requests.clear();
      _cache(r).opened(view, differs: true);
      await _frames(r, 60);
      expect(r.cat.requests.where(_isListing), hasLength(1));

      // It is listed after all once the server is back and the page opened.
      r.cat.fails = null;
      r.cat.requests.clear();
      _cache(r).opened(view);
      await _frames(r, 60);
      expect(r.cat.requests.where(_isListing), hasLength(1), reason: 'what differed is still to be found');
    } finally {
      await _close(r, db);
    }
  });

  testWidgets('a film marked while the library is listed keeps its mark', (tester) async {
    final file = await _databaseFile(tester);
    final r = _render(tester, ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      await _openFilmsKept(r);
      final film = r.cat.get('movie-1');
      final marked = !(film.userData?.isFavorite ?? false);
      final view = _page(r).state.views.keys.firstWhere((view) => view.id == 'lib-movies');
      // The listing is answered from before the mark, and arrives after it.
      r.cat.requests.clear();
      r.cat.responseDelay = (name, args) => _isListing((name, args)) ? const Duration(seconds: 2) : null;
      _cache(r).opened(view, differs: true);
      for (var i = 0; i < 100 && !r.cat.requests.any(_isListing); i++) {
        await _frames(r, 1);
      }
      expect(r.cat.requests.where(_isListing), hasLength(1), reason: 'asked for, and on its way');
      r.cat.save(film.copyWith(userData: UserItemDataDto(isFavorite: marked)));
      r.container.read(userDataUpdatesProvider.notifier).note('movie-1', UserData(isFavourite: marked));
      await _frames(r, 2);
      expect(_cache(r).peekList('lib-movies')!['movie-1']!.userData.favourite, marked);
      await r.settle(rounds: 60);
      await _frames(r, 20);
      expect(_cache(r).peekList('lib-movies')!['movie-1']!.userData.favourite, marked, reason: 'in memory');
      final stored = await tester.runAsync(() async {
        await _cache(r).idle;
        return db.customSelect("SELECT data FROM library_item WHERE id = 'movie-1' AND member = 1").getSingle();
      });
      final fields = jsonDecode(stored!.read<String>('data')) as Map;
      expect((fields['u'] as Map?)?['f'] == 1, marked, reason: 'on disk');
    } finally {
      await _close(r, db);
    }
  });

  // Jellyfin 12 sends no word of a mark back, so the app has to tell itself.
  testWidgets('a mark made in the app is in the kept library and on the grid at once', (tester) async {
    final file = await _databaseFile(tester);
    final r = _render(tester, ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      await _openFilmsKept(r);
      final user = r.container.read(userProvider.notifier);
      bool kept() => _cache(r).peekList('lib-movies')!['movie-1']!.userData.favourite;
      bool shown() => _page(r).state.posters.firstWhere((poster) => poster.id == 'movie-1').userData.isFavourite;
      final before = kept();
      for (final favourite in [!before, before]) {
        // Nothing the server lists from here on: only the mark's own answer.
        r.cat.requests.clear();
        user.setAsFavorite(favourite, 'movie-1').ignore();
        await _frames(r, 10);
        expect(r.cat.requests.where(_isListing), isEmpty);
        expect(kept(), favourite, reason: 'in the kept library');
        expect(shown(), favourite, reason: 'on the grid');
      }
      user.markAsPlayed(true, 'movie-1').ignore();
      await _frames(r, 10);
      expect(_cache(r).peekList('lib-movies')!['movie-1']!.userData.played, isTrue);
    } finally {
      await _close(r, db);
    }
  });

  testWidgets('an answer that keeps differing lists the library again once, not each time', (tester) async {
    final file = await _databaseFile(tester);
    final r = _render(tester, ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      await _openFilmsKept(r);
      final view = _page(r).state.views.keys.firstWhere((view) => view.id == 'lib-movies');
      r.cat.requests.clear();
      for (var i = 0; i < 4; i++) {
        _cache(r).opened(view, differs: true);
        await r.settle(rounds: 10);
        await _frames(r, 20);
      }
      expect(r.cat.requests.where(_isListing), hasLength(1));
    } finally {
      await _close(r, db);
    }
  });

  testWidgets('a later visit asks only for what changed', (tester) async {
    final file = await _databaseFile(tester);
    var r = _render(tester, ScreenSize.desktop);
    var db = await _open(r, file);
    try {
      await _openFilmsKept(r);
    } finally {
      await _close(r, db);
    }

    // The next sync is due: as if the last were long ago.
    await tester.runAsync(() async {
      final back = LibraryCacheDatabase(NativeDatabase(file));
      await back.customStatement('UPDATE library SET synced = synced - 3600000');
      await back.close();
    });

    r = _render(tester, ScreenSize.desktop);
    db = await _open(r, file);
    try {
      r.cat.save(r.cat.get('movie-5').copyWith(name: 'Renamed On The Server', sortName: 'Renamed On The Server'));
      r.cat.requests.clear();
      r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
      for (var i = 0; i < 100 && _cache(r).peekList('lib-movies')?['movie-5']?.name != 'Renamed On The Server'; i++) {
        await _frames(r, 2);
      }
      expect(_cache(r).peekList('lib-movies')?['movie-5']?.name, 'Renamed On The Server');
      final syncs = [
        for (final (name, args) in r.cat.requests)
          if (name == 'usersUserIdItemsGet' && args[#collapseBoxSetItems] == false && args[#fields] != null) args,
      ];
      final deltas = syncs.where((args) => args[#minDateLastSaved] != null).toList();
      expect(deltas, isNotEmpty, reason: 'asked for what changed');
      expect(
        syncs.where((args) => args[#minDateLastSaved] == null && (args[#fields] as List).isNotEmpty),
        isEmpty,
        reason: 'and not for the whole library again',
      );
    } finally {
      await _close(r, db);
    }
  });

  testWidgets('a shuffle is dealt from the kept library, and nothing lists the library for it', (tester) async {
    final file = await _databaseFile(tester);
    final r = _render(tester, ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      await _openFilmsKept(r);
      final page = _page(r);
      final films = _films(r, (_) => true);
      r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
      final asked = r.cat.requests.length;

      page.setSortBy(SortingOptions.random);
      // The pull indicator is on its way down first: under a second.
      await _frames(r, 50);
      final dealt = _gridIds();
      expect(films, containsAll(dealt));
      expect(dealt, isNot(films.take(dealt.length)), reason: 'shuffled before the server answered');
      expect(dealt.toSet(), hasLength(dealt.length));

      await r.settle(rounds: 80);
      expect(_gridIds(), dealt, reason: 'the server\'s titles in the same places');
      expect(r.cat.requests.skip(asked).where(_isListing), isEmpty);
    } finally {
      await _close(r, db);
    }
  });

  testWidgets('what the device cannot answer exactly goes to the server alone', (tester) async {
    final file = await _databaseFile(tester);
    final r = _render(tester, ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      await _openFilmsKept(r);
      final page = _page(r);
      r.cat.responseDelay = (_, _) => const Duration(seconds: 3);

      // Language filters and a shuffle are not kept; nor a folder's own
      // children.
      for (final (label, change, undo) in [
        ('random', () => page.setSortBy(SortingOptions.random), () => page.setSortBy(SortingOptions.sortName)),
        ('one level only', page.toggleRecursive, page.toggleRecursive),
      ]) {
        change();
        expect(page.answersLocally, isFalse, reason: label);
        await r.settle(rounds: 60);
        undo();
        await r.settle(rounds: 60);
      }
      // People and other search kinds have their own grid.
      expect(page.answersLocally, isTrue);
    } finally {
      await _close(r, db);
    }
  });

  testWidgets('the remote stays on its poster when the server\'s page moves it', (tester) async {
    final file = await _databaseFile(tester);
    var r = _render(tester, ScreenSize.tv);
    var db = await _open(r, file);
    try {
      await _openFilmsKept(r);
    } finally {
      await _close(r, db);
    }

    r = _render(tester, ScreenSize.tv);
    db = await _open(r, file);
    try {
      // Since the last session a film was added that sorts first: every
      // poster after it moves one along.
      r.cat.byId['movie-new'] = r.cat.get('movie-0').copyWith(id: 'movie-new', name: 'Aaa New', sortName: 'Aaa New');
      r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
      r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
      await _frames(r, 20);
      final ids = _gridIds();
      expect(ids, isNotEmpty, reason: 'the kept films');
      expect(ids, isNot(contains('movie-new')));

      final target = ids[2];
      final card = find.byWidgetPredicate((w) => w is PosterWidget && w.poster.id == target);
      final button = find.descendant(of: card, matching: find.byType(FocusButton));
      Focus.of(
        tester.element(find.descendant(of: button, matching: find.byWidgetPredicate((_) => true)).last),
      ).requestFocus();
      await _frames(r, 4);
      String? focused() =>
          FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosterWidget>()?.poster.id;
      expect(focused(), target);

      await r.settle(rounds: 60);
      expect(_gridIds(), contains('movie-new'), reason: 'the server\'s page is in');
      expect(focused(), target, reason: 'the selection went with its poster');
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('the Library tab opens on its kept rows, without a spinner', (tester) async {
    final file = await _databaseFile(tester);
    var r = _render(tester, ScreenSize.desktop);
    var db = await _open(r, file);
    try {
      r.router.navigatePath('/libraries').ignore();
      await r.settle(rounds: 60);
      // Written a moment after the last fresh answer.
      for (var i = 0; i < 100 && _cache(r).peekRows('lib-movies') == null; i++) {
        await _frames(r, 4);
      }
      expect(_cache(r).peekRows('lib-movies'), isNotNull, reason: 'the rows kept');
    } finally {
      await _close(r, db);
    }

    r = _render(tester, ScreenSize.desktop);
    db = await _open(r, file);
    try {
      r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
      r.router.navigatePath('/libraries').ignore();
      await _frames(r, 20);
      expect(_rowsShown(), isTrue, reason: 'the kept rows, before the server answered');
      expect(_spinnerShown, isFalse);
      await r.settle(rounds: 120);
      expect(_rowsShown(), isTrue, reason: 'and the server\'s after them');
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });
}
