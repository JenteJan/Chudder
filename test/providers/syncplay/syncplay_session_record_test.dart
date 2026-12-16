import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/syncplay/syncplay_group_gone.dart';
import 'package:chudder/providers/syncplay/syncplay_session_record.dart';

void main() {
  final savedAt = DateTime.utc(2026, 12, 16, 3, 29);
  const minute = 60 * 10000000;

  SyncPlaySessionRecord record({String? itemId = 'film', int position = 10 * minute, int? runtime = 100 * minute}) =>
      SyncPlaySessionRecord(
        userId: 'me',
        groupId: 'g1',
        groupName: 'Movie night',
        itemId: itemId,
        itemName: 'Film',
        positionTicks: position,
        runtimeTicks: runtime,
        savedAt: savedAt,
      );

  group('SyncPlaySessionRecord', () {
    test('survives being written and read back, and a damaged one reads as none', () {
      final back = SyncPlaySessionRecord.decode(record().encode())!;
      expect(back.toJson(), record().toJson());
      expect(back.position, const Duration(minutes: 10));
      expect(back.timeLeft, const Duration(minutes: 90));
      expect(SyncPlaySessionRecord.decode('{not json'), isNull);
      expect(SyncPlaySessionRecord.decode('{"groupId":"g1"}'), isNull);
      expect(SyncPlaySessionRecord.decode(null), isNull);
    });

    test('offered for five minutes after it was written, not before it was written', () {
      expect(record().isFresh(savedAt.add(const Duration(minutes: 4, seconds: 59))), isTrue);
      expect(record().isFresh(savedAt.add(SyncPlaySessionRecord.maxAge)), isFalse);
      expect(record().isFresh(savedAt.subtract(const Duration(minutes: 2))), isFalse);
    });

    test('something to start again: an item with more than a minute left', () {
      expect(record().canStartAgain, isTrue);
      expect(record(itemId: null).canStartAgain, isFalse);
      expect(record(position: 99 * minute + minute ~/ 2).canStartAgain, isFalse);
      expect(record(runtime: null).canStartAgain, isTrue);
    });
  });

  group('syncPlaySessionOfferFor', () {
    final now = savedAt.add(const Duration(minutes: 2));
    const g1 = GroupInfoDto(groupId: 'g1', groupName: 'Movie night');
    const other = GroupInfoDto(groupId: 'g2', groupName: 'Other');

    test('the group is still there: back into it', () {
      final offer = syncPlaySessionOfferFor(record(), userId: 'me', groups: [other, g1], now: now);
      expect(offer?.kind, SyncPlaySessionOfferKind.rejoin);
    });

    test('the group is gone: the same item again, carrying why when known', () {
      final offer = syncPlaySessionOfferFor(
        record(),
        userId: 'me',
        groups: [other],
        now: now,
        reason: SyncPlayGroupGone.connectionLost,
      );
      expect(offer?.kind, SyncPlaySessionOfferKind.startAgain);
      expect(offer?.reason, SyncPlayGroupGone.connectionLost);
    });

    test('nothing: gone with nothing to start, too old, another user, or the server not reached', () {
      expect(syncPlaySessionOfferFor(record(itemId: null), userId: 'me', groups: [], now: now), isNull);
      expect(
        syncPlaySessionOfferFor(record(), userId: 'me', groups: [g1], now: savedAt.add(const Duration(minutes: 6))),
        isNull,
      );
      expect(syncPlaySessionOfferFor(record(), userId: 'someone else', groups: [g1], now: now), isNull);
      expect(syncPlaySessionOfferFor(record(), userId: 'me', groups: null, now: now), isNull);
      expect(syncPlaySessionOfferFor(null, userId: 'me', groups: [g1], now: now), isNull);
    });
  });

  group('FileSyncPlaySessionStore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('syncplay_session'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('each copy of the app on one computer keeps its own record', () async {
      final first = FileSyncPlaySessionStore('syncplay-session-dev.json', directory: () async => dir);
      final second = FileSyncPlaySessionStore('syncplay-session-dev-2.json', directory: () async => dir);
      await first.write(record());
      expect(await second.read(), isNull);
      await second.write(record(itemId: 'episode'));
      expect((await first.read())?.itemId, 'film');
      expect((await second.read())?.itemId, 'episode');
      await first.clear();
      expect(await first.read(), isNull);
      expect((await second.read())?.itemId, 'episode');
    });

    test('a store it cannot reach loses only the offer', () async {
      final broken = FileSyncPlaySessionStore('x.json', directory: () async => throw const FileSystemException('no'));
      await broken.write(record());
      expect(await broken.read(), isNull);
      await broken.clear();
    });
  });
}
