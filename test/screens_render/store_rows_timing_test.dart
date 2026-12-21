// How long the rows take to show their first posters against the fake server
// with answers as slow as a real server's over the internet, once the
// libraries are kept on the device: Home's rows, the Library tab's rows (the
// first visit to the tab, and the next session's), and a film's More like
// this. Prints the numbers on the test's clock; asserts only that each was
// shown.

import 'dart:io';

import 'package:flutter/material.dart';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/items/movies_details_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/providers/library_screen_provider.dart' show libraryScreenProvider;
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

/// Per request, as a server across the internet answers.
Duration? _serverDelay(String endpoint, Map<Symbol, dynamic> _) => switch (endpoint) {
  'usersUserIdViewsGet' || 'userViewsGet' => const Duration(milliseconds: 80),
  'itemsGet' || 'usersUserIdItemsGet' => const Duration(milliseconds: 300),
  'itemsItemIdSimilarGet' => const Duration(milliseconds: 400),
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

/// Whether a row of the Library tab whose key starts with [prefix] shows a
/// poster.
bool _libraryRow(String prefix) => find
    .descendant(
      of: find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith(prefix),
      ),
      matching: find.byType(PosterWidget),
    )
    .evaluate()
    .isNotEmpty;

bool _anyLibraryPoster() =>
    find.descendant(of: find.byType(LibraryScreen), matching: find.byType(PosterWidget)).evaluate().isNotEmpty;

Future<File> _databaseFile(WidgetTester tester) async {
  final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('store_rows_timing_')))!;
  addTearDown(() {
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      // The system's temp folder is swept.
    }
  });
  return File('${folder.path}/library_cache.sqlite');
}

typedef _Library = ({int? any, int? latest, int? favourites, int? genre, int? played});

Future<_Library> _libraryTab(ScreenRender r) async {
  r.router.navigatePath('/libraries').ignore();
  final start = r.tester.binding.clock.now();
  int? any, latest, favourites, genre, played;
  int now() => r.tester.binding.clock.now().difference(start).inMilliseconds;
  await _msUntil(r.tester, () {
    any ??= _anyLibraryPoster() ? now() : null;
    latest ??= _libraryRow('lib-rec-Latest') ? now() : null;
    // Below the fold, so not built: what the page has to show.
    final rows = r.container.read(libraryScreenProvider);
    favourites ??= rows.favourites.isNotEmpty ? now() : null;
    genre ??= rows.genres.isNotEmpty ? now() : null;
    played ??= rows.storeRows.any((row) => row.name is RecentlyPlayed) ? now() : null;
    return any != null && latest != null && favourites != null && genre != null && played != null;
  }, limit: 150);
  await r.settle(rounds: 40);
  return (any: any, latest: latest, favourites: favourites, genre: genre, played: played);
}

void main() {
  testWidgets('time to the rows\' first posters with the libraries kept', (tester) async {
    final file = await _databaseFile(tester);

    // The first session keeps the films and the shows whole, without the
    // Library tab ever being opened.
    var r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    var db = LibraryCacheDatabase(NativeDatabase(file));
    try {
      await r.open('/dashboard', overrides: [libraryCacheDatabaseProvider.overrideWithValue(db)]);
      for (final library in const ['lib-movies', 'lib-shows']) {
        r.router.push(LibrarySearchRoute(parentId: [library])).ignore();
        final cache = r.container.read(libraryCacheProvider);
        for (var i = 0; i < 200 && !(cache.peekList(library)?.complete ?? false); i++) {
          await r.settle(rounds: 2);
        }
        expect(cache.peekList(library)?.complete, isTrue, reason: '$library kept');
        await r.router.maybePop();
        await r.settle(rounds: 10);
      }
    } finally {
      await r.close();
      await tester.runAsync(db.close);
    }

    // The next session, timed from its start: Home, the Library tab for the
    // first time, a film's More like this.
    r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    r.cat.responseDelay = _serverDelay;
    db = LibraryCacheDatabase(NativeDatabase(file));
    final home = <String, int>{};
    _Library first;
    int? similar;
    try {
      late DateTime start;
      await r.open(
        '/dashboard',
        overrides: [libraryCacheDatabaseProvider.overrideWithValue(db)],
        onContainer: (container) {
          start = tester.binding.clock.now();
          int since() => tester.binding.clock.now().difference(start).inMilliseconds;
          container.listen(viewsProvider, (_, next) {
            if (next.dashboardViews.any((view) => view.recentlyAdded.isNotEmpty)) home.putIfAbsent('latest', since);
          });
          container.listen(dashboardProvider, (_, next) {
            if (next.genres.isNotEmpty) home.putIfAbsent('genres', since);
            if (next.continueWatching.isNotEmpty) home.putIfAbsent('continue', since);
          });
        },
      );
      await r.settle(rounds: 40);
      first = await _libraryTab(r);

      r.router.push(DetailsRoute(id: 'movie-1')).ignore();
      similar = await _msUntil(
        tester,
        () => r.container.read(movieDetailsProvider('movie-1'))?.related.isNotEmpty ?? false,
      );
      await r.settle(rounds: 30);
    } finally {
      await r.close();
      await tester.runAsync(db.close);
    }

    // And the session after it: the Library tab as it opens from then on.
    r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.desktop);
    r.cat.responseDelay = _serverDelay;
    db = LibraryCacheDatabase(NativeDatabase(file));
    _Library next;
    try {
      await r.open('/dashboard', overrides: [libraryCacheDatabaseProvider.overrideWithValue(db)]);
      await r.settle(rounds: 40);
      next = await _libraryTab(r);
    } finally {
      await r.close();
      await tester.runAsync(db.close);
    }

    String line(_Library t) =>
        'any ${t.any} ms, latest ${t.latest} ms, favourites ${t.favourites} ms, genre ${t.genre} ms, '
        'recently played ${t.played} ms';
    // ignore: avoid_print
    print(
      'store rows timing, home: continue ${home['continue']} ms, latest ${home['latest']} ms, '
      'genres ${home['genres']} ms',
    );
    // ignore: avoid_print
    print('store rows timing, library tab first visit: ${line(first)}');
    // ignore: avoid_print
    print('store rows timing, library tab next session: ${line(next)}');
    // ignore: avoid_print
    print('store rows timing, more like this: $similar ms');
    expect(first.any, isNotNull);
    expect(next.any, isNotNull);
    expect(similar, isNotNull);
  });
}
