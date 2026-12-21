// A library opens on what it showed last time and refreshes behind it: the
// grid's first page and the Library tab's rows are there before a slow server
// has answered, with no spinner over them, and the server's answer then
// replaces them - things taken off the server go - with the remote's
// selection staying on the thing it was on. A grid opened on a filter, or
// searched, is never kept.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

import 'harness/screen_app.dart';

File _keptFile(Directory folder, String library) => File(
  '${folder.path}/libraries/${snapshotFileName(homeSnapshotOwner(screenAccount())!)}/$library.json',
);

/// A session that opens the Library tab and the films' grid, and leaves what
/// they showed behind in a folder of its own, which it returns.
Future<Directory> _lastSession(WidgetTester tester) async {
  final folder = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('library_snapshot_'),
  ))!;
  addTearDown(() {
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      // Still held by a write under way; the system's temp folder is swept.
    }
  });
  final r = ScreenRender(
    tester,
    look: ButtonLook.values.first,
    size: ScreenSize.tv,
  );
  try {
    await r.open(
      '/libraries',
      overrides: [
        homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder)),
      ],
    );
    await r.push(LibrarySearchRoute(parentId: const ['lib-movies']));
    // Written a moment after the last fresh answer.
    for (
      var i = 0;
      i < 60 && !_hasGridAndRows(_keptFile(folder, 'lib-movies'));
      i++
    ) {
      await r.settle(rounds: 2);
    }
  } finally {
    await r.close();
  }
  expect(
    _hasGridAndRows(_keptFile(folder, 'lib-movies')),
    isTrue,
    reason: 'the session kept the films',
  );
  return folder;
}

bool _hasGridAndRows(File file) {
  if (!file.existsSync()) return false;
  try {
    final root = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    return root['grid'] != null && root['rows'] != null;
  } catch (_) {
    return false;
  }
}

List<String> _gridIds() => [
  for (final element
      in find
          .descendant(
            of: find.byType(LibrarySearchScreen),
            matching: find.byType(PosterWidget),
          )
          .evaluate())
    (element.widget as PosterWidget).poster.id,
];

bool _rowsShown() => find
    .descendant(
      of: find.byType(LibraryScreen),
      matching: find.byType(PosterWidget),
    )
    .evaluate()
    .isNotEmpty;

bool get _spinnerShown =>
    find.byType(RefreshProgressIndicator).evaluate().isNotEmpty ||
    find
        .byWidgetPredicate((w) => w is LookSpinnerOverlay && w.loading)
        .evaluate()
        .isNotEmpty;

/// Frames, with the disk and the isolates given their turn between them.
Future<void> _frames(ScreenRender r, int count) async {
  for (var i = 0; i < count; i++) {
    await r.tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await r.tester.pump(const Duration(milliseconds: 16));
  }
}

ScreenRender _render(WidgetTester tester, ScreenSize size) =>
    ScreenRender(tester, look: ButtonLook.values.first, size: size);

void main() {
  testWidgets(
    'the grid opens on last time\'s posters, then the server\'s answer replaces them',
    (tester) async {
      final folder = await _lastSession(tester);
      final r = _render(tester, ScreenSize.desktop);
      try {
        // Taken off the server since last time.
        r.cat.byId.remove('movie-3');
        await r.open(
          '/dashboard',
          overrides: [
            homeSnapshotDirectoryProvider.overrideWithValue(
              Future.value(folder),
            ),
          ],
        );
        r.cat.responseDelay = (_, _) => const Duration(seconds: 5);

        r.router
            .push(LibrarySearchRoute(parentId: const ['lib-movies']))
            .ignore();
        await _frames(r, 20);
        expect(
          _gridIds(),
          contains('movie-0'),
          reason: 'last time\'s posters, before the server answered',
        );
        expect(
          _gridIds(),
          contains('movie-3'),
          reason: 'still as they were last time',
        );
        expect(_spinnerShown, isFalse, reason: 'no spinner over them');
        expect(find.text('No items to show'), findsNothing);

        await r.settle(rounds: 60);
        expect(
          _gridIds(),
          isNot(contains('movie-3')),
          reason: 'the answer won: what is gone went',
        );
        expect(_gridIds(), contains('movie-0'));

        // Opened again: there on the first frame the page shows.
        await r.router.maybePop();
        await r.settle(rounds: 4);
        r.router
            .push(LibrarySearchRoute(parentId: const ['lib-movies']))
            .ignore();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(_gridIds(), isNotEmpty, reason: 'from memory, at once');
        expect(
          _gridIds(),
          isNot(contains('movie-3')),
          reason: 'as the last answer had it',
        );
        await r.settle(rounds: 60);
      } finally {
        await r.close();
      }
      expect(r.problems, isEmpty);
    },
  );

  testWidgets('a grid opened on a filter, or searched, is not kept', (
    tester,
  ) async {
    final folder = await _lastSession(tester);
    final kept = _keptFile(folder, 'lib-movies').readAsStringSync();
    final r = _render(tester, ScreenSize.desktop);
    try {
      await r.open(
        '/dashboard',
        overrides: [
          homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder)),
        ],
      );
      r.cat.responseDelay = (_, _) => const Duration(seconds: 3);

      r.router
          .push(
            LibrarySearchRoute(parentId: const ['lib-movies']).withFilter(
              const LibraryFilterModel(
                genres: {'Drama': true},
                recursive: true,
              ),
            ),
          )
          .ignore();
      await _frames(r, 20);
      expect(
        _gridIds(),
        isEmpty,
        reason: 'nothing of the whole library\'s page under a filter',
      );
      await r.settle(rounds: 50);
      expect(
        _gridIds(),
        isNotEmpty,
        reason: 'the server\'s answer for the filter',
      );
      await r.router.maybePop();
      await r.settle(rounds: 4);

      // The library as it opens, then searched.
      r.router
          .push(LibrarySearchRoute(parentId: const ['lib-movies']))
          .ignore();
      await r.settle(rounds: 50);
      final page = r.container.read(
        librarySearchProvider(const Key('lib-movies')).notifier,
      );
      page.searchAsTyped('lantern');
      await r.settle(rounds: 60);
      expect(_gridIds(), ['movie-0'], reason: 'the search\'s answer');
    } finally {
      await r.close();
    }
    final root =
        jsonDecode(_keptFile(folder, 'lib-movies').readAsStringSync())
            as Map<String, dynamic>;
    final before = jsonDecode(kept) as Map<String, dynamic>;
    expect(
      root['grid'],
      before['grid'],
      reason: 'the kept page is still the library as it opens',
    );
    expect(r.problems, isEmpty);
  });

  testWidgets('the remote stays on its poster when the fresh page moves it', (
    tester,
  ) async {
    final folder = await _lastSession(tester);
    final r = _render(tester, ScreenSize.tv);
    try {
      // Since last time a film was added that sorts first: every poster
      // after it moves one along.
      r.cat.byId['movie-new'] = r.cat
          .get('movie-0')
          .copyWith(id: 'movie-new', name: 'Aaa New', sortName: 'Aaa New');
      await r.open(
        '/dashboard',
        overrides: [
          homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder)),
        ],
      );
      r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
      r.router
          .push(LibrarySearchRoute(parentId: const ['lib-movies']))
          .ignore();
      await _frames(r, 20);
      final ids = _gridIds();
      expect(ids, isNotEmpty, reason: 'last time\'s page');
      expect(ids, isNot(contains('movie-new')));

      final target = ids[2];
      final card = find.byWidgetPredicate(
        (w) => w is PosterWidget && w.poster.id == target,
      );
      final button = find.descendant(
        of: card,
        matching: find.byType(FocusButton),
      );
      Focus.of(
        tester.element(
          find
              .descendant(
                of: button,
                matching: find.byWidgetPredicate((_) => true),
              )
              .last,
        ),
      ).requestFocus();
      await _frames(r, 4);
      String? focused() => FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<PosterWidget>()
          ?.poster
          .id;
      expect(focused(), target);

      await r.settle(rounds: 60);
      expect(_gridIds(), contains('movie-new'), reason: 'the fresh page is in');
      expect(focused(), target, reason: 'the selection went with its poster');
    } finally {
      await r.close();
    }
    expect(r.problems, isEmpty);
  });

  testWidgets('the Library tab opens on last time\'s rows, without a spinner', (
    tester,
  ) async {
    final folder = await _lastSession(tester);
    final r = _render(tester, ScreenSize.desktop);
    try {
      await r.open(
        '/dashboard',
        overrides: [
          homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder)),
        ],
      );
      r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
      r.router.navigatePath('/libraries').ignore();
      await _frames(r, 20);
      expect(
        _rowsShown(),
        isTrue,
        reason: 'last time\'s rows, before the server answered',
      );
      expect(_spinnerShown, isFalse);
      // The genre rows too: the genres, then a row each, five seconds apiece.
      await r.settle(rounds: 120);
      expect(_rowsShown(), isTrue, reason: 'and the server\'s after them');
    } finally {
      await r.close();
    }
    expect(r.problems, isEmpty);
  });
}
