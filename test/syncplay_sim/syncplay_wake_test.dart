// A member of a group whose device or server goes away for a while: asleep,
// off the network, restarted - and whose film's own connection breaks with it.
import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'sim_world.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  late SharedPreferences prefs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
  });

  /// Two members watching the second episode together, from 20 s.
  void watching(void Function(FakeAsync async, SimWorld world, SimMember a, SimMember b) body) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 24, 21)).run((async) {
      final world = SimWorld(Random(7), prefs);
      final members = [for (final name in ['m0', 'm1']) SimMember(world, name, Link.lan, prefs)];
      world.members.addAll(members);
      final [a, b] = members;
      unawaited(() async {
        await a.sync.connect();
        await b.sync.connect();
        await a.sync.createGroup('sim');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await b.sync.joinGroup(a.group.groupId!);
        await a.sync.setNewQueue(
          itemIds: [for (var i = 0; i < episodeCount; i++) 'ep$i'],
          playingItemPosition: 1,
          startPositionTicks: 20 * ticksPerSecond,
        );
      }());
      async.elapse(const Duration(seconds: 20));
      expect((a.sim.running, b.sim.running), (true, true));
      body(async, world, a, b);
      world.server.close();
    });
  }

  void inStep(SimMember a, SimMember b) {
    expect((a.group.isInGroup, b.group.isInGroup), (true, true));
    expect(a.world.server.groups.values.single.info()['Participants'], hasLength(2));
    expect((a.sim.running, b.sim.running), (true, true));
    expect((a.sim.position - b.sim.position).abs(), lessThan(const Duration(seconds: 1)));
  }

  for (final failing in [1, 3]) {
    test('back on the network, the first $failing requests to rejoin fail: it still gets back in', () {
      watching((async, world, a, b) {
        b.joinsToFail = failing;
        b.dropSocket(const Duration(seconds: 4));
        async.elapse(const Duration(seconds: 60));
        inStep(a, b);
      });
    });
  }

  test('leaving while it tries to get back in is leaving', () {
    watching((async, world, a, b) {
      b.joinsToFail = 4;
      b.dropSocket(const Duration(seconds: 4));
      async.elapse(const Duration(seconds: 7));
      unawaited(b.sync.leaveGroup());
      async.elapse(const Duration(minutes: 3));
      expect((a.group.isInGroup, b.group.isInGroup), (true, false));
      expect(world.server.groups.values.single.info()['Participants'], hasLength(1));
    });
  });

  test('leaving while the request to get back in is on its way is leaving', () {
    watching((async, world, a, b) {
      b.joinDelay = const Duration(seconds: 3);
      b.dropSocket(const Duration(seconds: 4));
      async.elapse(const Duration(seconds: 6));
      unawaited(b.sync.leaveGroup());
      async.elapse(const Duration(seconds: 30));
      expect((a.group.isInGroup, b.group.isInGroup), (true, false));
      expect(world.server.groups.values.single.info()['Participants'], hasLength(1));
      // And joining it again by hand is joining it.
      b.joinDelay = Duration.zero;
      unawaited(b.sync.joinGroup(a.group.groupId!));
      async.elapse(const Duration(seconds: 30));
      inStep(a, b);
    });
  });

  test('asleep for ten minutes with the group playing on: wakes, rejoins and is in step', () {
    watching((async, world, a, b) {
      b.sim.stall(const Duration(minutes: 10));
      b.dropSocket(const Duration(minutes: 10, seconds: 2));
      async.elapse(const Duration(minutes: 11));
      inStep(a, b);
    });
  });

  test('a member\'s film breaks off: it is loaded again and the group goes on with it', () {
    watching((async, world, a, b) {
      b.sim.breakStream();
      async.elapse(const Duration(seconds: 25));
      expect(b.sim.brokenOff, isFalse);
      inStep(a, b);
    });
  });

  test('a member\'s film breaks off with its network: back in the group and in step', () {
    watching((async, world, a, b) {
      b.sim.breakStream();
      b.dropSocket(const Duration(seconds: 40));
      async.elapse(const Duration(seconds: 90));
      expect(b.sim.brokenOff, isFalse);
      inStep(a, b);
    });
  });

  test('the server restarts and takes the group with it: each film plays on by itself', () {
    watching((async, world, a, b) {
      final at = a.sim.position;
      for (final m in [a, b]) {
        m.sim.breakStream();
        m.dropSocket(const Duration(seconds: 50));
      }
      world.server.groups.clear();
      async.elapse(const Duration(seconds: 100));
      for (final m in [a, b]) {
        expect(m.group.isInGroup, isFalse);
        expect(m.sim.brokenOff, isFalse, reason: m.name);
        expect(m.sim.running, isTrue, reason: m.name);
        expect(m.sim.position, greaterThan(at));
        expect(m.sim.position, lessThan(at + const Duration(seconds: 60)));
      }
    });
  });
}
