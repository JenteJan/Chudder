// Home opens on the rows of the last session and refreshes behind them: the
// banner and the rows are there from the first frames even when the server
// takes its time, and when this session's rows land the remote's selection
// stays on the thing it was on, in the row it was in.

import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/screens/shared/media/detailed_banner.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';

import 'harness/screen_app.dart';

/// A session of Home on the television that leaves its snapshot in a folder
/// of its own, which it returns.
Future<Directory> _lastSession(WidgetTester tester) async {
  final folder = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('home_snapshot_'),
  ))!;
  addTearDown(() {
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      // Still held by a write the session had under way; the system's temp
      // folder is swept.
    }
  });
  final r = ScreenRender(
    tester,
    look: ButtonLook.values.first,
    size: ScreenSize.tv,
  );
  try {
    await r.open(
      '/dashboard',
      overrides: [
        homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder)),
      ],
    );
    // Written a moment after the last fresh answer, a few things at a time.
    for (var i = 0; i < 60 && _snapshotFiles(folder).isEmpty; i++) {
      await r.settle(rounds: 2);
    }
  } finally {
    await r.close();
  }
  expect(
    _snapshotFiles(folder),
    hasLength(1),
    reason: 'the session left its rows behind',
  );
  return folder;
}

List<File> _snapshotFiles(Directory folder) => folder
    .listSync()
    .whereType<File>()
    .where((file) => file.path.endsWith('.json'))
    .toList();

/// The thing the selected card shows, and the name of the row it is in.
(String?, String?) _selection() {
  final context = FocusManager.instance.primaryFocus?.context;
  return (
    context?.findAncestorWidgetOfExactType<PosterWidget>()?.poster.id,
    context
        ?.findAncestorWidgetOfExactType<HorizontalList<ItemBaseModel>>()
        ?.label,
  );
}

const _moviesRow = 'Recently added in Movies';

/// Selects [id]'s card in the films' Latest row, as the remote would.
Future<void> _select(ScreenRender r, String id) async {
  final row = find.byKey(const ValueKey('row-recent-lib-movies')).first;
  final card = find.descendant(
    of: row,
    matching: find.byWidgetPredicate(
      (w) => w is PosterWidget && w.poster.id == id,
    ),
  );
  expect(card, findsOneWidget, reason: '$id is in the row');
  // The card's button: what a press lands on. Its caption is outside it.
  final button = find.descendant(of: card, matching: find.byType(FocusButton));
  Focus.of(
    r.tester.element(
      find
          .descendant(of: button, matching: find.byWidgetPredicate((_) => true))
          .last,
    ),
  ).requestFocus();
  // And the page come to rest under it.
  await r.settle(rounds: 12);
  expect(_selection(), (id, _moviesRow));
}

/// Lets the slow server answer, all of it.
Future<void> _untilFresh(ScreenRender r) async {
  bool fresh() =>
      !r.container.read(dashboardProvider).fromSnapshot &&
      !r.container.read(viewsProvider).fromSnapshot;
  for (var i = 0; i < 40 && !fresh(); i++) {
    await r.settle();
  }
  await r.settle();
}

void main() {
  testWidgets(
    'a launch shows last session\'s rows from the first frames, before the server answers',
    (tester) async {
      final folder = await _lastSession(tester);

      final r = ScreenRender(
        tester,
        look: ButtonLook.values.first,
        size: ScreenSize.tv,
      );
      try {
        // A server that takes ten seconds over everything.
        r.cat.responseDelay = (_, _) => const Duration(seconds: 10);
        var frames = 0;
        int? rowsAt;
        var watching = true;
        tester.binding.addPersistentFrameCallback((_) {
          if (!watching) return;
          frames++;
          if (rowsAt == null &&
              find.byType(DetailedBanner).evaluate().isNotEmpty &&
              find.text(_moviesRow).evaluate().isNotEmpty) {
            rowsAt = frames;
          }
        });
        addTearDown(() => watching = false);

        await r.open(
          '/dashboard',
          overrides: [
            homeSnapshotDirectoryProvider.overrideWithValue(
              Future.value(folder),
            ),
          ],
        );
        final home = r.container.read(dashboardProvider);
        expect(
          rowsAt,
          isNotNull,
          reason: 'the banner and the Latest rows came without the server',
        );
        expect(
          rowsAt,
          lessThanOrEqualTo(8),
          reason: 'within the first frames (came at frame $rowsAt)',
        );
        expect(
          home.fromSnapshot,
          isTrue,
          reason: 'and they are last session\'s',
        );
        expect(home.continueWatching, isNotEmpty);
        expect(r.container.read(viewsProvider).fromSnapshot, isTrue);
        expect(find.text('Continue Watching'), findsWidgets);

        // Then this session's, quietly over them.
        await _untilFresh(r);
        expect(
          r.container.read(dashboardProvider).fromSnapshot,
          isFalse,
          reason: 'the server\'s answer replaced them',
        );
        expect(r.container.read(viewsProvider).fromSnapshot, isFalse);
        expect(find.text(_moviesRow), findsOneWidget);
      } finally {
        await r.close();
      }
      expect(r.problems, isEmpty);
    },
  );

  testWidgets(
    'the selection stays on its thing when the fresh row has it somewhere else',
    (tester) async {
      final folder = await _lastSession(tester);

      final r = ScreenRender(
        tester,
        look: ButtonLook.values.first,
        size: ScreenSize.tv,
      );
      try {
        r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
        // Since last time a film was added, and goes to the front of the row:
        // every film after it moves one along.
        r.cat.byId['movie-9'] = r.cat
            .get('movie-9')
            .copyWith(dateCreated: DateTime(2026, 12, 5));
        await r.open(
          '/dashboard',
          overrides: [
            homeSnapshotDirectoryProvider.overrideWithValue(
              Future.value(folder),
            ),
          ],
        );
        await _select(r, 'movie-2');
        expect(
          r.container.read(viewsProvider).fromSnapshot,
          isTrue,
          reason: 'the server has not answered yet',
        );
        final scroll = Scrollable.of(
          r.tester.element(find.text(_moviesRow)),
        ).position.pixels;

        await _untilFresh(r);
        expect(
          r.container.read(viewsProvider).fromSnapshot,
          isFalse,
          reason: 'the fresh rows are in',
        );
        final latest = r.container
            .read(viewsProvider)
            .dashboardViews
            .first
            .recentlyAdded
            .map((item) => item.id);
        expect(latest.take(4), [
          'movie-9',
          'movie-0',
          'movie-1',
          'movie-2',
        ], reason: 'the film is one along');
        expect(_selection(), (
          'movie-2',
          _moviesRow,
        ), reason: 'the selection went with it');
        expect(
          Scrollable.of(
            r.tester.element(find.text(_moviesRow)),
          ).position.pixels,
          scroll,
          reason: 'and the page stayed where it was',
        );
      } finally {
        await r.close();
      }
      expect(r.problems, isEmpty);
    },
  );

  testWidgets(
    'a selected thing that is gone from the fresh row hands the selection to its neighbour',
    (tester) async {
      final folder = await _lastSession(tester);

      final r = ScreenRender(
        tester,
        look: ButtonLook.values.first,
        size: ScreenSize.tv,
      );
      try {
        r.cat.responseDelay = (_, _) => const Duration(seconds: 5);
        // Taken off the server since last time.
        r.cat.byId.remove('movie-2');
        await r.open(
          '/dashboard',
          overrides: [
            homeSnapshotDirectoryProvider.overrideWithValue(
              Future.value(folder),
            ),
          ],
        );

        await _select(r, 'movie-2');
        await _untilFresh(r);
        expect(
          r.container.read(viewsProvider).fromSnapshot,
          isFalse,
          reason: 'the fresh rows are in',
        );
        expect(_selection(), (
          'movie-3',
          _moviesRow,
        ), reason: 'the film after it, in the same row');
      } finally {
        await r.close();
      }
      expect(r.problems, isEmpty);
    },
  );
}
