// How long the Library tab's rows and a library's grid take to show their
// first posters against the fake server, with answers as slow as a real
// server's over the internet: without anything kept, on a launch with last
// session's libraries kept, and opening the grid again in the same session.
// Prints the numbers (on the test's clock: what the server's answers cost);
// asserts only that what is kept comes before the server.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/screens/library_search/library_search_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

/// Per request: the libraries quickly, a page of items slower.
Duration? _serverDelay(String endpoint, Map<Symbol, dynamic> _) =>
    switch (endpoint) {
      'usersUserIdViewsGet' ||
      'userViewsGet' => const Duration(milliseconds: 80),
      'itemsGet' || 'usersUserIdItemsGet' => const Duration(milliseconds: 300),
      _ => const Duration(milliseconds: 150),
    };

/// Frames of 16 ms until [shown], as test-clock milliseconds. The disk and
/// the isolates have their turn between frames, off the test's clock.
Future<int?> _msUntil(
  WidgetTester tester,
  bool Function() shown, {
  int limit = 400,
}) async {
  for (var frame = 0; frame < limit; frame++) {
    if (shown()) return frame * 16;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  return null;
}

bool _postersIn(Type page) => find
    .descendant(of: find.byType(page), matching: find.byType(PosterWidget))
    .evaluate()
    .isNotEmpty;

/// One session: the Library tab, then the films' grid, then the grid again.
Future<(int?, int?, int?)> _session(
  WidgetTester tester, {
  Directory? kept,
}) async {
  final r = ScreenRender(
    tester,
    look: ButtonLook.values.first,
    size: ScreenSize.desktop,
  );
  try {
    await r.open(
      '/dashboard',
      overrides: [
        if (kept != null)
          homeSnapshotDirectoryProvider.overrideWithValue(Future.value(kept)),
      ],
    );
    r.cat.responseDelay = _serverDelay;

    r.router.navigatePath('/libraries').ignore();
    final rows = await _msUntil(tester, () => _postersIn(LibraryScreen));
    await r.settle(rounds: 30);

    r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
    final grid = await _msUntil(tester, () => _postersIn(LibrarySearchScreen));
    await r.settle(rounds: 40);

    await r.router.maybePop();
    await r.settle(rounds: 4);
    r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
    final again = await _msUntil(tester, () => _postersIn(LibrarySearchScreen));
    await r.settle(rounds: 40);
    return (rows, grid, again);
  } finally {
    await r.close();
  }
}

void main() {
  testWidgets(
    'time to first posters: Library tab rows, a library grid, the grid again',
    (tester) async {
      final none = await _session(tester);

      final kept = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('library_timing_'),
      ))!;
      addTearDown(() {
        try {
          kept.deleteSync(recursive: true);
        } on FileSystemException {
          // The system's temp folder is swept.
        }
      });
      await _session(tester, kept: kept);
      final launch = await _session(tester, kept: kept);

      // ignore: avoid_print
      print(
        'library timing, nothing kept: tab rows ${none.$1} ms, grid ${none.$2} ms, grid again ${none.$3} ms',
      );
      // ignore: avoid_print
      print(
        'library timing, a launch with last session kept: '
        'tab rows ${launch.$1} ms, grid ${launch.$2} ms, grid again ${launch.$3} ms',
      );
      expect([
        ...[none.$1, none.$2, none.$3],
        ...[launch.$1, launch.$2, launch.$3],
      ], everyElement(isNotNull));
      expect(
        launch.$1!,
        lessThan(none.$1!),
        reason: 'the rows before the server answers',
      );
      expect(
        launch.$2!,
        lessThan(none.$2!),
        reason: 'the grid before the server answers',
      );
      // Opened again in a session, the page's own state is still there either
      // way; reported, not compared.
    },
  );
}
