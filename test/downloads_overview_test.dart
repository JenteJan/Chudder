// The Downloads tab's list while much is written at once: a season being
// prepared is not worked out again for every file, and what changed last is
// always in it.

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/sync/downloads_overview_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';

class _NoUser extends User {
  @override
  AccountModel? build() => null;
}

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

class _Sync extends SyncNotifier {
  _Sync(super.ref, super.mobileDirectory, {required AppDatabase super.database});

  int runs = 0;
  Duration takes = const Duration(milliseconds: 20);

  void put(List<SyncedItem> items) => state = SyncSettingsModel(items: items);

  @override
  Future<List<List<SyncedItem>>> getNestedChildrenOf(List<SyncedItem> roots) async {
    runs++;
    await Future<void>.delayed(takes);
    return [for (final _ in roots) const []];
  }

  @override
  Future<int> pendingUserDataCount() async => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late AppDatabase db;
  late _Sync sync;

  setUp(() {
    container = ProviderContainer(overrides: [
      userProvider.overrideWith(_NoUser.new),
      connectivityStatusProvider.overrideWith(_Online.new),
      syncProvider.overrideWith((ref) {
        db = AppDatabase(ref, NativeDatabase.memory());
        return sync = _Sync(ref, Directory.systemTemp, database: db);
      }),
    ]);
    container.read(syncProvider);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  SyncedItem root(String id, [int written = 0]) => SyncedItem(id: id, userId: 'me', sortName: '$written');
  Future<void> wait(int milliseconds) => Future<void>.delayed(Duration(milliseconds: milliseconds));
  Iterable<String?> shown() =>
      container.read(downloadsOverviewProvider).value!.entries.map((entry) => '${entry.root.id}${entry.root.sortName}');

  test('a burst of writes is worked out a few times, and ends on the last of them', () async {
    sync.put([root('a')]);
    final subscription = container.listen(downloadsOverviewProvider, (_, _) {});
    await wait(600);
    expect(sync.runs, 1);

    for (var written = 1; written <= 100; written++) {
      sync.put([root('a', written)]);
      await wait(5);
    }
    await wait(1200);
    expect(sync.runs, lessThan(8));
    expect(shown(), ['a100']);
    subscription.close();
  });

  test('the list keeps up while a long one is worked out through the writes', () async {
    sync.takes = const Duration(milliseconds: 300);
    sync.put([root('a')]);
    final seen = <String?>{};
    container.listen(downloadsOverviewProvider, (_, next) => seen.add(next.value?.entries.firstOrNull?.root.sortName));
    for (var written = 1; written <= 60; written++) {
      sync.put([root('a', written)]);
      await wait(30);
    }
    expect(seen.nonNulls.length, greaterThan(1));
  });

  test('a change after a quiet moment, and a download added or removed, wait for nothing', () async {
    sync.put([root('a')]);
    container.listen(downloadsOverviewProvider, (_, _) {});
    await wait(700);
    sync.put([root('a', 1)]);
    await wait(150);
    expect(shown(), ['a1']);

    sync.put([root('a', 1), root('b')]);
    await wait(150);
    expect(shown(), ['a1', 'b0']);
    sync.put([root('a', 1).copyWith(markedForDelete: true), root('b')]);
    await wait(150);
    expect(shown(), ['b0']);
  });

  test('what changed while nobody looked is there on the next look', () async {
    sync.put([root('a')]);
    final subscription = container.listen(downloadsOverviewProvider, (_, _) {});
    await wait(100);
    subscription.close();
    sync.put([root('a', 7)]);
    await wait(700);
    expect(sync.runs, 1);
    container.listen(downloadsOverviewProvider, (_, _) {});
    await wait(700);
    expect(shown(), ['a7']);
  });
}
