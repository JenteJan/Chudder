// Live library updates: the server's LibraryChanged messages, gathered into a
// few batches and refreshing only what is on screen.
//
// A fake socket (a stream of decoded messages, as the shared socket hands them
// on) feeds the real [LibraryChangesNotifier]; a page's refresh stands in for
// its requests and counts them.

import 'dart:async';

import 'package:flutter/material.dart' hide ConnectionState;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

String _id(int n) => n.toRadixString(16).padLeft(32, '0');

const _movies = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _shows = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

/// One LibraryChanged message the way Jellyfin 10.11 and 12.x send it.
Map<String, dynamic> _message({
  List<String> added = const [],
  List<String> updated = const [],
  List<String> removed = const [],
  List<String> foldersAddedTo = const [],
  List<String> foldersRemovedFrom = const [],
  List<String> libraries = const [],
}) => {
  'MessageType': 'LibraryChanged',
  'MessageId': 'x',
  'Data': {
    'ItemsAdded': added,
    'ItemsUpdated': updated,
    'ItemsRemoved': removed,
    'FoldersAddedTo': foldersAddedTo,
    'FoldersRemovedFrom': foldersRemovedFrom,
    'CollectionFolders': libraries,
    'IsEmpty': false,
  },
};

/// A film added to the films library: one message per film, the most a
/// server ever sends for a scan.
Map<String, dynamic> _filmAdded(int n) => _message(added: [_id(n)], foldersAddedTo: [_movies], libraries: [_movies]);

void main() {
  group('LibraryChange', () {
    test('reads a message, ids brought to the form the server writes them in', () {
      final change = LibraryChange.fromMessageData(
        _message(
          added: ['AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA'],
          foldersAddedTo: [_movies],
          libraries: [_movies],
        )['Data'],
      )!;
      expect(change.added, {_movies});
      expect(change.addedTo([_movies]), isTrue);
      expect(change.addedTo([_shows]), isFalse);
      expect(change.concerns([_movies]), isTrue);
    });

    test('a message that says nothing, or cannot be read, is no change', () {
      expect(LibraryChange.fromMessageData(_message()['Data']), isNull);
      expect(LibraryChange.fromMessageData('nonsense'), isNull);
      expect(LibraryChange.fromMessageData(null), isNull);
    });

    test('merging: added then removed is gone, removed then added is back', () {
      final a = LibraryChange(added: {_id(1)});
      final b = LibraryChange(removed: {_id(1)});
      expect(a.merge(b).added, isEmpty);
      expect(a.merge(b).removed, {_id(1)});
      expect(b.merge(a).removed, isEmpty);
      expect(b.merge(a).added, {_id(1)});
    });

    test('a batch knows its libraries only where every message in it does', () {
      const film = LibraryChange(added: {'film'}, collectionFolders: {_movies});
      const episode = LibraryChange(added: {'episode'}, collectionFolders: {_shows});
      const lost = LibraryChange(added: {'somewhere'});
      expect(film.merge(episode).librariesKnown, isTrue);
      expect(film.merge(episode).collectionFolders, {_movies, _shows});
      expect(lost.librariesKnown, isFalse);
      expect(film.merge(lost).librariesKnown, isFalse);
      expect(lost.merge(film).merge(episode).librariesKnown, isFalse);
      expect(const LibraryChange.everything().librariesKnown, isFalse);
    });

    test('too many ids become "everything changed", which concerns everything', () {
      var change = const LibraryChange();
      for (var n = 0; n <= kLibraryChangeMaxIds; n++) {
        change = change.merge(LibraryChange(added: {_id(n)}));
      }
      expect(change.overflow, isTrue);
      expect(change.concerns(['anything']), isTrue);
      expect(change.addedTo(['anything']), isTrue);
    });
  });

  group('LibraryChangesNotifier', () {
    test('a scan of 500 films over a minute goes out as a handful of batches', () {
      fakeAsync((async) {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final notifier = LibraryChangesNotifier(socket.stream, inUse: ValueNotifier(true));
        final batches = <LibraryChange>[];
        notifier.addListener((batch) {
          if (batch != null) batches.add(batch);
        }, fireImmediately: false);

        // 500 messages, one every 120 ms: never quiet for the 4 s a batch
        // waits for, so only the 20 s ceiling sends one.
        for (var n = 0; n < 500; n++) {
          socket.add(_filmAdded(n));
          async.elapse(const Duration(milliseconds: 120));
        }
        async.elapse(const Duration(seconds: 30));

        expect(batches.length, inInclusiveRange(3, 4));
        expect(batches.expand((batch) => batch.added).toSet(), hasLength(500), reason: 'no film is lost');
        notifier.dispose();
        socket.close();
      });
    });

    test('a single change goes out once the server has been quiet a moment', () {
      fakeAsync((async) {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final notifier = LibraryChangesNotifier(socket.stream, inUse: ValueNotifier(true));
        var batches = 0;
        notifier.addListener((batch) {
          if (batch != null) batches++;
        }, fireImmediately: false);

        socket.add(_filmAdded(1));
        async.elapse(kLibraryChangeQuiet - const Duration(milliseconds: 100));
        expect(batches, 0);
        async.elapse(const Duration(milliseconds: 200));
        expect(batches, 1);
        notifier.dispose();
        socket.close();
      });
    });

    test('nothing goes out while the app is not in use; one batch when it is again', () {
      fakeAsync((async) {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final inUse = ValueNotifier(false);
        final notifier = LibraryChangesNotifier(socket.stream, inUse: inUse);
        final batches = <LibraryChange>[];
        notifier.addListener((batch) {
          if (batch != null) batches.add(batch);
        }, fireImmediately: false);

        for (var n = 0; n < 200; n++) {
          socket.add(_filmAdded(n));
          async.elapse(const Duration(milliseconds: 300));
        }
        async.elapse(const Duration(minutes: 5));
        expect(batches, isEmpty, reason: 'behind a game, nobody sees a refresh');

        inUse.value = true;
        async.flushMicrotasks();
        expect(batches, hasLength(1));
        expect(batches.single.added, hasLength(200));
        notifier.dispose();
        socket.close();
      });
    });

    test('other messages are not library changes', () {
      fakeAsync((async) {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final notifier = LibraryChangesNotifier(socket.stream, inUse: ValueNotifier(true));
        var batches = 0;
        notifier.addListener((batch) {
          if (batch != null) batches++;
        }, fireImmediately: false);
        socket.add({'MessageType': 'UserDataChanged', 'Data': {}});
        socket.add({'MessageType': 'KeepAlive'});
        async.elapse(const Duration(minutes: 1));
        expect(batches, 0);
        notifier.dispose();
        socket.close();
      });
    });
  });

  group('LibraryScanProgressNotifier', () {
    test('keeps each library scanning, and lets it go at 100', () async {
      final socket = StreamController<Map<String, dynamic>>.broadcast();
      final notifier = LibraryScanProgressNotifier(socket.stream);
      socket.add({
        'MessageType': 'RefreshProgress',
        'Data': {'ItemId': _movies, 'Progress': '42.5'},
      });
      await pumpEventQueue();
      expect(notifier.state, {_movies: 42.5});
      socket.add({
        'MessageType': 'RefreshProgress',
        'Data': {'ItemId': _movies, 'Progress': '100'},
      });
      await pumpEventQueue();
      expect(notifier.state, isEmpty);
      notifier.dispose();
      await socket.close();
    });

    test('forgets every scan when the socket connects again', () async {
      final socket = StreamController<Map<String, dynamic>>.broadcast();
      final connection = StreamController<WebSocketConnectionState>.broadcast();
      final notifier = LibraryScanProgressNotifier(socket.stream, connectionStates: connection.stream);
      socket.add({
        'MessageType': 'RefreshProgress',
        'Data': {'ItemId': _movies, 'Progress': '42.5'},
      });
      await pumpEventQueue();
      connection.add(WebSocketConnectionState.reconnecting);
      await pumpEventQueue();
      expect(notifier.state, {_movies: 42.5});
      connection.add(WebSocketConnectionState.connected);
      await pumpEventQueue();
      expect(notifier.state, isEmpty, reason: 'the end may have been missed while away');
      notifier.dispose();
      await socket.close();
      await connection.close();
    });

    test('lets a scan go that has said nothing for two minutes', () {
      fakeAsync((async) {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final notifier = LibraryScanProgressNotifier(socket.stream);
        void progress(String id, String value) => socket.add({
          'MessageType': 'RefreshProgress',
          'Data': {'ItemId': id, 'Progress': value},
        });
        progress(_movies, '10');
        progress(_shows, '10');
        async.flushMicrotasks();
        for (var i = 0; i < 100; i++) {
          async.elapse(const Duration(seconds: 1));
          progress(_shows, '${10 + i * 0.5}');
        }
        expect(notifier.state.keys, containsAll([_movies, _shows]));
        async.elapse(const Duration(seconds: 50));
        expect(notifier.state.keys, [_shows], reason: 'films went quiet; shows still reported a moment ago');
        async.elapse(const Duration(minutes: 3));
        expect(notifier.state, isEmpty);
        notifier.dispose();
        socket.close();
      });
    });
  });

  group('PullToRefresh.liveUpdates', () {
    late StreamController<Map<String, dynamic>> socket;
    late ValueNotifier<bool> shown;
    late int requests;
    late int fullRefreshes;
    late List<LibraryChange> applied;
    late Duration refreshTime;

    Future<void> pumpPage(WidgetTester tester, {required bool Function(LibraryChange) affects}) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            connectivityStatusProvider.overrideWith(_Online.new),
            libraryChangesProvider.overrideWith(
              (ref) => LibraryChangesNotifier(socket.stream, inUse: ValueNotifier(true)),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              // Stands in for a page pushed over this one, or its tab left.
              body: ValueListenableBuilder<bool>(
                valueListenable: shown,
                builder: (context, shown, _) => TickerMode(
                  enabled: shown,
                  child: PullToRefresh(
                    refreshOnStart: false,
                    onRefresh: () async => fullRefreshes++,
                    liveUpdates: LiveLibraryUpdates(
                      applyNow: applied.add,
                      affects: affects,
                      refresh: (_) async {
                        requests++;
                        await Future<void>.delayed(refreshTime);
                      },
                    ),
                    child: (context) => ListView(children: const [SizedBox(height: 40)]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    setUp(() {
      socket = StreamController<Map<String, dynamic>>.broadcast();
      shown = ValueNotifier(true);
      requests = 0;
      fullRefreshes = 0;
      applied = [];
      refreshTime = const Duration(milliseconds: 200);
    });

    tearDown(() => socket.close());

    testWidgets('a scan of 500 films over a minute refreshes the page a handful of times, not 500', (tester) async {
      await pumpPage(tester, affects: (change) => change.addedTo([_movies]));
      for (var n = 0; n < 500; n++) {
        socket.add(_filmAdded(n));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();

      // ignore: avoid_print
      print('live updates cost: 500 LibraryChanged messages over 60 s -> $requests page refreshes');
      expect(requests, inInclusiveRange(3, 4));
      expect(fullRefreshes, 0, reason: 'the quiet refresh, not the whole page with its indicator');
      expect(applied, hasLength(requests), reason: 'every batch is offered, refresh or not');
    });

    testWidgets('a change that is not about the page costs nothing', (tester) async {
      await pumpPage(tester, affects: (change) => change.addedTo([_shows]));
      for (var n = 0; n < 50; n++) {
        socket.add(_filmAdded(n));
      }
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(requests, 0);
    });

    testWidgets('a page out of sight owes one refresh, and has it when shown', (tester) async {
      await pumpPage(tester, affects: (change) => change.addedTo([_movies]));
      shown.value = false;
      await tester.pump();

      for (var n = 0; n < 300; n++) {
        socket.add(_filmAdded(n));
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pump(const Duration(seconds: 30));
      expect(requests, 0, reason: 'nobody is looking');

      shown.value = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(requests, 1, reason: 'however many batches came meanwhile');
    });

    testWidgets('a change during a refresh is refreshed for after it, not lost in it', (tester) async {
      refreshTime = const Duration(seconds: 10);
      await pumpPage(tester, affects: (change) => change.addedTo([_movies]));
      socket.add(_filmAdded(1));
      await tester.pump(kLibraryChangeQuiet);
      expect(requests, 1);
      // The next batch lands inside the first refresh.
      socket.add(_filmAdded(2));
      await tester.pump(kLibraryChangeQuiet);
      expect(requests, 1, reason: 'not alongside the one under way');
      await tester.pump(const Duration(seconds: 10));
      expect(requests, 2);
      await tester.pump(const Duration(seconds: 11));
    });
  });
}
