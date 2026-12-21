// A remote on the Library tab of a library kept whole on the device: down
// from the library cards goes row by row through the rows the device makes -
// what was played last, above the favourites; what is rated highly and not
// watched yet, under them - along each, and back up the way it came.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/library_cache/library_cache_database.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library/library_screen.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/theme/button_look.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

/// The key of the Library tab's row the remote is on, if it is on a row.
String? _row() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  String? key;
  context.visitAncestorElements((ancestor) {
    final widgetKey = ancestor.widget.key;
    if (widgetKey is ValueKey<String> && widgetKey.value.startsWith('lib-')) key = widgetKey.value;
    return key == null;
  });
  return key;
}

String? _poster() =>
    FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosterWidget>()?.poster.id;

void main() {
  testWidgets('library store rows dpad', (tester) async {
    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('library_store_dpad_')))!;
    addTearDown(() {
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        // The system's temp folder is swept.
      }
    });
    final file = File('${folder.path}/library_cache.sqlite');

    // One session keeps the films whole.
    var r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.tv);
    var db = LibraryCacheDatabase(NativeDatabase(file));
    try {
      await r.open('/dashboard', overrides: [libraryCacheDatabaseProvider.overrideWithValue(db)]);
      r.router.push(LibrarySearchRoute(parentId: const ['lib-movies'])).ignore();
      final cache = r.container.read(libraryCacheProvider);
      for (var i = 0; i < 200 && !(cache.peekList('lib-movies')?.complete ?? false); i++) {
        await r.settle(rounds: 2);
      }
    } finally {
      await r.close();
      await tester.runAsync(db.close);
    }

    r = ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.tv);
    db = LibraryCacheDatabase(NativeDatabase(file));
    try {
      await r.open('/libraries', overrides: [libraryCacheDatabaseProvider.overrideWithValue(db)]);
      await r.settle(rounds: 60);
      final card = find.descendant(of: find.byType(LibraryRow), matching: find.byKey(const Key('lib-movies')));
      focusNodeIn(card).requestFocus();
      await r.settle(rounds: 2);

      // Down, row by row.
      final rows = <String>[];
      for (var i = 0; i < 12; i++) {
        await press(r, LogicalKeyboardKey.arrowDown);
        await r.settle(rounds: 2);
        final row = _row();
        if (row != null && (rows.isEmpty || rows.last != row)) rows.add(row);
      }
      expect(rows, contains('lib-store-played'), reason: 'what was played last is reached');
      expect(rows, contains('lib-store-rated'), reason: 'and what is rated highly');
      expect(
        rows.indexOf('lib-store-played'),
        lessThan(rows.indexOf('lib-favourites')),
        reason: 'played above the favourites',
      );
      expect(rows.indexOf('lib-favourites'), lessThan(rows.indexOf('lib-store-rated')), reason: 'rated under them');

      // Back up to the row played last, along it and down again.
      for (var i = 0; i < 12 && _row() != 'lib-store-played'; i++) {
        await press(r, LogicalKeyboardKey.arrowUp);
        await r.settle(rounds: 2);
      }
      expect(_row(), 'lib-store-played', reason: 'up comes back the way it went');
      final first = _poster();
      await press(r, LogicalKeyboardKey.arrowRight);
      await r.settle(rounds: 2);
      expect(_row(), 'lib-store-played', reason: 'right stays in the row');
      expect(_poster(), isNot(first), reason: 'on the next poster');
      await press(r, LogicalKeyboardKey.arrowDown);
      await r.settle(rounds: 2);
      expect(_row(), 'lib-favourites', reason: 'down from it is the favourites');
    } finally {
      await r.close();
      await tester.runAsync(db.close);
    }
    expect(r.problems, isEmpty);
  });
}
