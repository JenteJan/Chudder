// The shortest histories the fuzzer found each bug with, kept. Seeds matter:
// they decide the network's timing.
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/settings/syncplay_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'sim_scenarios.dart';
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

  for (final enabled in [false, true]) {
    test('a member leaves with pause on disconnect set to $enabled', () {
      late SimWorld world;
      final outcome = runScenario(
        const Scenario(8, Start.createdWhilePlaying, [Link.lan, Link.lan, Link.lan], 0, 2700, [
          Step(6000, 2, Act.leaveForGood, 0),
        ]),
        prefs,
        prepare: (w) {
          world = w;
          w.members.first.container.read(syncPlaySettingsProvider.notifier).update(
                (s) => s.copyWith(pauseOnDisconnect: enabled),
              );
        },
      );
      expect(outcome.problems, isEmpty);
      expect(world.server.groups.values.single.type.name, enabled ? 'paused' : 'playing');
    });
  }

  // Real web found this one: a Pause a few milliseconds behind the resume it
  // cancels, while the play was waiting for the audio focus.
  test('a pause overtakes a play still on its way', () {
    FakeAsync(initialTime: DateTime.utc(2026, 10, 31)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final m = SimMember(world, 'm0', Link.lan, prefs);
      final model = m.lonelyModel(m.firstEpisodes.first);
      m.container.read(playBackModel.notifier).state = model;
      async.elapse(const Duration(milliseconds: 100));
      final controls = m.container.read(videoPlayerProvider);
      m.sim.lastState = m.sim.lastState.update(playing: false);

      controls.play();
      controls.pause();
      async.elapse(const Duration(seconds: 1));

      expect(m.sim.lastState.playing, isFalse);
      world.server.close();
    });
  });

  test('the next episode in a group is not held up by the list of the whole show, which the group has', () {
    late SimWorld world;
    final outcome = runScenario(
      const Scenario(8, Start.createdThenQueued, [Link.lan, Link.wan], 0, 0, [
        Step(6000, 0, Act.next, 0),
        Step(12000, 0, Act.next, 0),
      ]),
      prefs,
      prepare: (w) => world = w,
    );
    expect(outcome.problems, isEmpty);
    final joined = world.members.last;
    expect(joined.model?.item.id, 'ep3');
    expect(joined.model?.queue.map((item) => item.id), ['ep0', 'ep1', 'ep2', 'ep3', 'ep4', 'ep5']);
    expect(joined.showsListed, 1, reason: 'as it joined');
  });

  test('the items of a long group queue are fetched once, whatever is added meanwhile', () {
    final asked = debugRoutes = <String>[];
    addTearDown(() => debugRoutes = null);
    FakeAsync(initialTime: DateTime.utc(2026, 12, 25)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final m = SimMember(world, 'm0', Link.bad, prefs);
      world.members.add(m);
      final ids = [for (var i = 0; i < 300; i++) 'ep$i'];
      () async {
        await m.sync.connect();
        await m.sync.createGroup('sim');
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await m.sync.setNewQueue(itemIds: ids, playingItemPosition: 0, startPositionTicks: 0);
      }();
      // Something added every so often, while the first items are on their way.
      for (var i = 0; i < 20; i++) {
        async.elapse(const Duration(milliseconds: 250));
        for (final group in world.server.groups.values) {
          if (group.info()['State'] != 'Idle') group.queueItems(m.session, ['ep${300 + i}']);
        }
      }
      async.elapse(const Duration(seconds: 10));

      expect(m.model?.queue.length, greaterThan(300));
      final fetched = [
        for (final route in asked)
          if (Uri.parse(route.split(' ').last) case final uri when uri.path.endsWith('/Items'))
            for (final value in uri.queryParametersAll['ids'] ?? const <String>[]) ...value.split(','),
      ];
      expect(fetched, hasLength(fetched.toSet().length), reason: 'none asked for twice');
      expect(m.model?.queue.length, world.server.groups.values.single.queueLength);
      world.server.close();
    });
  });

  void history(String name, Scenario scenario) {
    test(name, () {
      expect(runScenario(scenario, prefs).problems, isEmpty);
    });
  }

  // 2026-12-08: a subtitle file's pick never came back, and the load of the
  // member who started the film waited for it before saying Ready. The
  // group was started by a press of play and that member stayed paused,
  // every resume held for a load that never ended.
  for (final (name, start, pressPlay) in [
    ('started by the group', Start.createdThenQueued, false),
    ('started by a press of play', Start.createdThenQueued, true),
    ('joined while playing', Start.createdWhilePlaying, false),
  ]) {
    test('a subtitle pick that never finishes does not keep a member out ($name)', () {
      final outcome = runScenario(
        Scenario(8, start, const [Link.lan, Link.lan], 0, 2700, [
          if (pressPlay) const Step(4500, 0, Act.play, 0),
        ]),
        prefs,
        keepTrace: true,
        prepare: (world) {
          for (final m in world.members) {
            m.sim.subtitlePickHangs = true;
          }
        },
      );
      expect(outcome.problems, isEmpty, reason: outcome.trace.join('\n'));
    });
  }

  history(
    'a group Stop closes every player and the group shows as stopped',
    const Scenario(0, Start.createdWhilePlaying, [Link.lan, Link.lan, Link.lan], 0, 2700, [
      Step(4000, 0, Act.groupStop, 0),
    ]),
  );
  history(
    'a member back after a Stop it missed closes its player',
    const Scenario(169, Start.createdWhilePlaying, [Link.lan, Link.lan, Link.lan], 0, 2700, [
      Step(4000, 0, Act.dropSocket, 3000),
      Step(4050, 1, Act.groupStop, 0),
    ]),
  );
  history(
    'a load under way when the group stops does not leave a player',
    const Scenario(3, Start.createdThenQueued, [Link.lan, Link.bad], 0, 2700, [
      Step(4000, 0, Act.slowLoad, 5000),
      Step(4050, 1, Act.loneEpisode, 4),
      Step(4650, 1, Act.groupStop, 0),
    ]),
  );
  history(
    'a Stop does not go off after what was started next',
    const Scenario(900069, Start.createdThenQueued, [Link.bad, Link.lan, Link.bad], -118, 2700, [
      Step(5559, 2, Act.dropSocket, 800),
      Step(6924, 1, Act.groupStop, 0),
    ]),
  );
  history(
    'play pressed as the group stops starts it again for everyone',
    const Scenario(901112, Start.createdWhilePlaying, [Link.lan, Link.bad], 0, 2700, [
      Step(3077, 0, Act.groupStop, 0),
      Step(3499, 1, Act.play, 0),
    ]),
  );
  history(
    'a load queued behind another is dropped when the group stops',
    const Scenario(900412, Start.createdWhilePaused, [Link.lan, Link.bad], 2300, 0, [
      Step(9043, 0, Act.next, 0),
      Step(10099, 1, Act.previous, 0),
      Step(10457, 0, Act.groupStop, 0),
    ]),
  );
  history(
    'something started after a Stop plays for everyone',
    const Scenario(4, Start.createdWhilePlaying, [Link.lan, Link.wan], 0, 2700, [
      Step(4000, 0, Act.groupStop, 0),
      Step(7000, 1, Act.loneEpisode, 4),
    ]),
  );
  history(
    'a Pause ahead of the state saying so is not undone by the recovery',
    pairScenario(35810),
  );
  history(
    'a seek does not land on the file after it',
    const Scenario(701006, Start.createdThenQueued, [Link.lan, Link.lan, Link.lan], -118, 2700, [
      Step(3098, 2, Act.seek, 1264),
      Step(3246, 2, Act.previous, 0),
      Step(3680, 2, Act.pause, 0),
    ]),
  );
  history(
    'the group changes item twice while a member still loads',
    const Scenario(156, Start.createdWhilePlaying, [Link.wan, Link.bad], -118, 2700, [
      Step(3865, 0, Act.loneEpisode, 2),
      Step(3921, 0, Act.previous, 0),
    ]),
  );
  history(
    'a load the group has left does not say Ready',
    const Scenario(157, Start.createdWhilePlaying, [Link.lan, Link.bad], -118, 2700, [
      Step(3122, 0, Act.previous, 0),
      Step(4048, 1, Act.loneEpisode, 5),
    ]),
  );
  history(
    'previous and next in quick succession over a slow link',
    const Scenario(100216, Start.createdThenQueued, [Link.lan, Link.bad], 2300, 2700, [
      Step(4265, 0, Act.previous, 0),
      Step(4776, 0, Act.next, 0),
    ]),
  );
  history(
    'a held resume is carried out after a rejoin and a new queue',
    const Scenario(100089, Start.createdThenQueued, [Link.bad, Link.lan, Link.lan], -118, 0, [
      Step(3993, 1, Act.leaveAndRejoin, 500),
      Step(4957, 1, Act.loneEpisode, 5),
    ]),
  );
  history(
    'a group paused past the end of the item does not chase its own tail',
    const Scenario(100986, Start.createdWhilePlaying, [Link.lan, Link.lan, Link.bad], -118, 2700, [
      Step(15812, 1, Act.seekNearEnd, 0),
      Step(21962, 2, Act.pause, 0),
      Step(28127, 0, Act.leaveAndRejoin, 500),
    ]),
  );
  history(
    'a member leaving a paused wait does not leave the others showing it',
    const Scenario(200484, Start.createdWhilePaused, [Link.lan, Link.bad], 2300, 2700, [
      Step(3587, 1, Act.leaveForGood, 0),
    ]),
  );
  history(
    'a queue handed to a player already on the item reaches it',
    const Scenario(400006, Start.playingThenHandedQueue, [Link.lan, Link.lan], 0, 0, []),
  );
  history(
    'a player closed during a load and reopened at once finds the group',
    const Scenario(400037, Start.playingThenHandedQueue, [Link.lan, Link.lan], 0, 0, [
      Step(6533, 1, Act.loneEpisode, 0),
      Step(6817, 0, Act.closePlayer, 0),
      Step(6958, 0, Act.reopenPlayer, 0),
    ]),
  );
}
