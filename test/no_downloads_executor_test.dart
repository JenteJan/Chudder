// The browser's downloads: none, without a database to say so.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/syncing/database_item.dart';
import 'package:chudder/models/syncing/no_downloads_executor.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/user_provider.dart';

import 'dpad/dpad_fakes.dart';

void main() {
  test('every question the app asks is answered with nothing, and writing does no harm', () async {
    final container = ProviderContainer(overrides: [userProvider.overrideWith(AdminUser.new)]);
    addTearDown(container.dispose);
    final db = container.read(Provider((ref) => AppDatabase(ref, NoDownloadsExecutor())));
    addTearDown(db.close);
    final item = SyncedItem(id: 'film', userId: 'user');

    expect(await db.getItem('film').getSingleOrNull(), isNull);
    expect(await db.getItem('film').watchSingleOrNull().first, isNull);
    expect(await db.getParentItems.watch().first, isEmpty);
    expect(await db.getArtwork.watch().first, isEmpty);
    expect(await db.getUnsyncedItems.get(), isEmpty);
    expect(await db.getChildren('show').get(), isEmpty);
    expect(await db.getNestedChildren(item), isEmpty);
    await db.decodeAhead();

    await db.insertItem(item);
    await db.insertMultipleEntries([item]);
    await db.updateDownload(item);
    await db.deleteAllItems([item]);
    expect(await db.getItem('film').getSingleOrNull(), isNull);
  });
}
