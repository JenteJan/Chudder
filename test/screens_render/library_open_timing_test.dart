// How long a library's grid takes to show the right posters against the fake
// server, with answers as slow as a real server's over the internet: opening
// the Library tab and the grid, opening them again in the next session, and
// a filter, a sort, a letter and a typed title - without the library kept on
// the device, and with it. Prints the numbers (on the test's clock: what the
// server's answers cost); asserts only that what is kept comes before the
// server.

import 'dart:io';

import 'package:flutter/material.dart';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

/// Per request: the libraries quickly, a page of items slower.
Duration? _serverDelay(String endpoint, Map<Symbol, dynamic> _) => switch (endpoint) {
  'usersUserIdViewsGet' || 'userViewsGet' => const Duration(milliseconds: 80),
  'itemsGet' || 'usersUserIdItemsGet' => const Duration(milliseconds: 300),
  _ => const Duration(milliseconds: 150),
};

/// Frames of 16 ms until [shown], as test-clock milliseconds. The disk and
/// the isolates have their turn between frames, off the test's clock.
Future<int?> _msUntil(WidgetTester tester, bool Function() shown, {int limit = 400}) async {
  for (var frame = 0; frame < limit; frame++) {
    if (shown()) return frame * 16;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  return null;
}

List<String> _ids(Type page) => [
  for (final element in find.descendant(of: find.byType(page), matching: find.byType(PosterWidget)).evaluate())
    (element.widget as PosterWidget).poster.id,
];

typedef _Times = ({int? rows, int? grid, int? filter, int? sort, int? letter, int? title});

/// One session: the Library tab, the films' grid, then a genre, a sort, a
/// letter and a typed title, each timed until the grid shows its answer.
Future<_Times> _session(WidgetTester tester, {File? kept}) async {
  final r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
  final db = kept == null ? null : LibraryCacheDatabase(NativeDatabase(kept));
  try {
    await r.open('/dashboard', overrides: [if (db != null) libraryCacheDatabaseProvider.overrideWithValue(db)]);
    r.cat.responseDelay = _serverDelay;

    r.router.navigatePath('/libraries').ignore();
    final rows = await _msUntil(tester, () => _ids(LibraryScreen).isNotEmpty);
    await r.settle(rounds: 30);

    r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
    final grid = await _msUntil(tester, () => _ids(LibrarySearchScreen).isNotEmpty);
    await r.settle(rounds: 40);
    // The whole library fetched behind the first page.
    final cache = r.container.read(libraryCacheProvider);
    for (var i = 0; db != null && i < 200 && !(cache.peekList('lib-movies')?.complete ?? false); i++) {
      await r.settle(rounds: 2);
    }

    final page = r.container.read(librarySearchProvider(const Key('lib-movies')).notifier);
    Future<int?> until(void Function() change, bool Function(List<String> ids) done) async {
      change();
      final ms = await _msUntil(tester, () => done(_ids(LibrarySearchScreen)));
      await r.settle(rounds: 30);
      return ms;
    }

    final filter = await until(() => page.toggleGenre('Western'), (ids) => ids.length == 1 && ids.single == 'movie-4');
    page.toggleGenre('Western');
    await r.settle(rounds: 30);
    final sort = await until(() {
      page.setSortBy(SortingOptions.dateAdded);
      page.setSortOrder(SortingOrder.descending);
    }, (ids) => ids.isNotEmpty && ids.first == 'movie-0');
    final letter = await until(
      () => page.setNameStartsWith('P'),
      (ids) => ids.isNotEmpty && ids.every((id) => r.cat.get(id).name!.startsWith('P')),
    );
    page.setNameStartsWith(null);
    await r.settle(rounds: 30);
    final title = await until(() => page.searchAsTyped('orch'), (ids) => ids.length == 1 && ids.single == 'movie-4');
    return (rows: rows, grid: grid, filter: filter, sort: sort, letter: letter, title: title);
  } finally {
    await r.close();
    if (db != null) await tester.runAsync(db.close);
  }
}

String _line(_Times t) =>
    'tab rows ${t.rows} ms, grid ${t.grid} ms, genre ${t.filter} ms, sort ${t.sort} ms, '
    'letter ${t.letter} ms, typed title ${t.title} ms';

void main() {
  testWidgets('time to the right posters: opening, a filter, a sort, a letter, a typed title', (tester) async {
    final none = await _session(tester);

    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('library_timing_')))!;
    addTearDown(() {
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        // The system's temp folder is swept.
      }
    });
    final file = File('${folder.path}/library_cache.sqlite');
    final first = await _session(tester, kept: file);
    final next = await _session(tester, kept: file);

    // ignore: avoid_print
    print('library timing, nothing kept: ${_line(none)}');
    // ignore: avoid_print
    print('library timing, first visit kept: ${_line(first)}');
    // ignore: avoid_print
    print('library timing, next session: ${_line(next)}');
    for (final times in [none, first, next]) {
      expect([times.rows, times.grid, times.filter, times.sort, times.letter, times.title], everyElement(isNotNull));
    }
    expect(next.rows!, lessThan(none.rows!), reason: 'the rows before the server answers');
    expect(next.grid!, lessThan(none.grid!), reason: 'the grid before the server answers');
    expect(next.filter!, lessThan(none.filter!), reason: 'the genre before the server answers');
    expect(next.sort!, lessThan(none.sort!));
    expect(next.letter!, lessThan(none.letter!));
    expect(next.title!, lessThan(none.title!));
  });
}
