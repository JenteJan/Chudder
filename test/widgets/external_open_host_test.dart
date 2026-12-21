// Files opened with Chudder from outside it, once the app is on its home:
// those that came first, one after another, a second while the first plays,
// and what the app cannot play.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/screens/login/lock_screen.dart';
import 'package:chudder/services/external_open.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/widgets/external_open_host.dart';

import '../dpad/dpad_walk.dart';

final _english = lookupAppLocalizations(const Locale('en'));

/// Records what the host asks; a load and a player that end when told.
class _Actions extends ExternalOpenActions {
  final entries = <String>[];
  final loads = <String>[];
  int shows = 0;
  bool loadResult = true;

  /// Set: each load waits for it.
  Completer<void>? loadGate;

  /// The player last shown, until it is left.
  Completer<void> player = Completer<void>();

  @override
  Future<LocalMediaEntry?> entryFor(ActionSite site, ExternalFile file) async {
    entries.add(file.location);
    return LocalMediaEntry(path: file.location, addedAt: DateTime(2026), displayName: file.displayName);
  }

  @override
  Future<bool> load(ActionSite site, LocalMediaEntry entry) async {
    loads.add(entry.path);
    await loadGate?.future;
    return loadResult;
  }

  @override
  Future<void> show(ActionSite site) {
    shows++;
    player = Completer<void>();
    return player.future;
  }
}

Future<void> _host(WidgetTester tester, ExternalOpenQueue queue, _Actions actions) async {
  await pumpDpad(
    tester,
    child: ExternalOpenHost(queue: queue, actions: actions, child: const SizedBox.expand()),
  );
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ExternalOpenHost)));

void main() {
  testWidgets('a file opened before the app was there plays once it is', (tester) async {
    final queue = ExternalOpenQueue()..add(const [ExternalFile('/films/Sintel.2010.mkv')]);
    final actions = _Actions();
    // Nothing happens while the host is not up (the login, the lock screen).
    await tester.pump();
    expect(actions.entries, isEmpty);

    await _host(tester, queue, actions);
    expect(actions.entries, ['/films/Sintel.2010.mkv']);
    expect(actions.loads, ['/films/Sintel.2010.mkv']);
    expect(actions.shows, 1);
    expect(queue.isEmpty, isTrue);
  });

  testWidgets('a second file while the first plays plays in the same player', (tester) async {
    final queue = ExternalOpenQueue();
    final actions = _Actions();
    await _host(tester, queue, actions);

    queue.add(const [ExternalFile('/films/First.mkv')]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(actions.loads, ['/films/First.mkv']);
    expect(actions.shows, 1);

    queue.add(const [ExternalFile('/films/Second.mp4')]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(actions.loads, ['/films/First.mkv', '/films/Second.mp4']);
    expect(actions.shows, 1, reason: 'one player, the second file in it');

    // Left, the next file opens the player again.
    actions.player.complete();
    await tester.pump(const Duration(milliseconds: 50));
    queue.add(const [ExternalFile('/films/Third.mkv')]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(actions.shows, 2);
  });

  testWidgets('files handed over during a load wait for it, then take over in order', (tester) async {
    final queue = ExternalOpenQueue();
    final actions = _Actions()..loadGate = Completer<void>();
    await _host(tester, queue, actions);

    queue.add(const [ExternalFile('/films/First.mkv')]);
    await tester.pump(const Duration(milliseconds: 50));
    queue.add(const [ExternalFile('/films/Second.mkv')]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(actions.loads, ['/films/First.mkv'], reason: 'the second waits for the first load');

    actions.loadGate!.complete();
    await tester.pump(const Duration(milliseconds: 50));
    expect(actions.loads, ['/films/First.mkv', '/films/Second.mkv']);
    expect(actions.shows, 1);
  });

  testWidgets('several opened together: all are added, the first plays', (tester) async {
    final queue = ExternalOpenQueue()..add(const [ExternalFile('/show/S01E01.mkv'), ExternalFile('/show/S01E02.mkv')]);
    final actions = _Actions();
    await _host(tester, queue, actions);
    expect(actions.entries, ['/show/S01E01.mkv', '/show/S01E02.mkv']);
    expect(actions.loads, ['/show/S01E01.mkv']);
  });

  testWidgets('a file the app cannot play says so and plays nothing', (tester) async {
    final queue = ExternalOpenQueue()..add(const [ExternalFile('/notes/todo.txt')]);
    final actions = _Actions();
    await _host(tester, queue, actions);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_english.openWithUnsupported('todo.txt')), findsOneWidget);
    expect(actions.entries, isEmpty);
    expect(actions.loads, isEmpty);
    expect(actions.shows, 0);
    // The snack's own time.
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('behind the lock screen a file waits for the unlock', (tester) async {
    final queue = ExternalOpenQueue();
    final actions = _Actions();
    await _host(tester, queue, actions);
    _container(tester).read(lockScreenActiveProvider.notifier).state = true;
    queue.add(const [ExternalFile('/films/Private.mkv')]);
    await tester.pump(const Duration(milliseconds: 50));
    expect(actions.loads, isEmpty);
    expect(queue.isEmpty, isFalse);

    _container(tester).read(lockScreenActiveProvider.notifier).state = false;
    await tester.pump(const Duration(milliseconds: 50));
    expect(actions.loads, ['/films/Private.mkv']);
  });

  testWidgets('a load that fails opens no player', (tester) async {
    final queue = ExternalOpenQueue()..add(const [ExternalFile('/films/Broken.mkv')]);
    final actions = _Actions()..loadResult = false;
    await _host(tester, queue, actions);
    expect(actions.loads, ['/films/Broken.mkv']);
    expect(actions.shows, 0);
  });
}
