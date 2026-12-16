// A dropped connection - a blip, or the server's nightly restart - against the
// simulated server: what the member is told, and what goes into the log.
import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/syncplay/syncplay_group_gone.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'sim_world.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  late SharedPreferences prefs;
  final warnings = <String>[];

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
    });
  });

  setUp(warnings.clear);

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
}
