// The Library tab's rows from a library kept whole on the device: Latest,
// the favourites, Continue for films and the genre rows are there at once,
// before the server answers, and the server's answer then replaces the ones
// it answers for, the remote's selection staying on its poster; the rows
// only the device makes - what was played last, what is rated highly and not
// watched yet - come with them, in the order they were played. A library not
// kept whole has the server's rows, as before. Home's genre rows come from
// the same store, and a film's More like this is guessed from it until the
// server's list is in.

import 'dart:io';

import 'package:flutter/material.dart';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/items/movies_details_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_screen_provider.dart' show libraryScreenProvider, LibraryScreenModel;
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

import 'harness/screen_app.dart';

Future<void> _frames(ScreenRender r, int count) async {
  for (var i = 0; i < count; i++) {
    await r.tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await r.tester.pump(const Duration(milliseconds: 16));
  }
}

Future<File> _databaseFile(WidgetTester tester) async {
  final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('library_store_rows_')))!;
  addTearDown(() {
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      // The system's temp folder is swept.
    }
  });
  return File('${folder.path}/library_cache.sqlite');
}

Future<LibraryCacheDatabase> _open(ScreenRender r, File file) async {
  final db = LibraryCacheDatabase(NativeDatabase(file));
  await r.open('/dashboard', overrides: [libraryCacheDatabaseProvider.overrideWithValue(db)]);
  return db;
}

Future<void> _close(ScreenRender r, LibraryCacheDatabase db) async {
  await r.close();
  await r.tester.runAsync(db.close);
}

/// A session that keeps the films whole, through their grid.
Future<void> _keepFilms(WidgetTester tester, File file, {ScreenSize size = ScreenSize.desktop}) async {
  final r = ScreenRender(tester, look: ButtonLook.values.first, size: size);
  final db = await _open(r, file);
  try {
    r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
    final cache = r.container.read(libraryCacheProvider);
    for (var i = 0; i < 200 && !(cache.peekList('lib-movies')?.complete ?? false); i++) {
      await _frames(r, 2);
    }
    expect(cache.peekList('lib-movies')?.complete, isTrue, reason: 'the films kept whole');
    await r.settle(rounds: 10);
  } finally {
    await _close(r, db);
  }
}

LibraryScreenModel _rows(ScreenRender r) => r.container.read(libraryScreenProvider);

List<String> _ids(Iterable<dynamic> items) => [for (final item in items) item.id as String];

List<String>? _row(List<RecommendedModel> rows, bool Function(RecommendedModel row) which) {
  for (final row in rows) {
    if (which(row)) return _ids(row.posters);
  }
  return null;
}

bool get _spinnerShown =>
    find.byType(RefreshProgressIndicator).evaluate().isNotEmpty ||
    find.byWidgetPredicate((w) => w is LookSpinnerOverlay && w.loading).evaluate().isNotEmpty;

/// The films of the fake server that [test] says yes to, in [order].
List<String> _films(
  ScreenRender r,
  bool Function(BaseItemDto film) test,
  int Function(BaseItemDto a, BaseItemDto b) order,
) => _ids(r.cat.all.where((item) => item.type == BaseItemKind.movie && test(item)).toList()..sort(order));

void main() {
  testWidgets('the rows are there before the server answers, and its answer replaces them', (tester) async {
    final file = await _databaseFile(tester);
    await _keepFilms(tester, file);

    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      // Taken off the favourites on the server since the films were kept.
      final film = r.cat.get('movie-1');
      r.cat.byId['movie-1'] = film.copyWith(userData: film.userData!.copyWith(isFavorite: false));
      r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
      r.cat.requests.clear();

      r.router.navigatePath('/libraries').ignore();
      await _frames(r, 20);
      final first = _rows(r);
      expect(first.selectedViewModel?.id, 'lib-movies');
      expect(_spinnerShown, isFalse, reason: 'no spinner over them');

      final newest = _films(r, (_) => true, (a, b) => b.dateCreated!.compareTo(a.dateCreated!));
      expect(
        _row(first.recommendations, (row) => row.name is Latest),
        newest.take(24).toList(),
        reason: 'Latest at once',
      );
      expect(_ids(first.favourites), contains('movie-1'), reason: 'the favourites as kept');
      expect(
        _row(first.recommendations, (row) => row.name is Continue),
        _films(
          r,
          (film) => (film.userData?.playbackPositionTicks ?? 0) > 0 && film.userData?.played != true,
          (a, b) => b.userData!.lastPlayedDate!.compareTo(a.userData!.lastPlayedDate!),
        ),
        reason: 'films part-way through, the latest first',
      );
      expect(
        _row(first.storeRows, (row) => row.name is RecentlyPlayed),
        _films(
          r,
          (film) => film.userData?.lastPlayedDate != null,
          (a, b) => b.userData!.lastPlayedDate!.compareTo(a.userData!.lastPlayedDate!),
        ),
        reason: 'what was played last, the latest first',
      );
      expect(first.genres, isNotEmpty, reason: 'the genre rows, dealt on the device');
      expect(
        [
          for (final (name, args) in r.cat.requests)
            if (name == 'genresGet') args,
        ],
        isEmpty,
        reason: 'and no request per genre',
      );

      await r.settle(rounds: 100);
      final answered = _rows(r);
      expect(_ids(answered.favourites), isNot(contains('movie-1')), reason: 'the server\'s favourites replaced them');
      expect(answered.storeRows, isNotEmpty, reason: 'the device\'s own rows stay');
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('Home\'s genre rows come from a library kept whole, without a request per genre', (tester) async {
    final file = await _databaseFile(tester);
    await _keepFilms(tester, file);

    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      await r.settle(rounds: 40);
      final genres = r.container.read(dashboardProvider).genres;
      expect(genres, isNotEmpty, reason: 'the genre rows');
      expect(
        [
          for (final (name, args) in r.cat.requests)
            if (name == 'genresGet' && args[#parentId] == 'lib-movies') args,
        ],
        isEmpty,
        reason: 'none asked for the films',
      );
      final films = {
        for (final film in r.cat.all)
          if (film.type == BaseItemKind.movie) film.id,
      };
      // The films' rows first, made of films; the shows, not kept, the server's.
      expect(genres.first.posters.every((poster) => films.contains(poster.id)), isTrue);
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('More like this is guessed from the kept library, and the server\'s list replaces it', (tester) async {
    final file = await _databaseFile(tester);
    await _keepFilms(tester, file);

    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      // The library read into memory, as the Library tab or Home has it.
      r.router.navigatePath('/libraries').ignore();
      await r.settle(rounds: 40);
      r.cat.responseDelay = (endpoint, _) => endpoint == 'itemsItemIdSimilarGet' ? const Duration(seconds: 5) : null;

      r.router.push(DetailsRoute(id: 'movie-1')).ignore();
      await _frames(r, 20);
      final guess = _ids(r.container.read(movieDetailsProvider('movie-1'))?.related ?? const []);
      expect(guess, isNotEmpty, reason: 'the device\'s guess before the server answered');
      expect(guess, isNot(contains('movie-1')));

      await r.settle(rounds: 70);
      final server = _ids(r.container.read(movieDetailsProvider('movie-1'))?.related ?? const []);
      final expected = _ids(
        r.cat.all.where((item) => item.type == BaseItemKind.movie && item.id != 'movie-1').take(50),
      );
      expect(server, expected, reason: 'the server\'s list replaced it');
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('a library not kept whole has the server\'s rows, as before', (tester) async {
    final file = await _databaseFile(tester);
    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    final db = await _open(r, file);
    try {
      r.router.navigatePath('/libraries').ignore();
      await r.settle(rounds: 60);
      final rows = _rows(r);
      expect(rows.storeRows, isEmpty, reason: 'nothing the device makes');
      expect(rows.genres, isNotEmpty, reason: 'the server\'s genre rows');
      expect([for (final (name, _) in r.cat.requests) name], contains('genresGet'));
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('the remote stays on its poster when the server\'s rows replace the kept ones', (tester) async {
    final file = await _databaseFile(tester);
    await _keepFilms(tester, file, size: ScreenSize.tv);

    final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.tv);
    final db = await _open(r, file);
    try {
      // A film added since: every poster of the server's Latest moves one on.
      r.cat.byId['movie-new'] = r.cat.get('movie-3').copyWith(id: 'movie-new', dateCreated: DateTime(2026, 12, 1));
      r.cat.responseDelay = (_, _) => const Duration(seconds: 4);
      r.router.navigatePath('/libraries').ignore();
      await _frames(r, 20);
      final latest = _row(_rows(r).recommendations, (row) => row.name is Latest)!;
      expect(latest, isNot(contains('movie-new')), reason: 'the kept Latest');

      final target = latest[1];
      final card = find.byWidgetPredicate((w) => w is PosterWidget && w.poster.id == target).first;
      final button = find.descendant(of: card, matching: find.byType(FocusButton));
      Focus.of(
        tester.element(find.descendant(of: button, matching: find.byWidgetPredicate((_) => true)).last),
      ).requestFocus();
      await _frames(r, 4);
      String? focused() =>
          FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosterWidget>()?.poster.id;
      expect(focused(), target);

      await r.settle(rounds: 80);
      expect(
        _row(_rows(r).recommendations, (row) => row.name is Latest),
        contains('movie-new'),
        reason: 'the server\'s',
      );
      expect(focused(), target, reason: 'the selection went with its poster');
    } finally {
      await _close(r, db);
    }
    expect(r.problems, isEmpty);
  });
}
