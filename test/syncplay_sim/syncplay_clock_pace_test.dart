// The clock is measured slowly while a member is alone in its group, and
// quickly once there is someone to keep in step with: a member joining, or
// the group going to waiting, brings the next measurement forward at once,
// not only a StateUpdate to playing.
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

  tearDown(() => debugRoutes = null);

  /// A group of two, both connected, the second joined.
  (SimWorld, SimMember, SimMember) pair(FakeAsync async) {
    final world = SimWorld(Random(11), prefs);
    final host = SimMember(world, 'host', Link.lan, prefs);
    final guest = SimMember(world, 'guest', Link.lan, prefs);
    world.members.addAll([host, guest]);
    unawaited(() async {
      await host.sync.connect();
      await guest.sync.connect();
      await host.sync.createGroup('sim');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await guest.sync.joinGroup(host.group.groupId!);
    }());
    async.elapse(const Duration(seconds: 5));
    expect(guest.group.isInGroup, isTrue);
    return (world, host, guest);
  }

  Iterable<String> measuredBy(List<String> routes, SimMember m) =>
      routes.where((route) => route.startsWith('${m.name} ') && route.contains('/GetUtcTime'));

  test('the paused group goes to waiting: the clock is measured within the fast pace, not 90 s on', () {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 16, 20)).run((async) {
      final (world, host, guest) = pair(async);
      unawaited(
        host.sync.setNewQueue(itemIds: [for (var i = 0; i < episodeCount; i++) 'ep$i'], playingItemPosition: 0),
      );
      async.elapse(const Duration(seconds: 15));
      unawaited(host.sync.requestPause());
      // Paused: the slow pace. Long enough that its own 90 s measurement
      // does not happen to fall in the window looked at below.
      async.elapse(const Duration(minutes: 3, seconds: 40));
      expect(host.group.groupState, SyncPlayGroupState.paused);

      final routes = debugRoutes = [];
      // A member's player stalls and the group waits for it - for as long as
      // that takes, with no StateUpdate to playing in between.
      host.socket!.deliver({
        'MessageType': 'SyncPlayGroupUpdate',
        'MessageId': world.server.newId(),
        'Data': {
          'GroupId': host.group.groupId,
          'Data': {'State': 'Waiting', 'Reason': 'Buffer'},
          'Type': 'StateUpdate',
        },
      });
      async.elapse(const Duration(milliseconds: 100));
      expect(host.group.groupState, SyncPlayGroupState.waiting);
      async.elapse(const Duration(seconds: 21));
      expect(
        measuredBy(routes, host),
        isNotEmpty,
        reason: 'measured at the fast pace once the group waits with others',
      );
      world.server.close();
    });
  });
}
