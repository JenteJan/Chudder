// A group over a long session against the simulated server: a dropped
// connection - a blip, or the server's nightly restart - and what the member
// is told; the app started again; and what goes into the log meanwhile.
import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/syncplay/syncplay_group_gone.dart';
import 'package:chudder/providers/syncplay/syncplay_session_record.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'sim_world.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  late SharedPreferences prefs;
  final warnings = <String>[];
  final statusLines = <String>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    Logger.root.level = Level.INFO;
    Logger.root.onRecord.listen((r) {
      if (r.loggerName == 'SyncPlay' && r.level >= Level.WARNING) warnings.add(r.message);
      if (r.loggerName == 'SyncPlay' && r.message.contains('STATUS')) statusLines.add(r.message);
    });
  });

  setUp(() {
    warnings.clear();
    statusLines.clear();
  });

  /// [names] members, the first makes a group and the rest join it.
  void inGroup(List<String> names, void Function(FakeAsync async, SimWorld world, List<SimMember> members) body) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 16, 3, 29)).run((async) {
      final world = SimWorld(Random(7), prefs);
      final members = [for (final name in names) SimMember(world, name, Link.lan, prefs)];
      world.members.addAll(members);
      unawaited(() async {
        for (final m in members) {
          await m.sync.connect();
        }
        await members.first.sync.createGroup('sim');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        for (final m in members.skip(1)) {
          await m.sync.joinGroup(members.first.group.groupId!);
        }
      }());
      async.elapse(const Duration(seconds: 5));
      for (final m in members) {
        expect(m.group.isInGroup, isTrue, reason: '${m.name} should be in the group');
      }
      body(async, world, members);
      world.server.close();
    });
  }

  test('alone in a group, a blip ends it: told the connection did it, not that they were removed', () {
    inGroup(['m0'], (async, world, members) {
      final m = members.single;
      m.dropSocket(const Duration(seconds: 3));
      async.elapse(const Duration(seconds: 20));
      expect(m.sync.controller.lastGroupGone, SyncPlayGroupGone.connectionLost);
      expect(m.group.isInGroup, isFalse);
      expect(warnings, isEmpty, reason: 'a rejoin that finds no group is expected, not a failure');
    });
  });

  test('the server restarts under a group of two: both told the connection did it', () {
    inGroup(['m0', 'm1'], (async, world, members) {
      for (final m in members) {
        m.dropSocket(const Duration(seconds: 4));
      }
      // The restart forgets every group.
      world.server.groups.clear();
      async.elapse(const Duration(seconds: 20));
      for (final m in members) {
        expect(m.sync.controller.lastGroupGone, SyncPlayGroupGone.connectionLost, reason: m.name);
        expect(m.group.isInGroup, isFalse);
      }
      expect(warnings.where((w) => w.contains('GroupJoinFailed')), isEmpty);
    });
  });

  test('a blip the group survives: back in it, and nothing said about losing it', () {
    inGroup(['m0', 'm1'], (async, world, members) {
      final m = members.last;
      final groupId = m.group.groupId;
      m.dropSocket(const Duration(seconds: 2));
      async.elapse(const Duration(seconds: 20));
      expect(m.sync.controller.lastGroupGone, isNull);
      expect(m.group.isInGroup, isTrue);
      expect(m.group.groupId, groupId);
    });
  });

  /// The group gets the show's episodes, the second one playing from 20 s.
  void queueShow(FakeAsync async, SimMember by) {
    unawaited(
      by.sync.setNewQueue(
        itemIds: [for (var i = 0; i < episodeCount; i++) 'ep$i'],
        playingItemPosition: 1,
        startPositionTicks: 20 * ticksPerSecond,
      ),
    );
    async.elapse(const Duration(seconds: 10));
  }

  SyncPlaySessionRecord? kept(SimMember m) => (m.sessionStore as MemorySyncPlaySessionStore).record;

  test('in a group the record says which group, what plays and where; leaving it drops the record', () {
    inGroup(['m0'], (async, world, members) {
      final m = members.single;
      queueShow(async, m);
      async.elapse(const Duration(seconds: 40));
      final record = kept(m)!;
      expect(record.groupId, m.group.groupId);
      expect(record.groupName, 'sim');
      expect(record.itemId, 'ep1');
      expect(record.itemName, 'Show: Episode 1');
      expect(record.position, greaterThan(const Duration(seconds: 40)));
      expect(clock.now().toUtc().difference(record.savedAt), lessThanOrEqualTo(SyncPlaySessionRecord.refreshEvery));

      unawaited(m.sync.leaveGroup());
      async.elapse(const Duration(seconds: 2));
      expect(kept(m), isNull);
    });
  });

  test('a write still on its way when the person leaves does not bring the record back', () {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 16, 3, 29)).run((async) {
      final world = SimWorld(Random(7), prefs);
      final store = _SlowStore();
      final m = SimMember(world, 'm0', Link.lan, prefs, sessionStore: store);
      world.members.add(m);
      unawaited(() async {
        await m.sync.connect();
        await m.sync.createGroup('sim');
      }());
      async.elapse(const Duration(seconds: 1));
      expect(m.group.isInGroup, isTrue);
      expect(store.writing, isTrue, reason: 'the join\'s record is still being written');
      unawaited(m.sync.leaveGroup());
      async.elapse(const Duration(seconds: 10));
      expect(store.record, isNull);
      world.server.close();
    });
  });

  test('a drop that ends the group offers to start the same again, saying why', () {
    inGroup(['m0'], (async, world, members) {
      final m = members.single;
      queueShow(async, m);
      async.elapse(const Duration(seconds: 30));
      m.dropSocket(const Duration(seconds: 3));
      async.elapse(const Duration(seconds: 20));
      final offer = m.container.read(syncPlaySessionOfferProvider);
      expect(offer?.kind, SyncPlaySessionOfferKind.startAgain);
      expect(offer?.reason, SyncPlayGroupGone.connectionLost);
      expect(offer?.record.itemId, 'ep1');
    });
  });

  test('started again within five minutes: back into the group while it lasts, then the item again, then nothing', () {
    inGroup(['m0', 'm1'], (async, world, members) {
      final [m0, m1] = members;
      queueShow(async, m0);
      async.elapse(const Duration(seconds: 30));
      final groupId = m0.group.groupId;
      // The app closes for good; a new run of it finds what it had written.
      // (The old one goes on in the simulation, so it gets a store of its own.)
      m1.dropSocket(const Duration(days: 1));
      async.elapse(const Duration(seconds: 1));
      final again = SimMember(
        world,
        'm1',
        Link.lan,
        prefs,
        sessionStore: MemorySyncPlaySessionStore()..record = kept(m1),
      );

      SyncPlaySessionOffer? offer;
      unawaited(again.sync.launchOffer().then((value) => offer = value));
      async.elapse(const Duration(seconds: 1));
      expect(offer?.kind, SyncPlaySessionOfferKind.rejoin);
      expect(offer?.record.groupId, groupId);

      unawaited(again.sync.connect());
      async.elapse(const Duration(seconds: 1));
      bool? joined;
      unawaited(again.sync.joinGroup(groupId!).then((value) => joined = value));
      async.elapse(const Duration(seconds: 5));
      expect(joined, isTrue);
      expect(again.group.isInGroup, isTrue);
      async.elapse(const Duration(seconds: 10));
      expect(kept(again)?.itemId, 'ep1', reason: 'the rejoined member plays the group\'s item');

      // Everybody leaves: the group is gone, the item is still there to start.
      unawaited(m0.sync.leaveGroup());
      unawaited(again.sync.controller.leaveGroup(forget: false));
      async.elapse(const Duration(seconds: 2));
      unawaited(again.sync.launchOffer().then((value) => offer = value));
      async.elapse(const Duration(seconds: 1));
      expect(offer?.kind, SyncPlaySessionOfferKind.startAgain);

      async.elapse(SyncPlaySessionRecord.maxAge);
      unawaited(again.sync.launchOffer().then((value) => offer = value));
      async.elapse(const Duration(seconds: 1));
      expect(offer, isNull);
      expect(kept(again), isNull, reason: 'a record too old to offer is dropped');
    });
  });

  test('the STATUS line: once a minute while the group plays, and only on a change while it is paused', () {
    inGroup(['m0', 'm1'], (async, world, members) {
      queueShow(async, members.first);
      async.elapse(const Duration(seconds: 20));
      statusLines.clear();
      async.elapse(const Duration(minutes: 5));
      final playing = statusLines.length;
      // Every 5 s this was 60 per member.
      expect(playing, inInclusiveRange(2 * 5, 2 * 7));

      unawaited(members.first.player.userPause());
      async.elapse(const Duration(seconds: 10));
      statusLines.clear();
      async.elapse(const Duration(minutes: 5));
      expect(statusLines, isEmpty);
    });
  });
}

/// A store on a slow disk: a write takes seconds, a clear is quick.
class _SlowStore extends MemorySyncPlaySessionStore {
  bool writing = false;

  @override
  Future<void> write(SyncPlaySessionRecord record) async {
    writing = true;
    await Future<void>.delayed(const Duration(seconds: 3));
    this.record = record;
    writing = false;
  }
}
