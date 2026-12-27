// What labels cost Home, and what they give it: nothing asked for without
// them, one request for all of their rows, a change to one drawn in its own
// row only, and the rows there from the first frames of the next launch.

import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/labels/labels_storage.dart';
import 'package:chudder/screens/labels/label_row.dart';
import 'package:chudder/theme/button_look.dart';

import 'harness/screen_app.dart';

LabelsNotifier _labels(ScreenRender r) => r.container.read(labelsProvider.notifier);

Iterable<Map<Symbol, dynamic>> _askedById(ScreenRender r) =>
    r.cat.requests.where((request) => request.$2[#ids] != null).map((request) => request.$2);

List<String> _in(ScreenRender r, String label) => [
  for (final row in r.tester.widgetList<LabelRow>(find.byType(LabelRow)))
    if (row.id == label) row.id,
];

/// The device's files, from one session to the next.
class _Storage implements LabelsStorage {
  final Map<String, Map<String, String>> _files = {};

  @override
  Future<Map<String, Object?>?> read(String owner) async => _files[owner];

  @override
  Future<void> write(String owner, Map<String, String> stored) async => _files[owner] = stored;

  @override
  Future<void> delete(String owner) async => _files.remove(owner);

  @override
  Future<void> setAside(String owner) async => _files['$owner.damaged'] = _files.remove(owner)!;
}

/// Three labels of a few films each.
Future<void> _fill(ScreenRender r) async {
  final labels = _labels(r);
  labels.setItems(kWatchLaterId, [for (var i = 0; i < 5; i++) 'movie-$i'], inside: true);
  labels.setItems(labels.create('Kids'), [for (var i = 5; i < 9; i++) 'movie-$i'], inside: true);
  labels.setItems(labels.create('Together'), [for (var i = 8; i < 12; i++) 'movie-$i'], inside: true);
  await r.settle();
  await r.tester.pump(const Duration(seconds: 2));
}

void main() {
  renderScreen('home without labels asks for nothing more', sizes: [ScreenSize.phone], (r) async {
    await r.open('/dashboard');
    await r.settle();
    expect(_askedById(r), isEmpty);
    expect(find.byType(LabelRow), findsNothing);
  });

  testWidgets('home with labels', (tester) async {
    ScreenRender session() => ScreenRender(tester, look: ButtonLook.values.first, size: ScreenSize.tv);
    final kept = labelsStorageProvider.overrideWithValue(_Storage());
    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('labels_home_')))!;
    addTearDown(() {
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        // Still being written to; the temp folder is swept.
      }
    });
    final first = session();
    try {
      await first.open('/dashboard', overrides: [kept]);
      await _fill(first);
    } finally {
      await first.close();
    }

    // The next session: all of them in one request.
    final second = session();
    try {
      await second.open(
        '/dashboard',
        overrides: [kept, homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder))],
      );
      await second.settle();
      expect(_askedById(second), hasLength(1), reason: 'every row in one go');
      expect((_askedById(second).single[#ids] as List).toSet(), {for (var i = 0; i < 12; i++) 'movie-$i'});
      expect(await second.scrollTo(find.byType(LabelRow)), isTrue);
      await second.scroll(300);

      // One film out: that row, and nothing else on the page.
      final rebuilt = <String>[];
      debugOnRebuildDirtyWidget = (element, _) => rebuilt.add('${element.widget.runtimeType}');
      _labels(second).setItems(kWatchLaterId, ['movie-1'], inside: false);
      await second.tester.pump();
      debugOnRebuildDirtyWidget = null;
      expect(rebuilt.where((type) => type == 'LabelRow'), hasLength(1), reason: '$rebuilt');
      expect(rebuilt, isNot(contains('DashboardScreen')));

      for (var i = 0; i < 60 && !folder.listSync().any((file) => file.path.endsWith('.json')); i++) {
        await second.settle(rounds: 2);
      }
    } finally {
      debugOnRebuildDirtyWidget = null;
      await second.close();
    }

    // And the one after that, with a server that takes its time.
    final r = session();
    try {
      await r.open(
        '/dashboard',
        overrides: [kept, homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder))],
        onContainer: (_) => r.cat.responseDelay = (_, _) => const Duration(seconds: 10),
      );
      for (var i = 0; i < 6 && find.byType(LabelRow).evaluate().isEmpty; i++) {
        await r.settle(rounds: 2);
      }
      expect(_in(r, kWatchLaterId), isNotEmpty, reason: 'last session\'s rows, before the server answers');
      expect(
        find.descendant(of: find.byType(LabelRow), matching: find.text('Watch later')),
        findsWidgets,
        reason: 'with their titles in them',
      );
      await r.tester.pump(const Duration(seconds: 11));
      await r.settle();
    } finally {
      await r.close();
    }
    expect([...first.problems, ...second.problems, ...r.problems], isEmpty);
  });
}
