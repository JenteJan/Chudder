// The group's next item set up ahead near the end of the one playing: used
// when it is what the group goes on to, dropped in every other case, and
// never noticed by the group.
import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'sim_scenarios.dart';
import 'sim_server.dart';
import 'sim_world.dart';

/// A minute and a half before the end, where the next item is due.
const _nearTheEnd = Step(5000, 0, Act.seek, 1710);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  late SharedPreferences prefs;
  late SimWorld world;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  /// Plays episode 1 in a group of two up to near its end, and does [then] at
  /// [atMs]. The group has nothing to go wrong with.
  DateTime play({
    int atMs = 12000,
    void Function(SimMember first, SimGroup group)? then,
    void Function(SimWorld world)? prepare,
    List<Step> steps = const [_nearTheEnd],
    List<Link> links = const [Link.lan, Link.bad],
    int untilMs = 13000,
  }) {
    late DateTime switchedAt;
    final outcome = runScenario(
      // The last step only keeps the run going for as long as it should.
      Scenario(8, Start.createdThenQueued, links, 0, 0, [...steps, Step(untilMs, 0, Act.reopenPlayer, 0)]),
      prefs,
      keepTrace: true,
      prepare: (w) {
        world = w;
        prepare?.call(w);
        Timer(Duration(milliseconds: atMs), () {
          switchedAt = clock.now();
          then?.call(w.members.first, w.server.groups.values.single);
        });
      },
    );
    expect(outcome.problems, isEmpty, reason: outcome.trace.join('\n'));
    return switchedAt;
  }

  void next(SimMember m, SimGroup group) => group.stepItem(m.session, 1, group.playingPlaceId, 'NextItem');

  Iterable<String> builtAfter(SimMember m, DateTime at) =>
      m.builds.where((build) => !build.at.isBefore(at)).map((build) => build.itemId);

  for (final serverModels in [false, true]) {
    test('the switch asks nothing of the server${serverModels ? ', with the app\'s own models' : ''}', () {
      final at = play(
        then: next,
        prepare: (w) {
          for (final m in w.members) {
            m.serverModels = serverModels;
          }
        },
      );
      for (final m in world.members) {
        expect(m.model?.item.id, 'ep2');
        expect(m.model?.nextVideo?.id, 'ep3');
        expect(m.builds.where((build) => build.itemId == 'ep2'), hasLength(1), reason: 'set up once');
        expect(builtAfter(m, at), isEmpty);
      }
      expect(
        world.routes.where((r) => !r.at.isBefore(at) && r.route.contains('/Items/ep2')),
        isEmpty,
      );
    });
  }

  test('an episode that runs out goes on with what was set up', () {
    play(steps: const [Step(5000, 0, Act.seek, 1780)], untilMs: 40000);
    for (final m in world.members) {
      expect(m.model?.item.id, 'ep2');
      final build = m.builds.singleWhere((build) => build.itemId == 'ep2');
      final step = world.routes.firstWhere((r) => r.route.endsWith('/NextItem'));
      expect(build.at.isBefore(step.at), isTrue);
    }
  });

  test('setting up says nothing to the group and changes nothing in it', () {
    late DateTime from;
    late String before;
    String standing() => json.encode([
          for (final group in world.server.groups.values) [group.type.name, group.playingPlaceId, group.queueLength],
          for (final m in world.members) [m.model?.item.id, m.sim.running, m.group.groupState.name],
        ]);
    final frames = <String>[];
    var watching = false;
    play(
      steps: const [],
      then: (m, group) {
        from = clock.now();
        before = standing();
        watching = true;
        for (final member in world.members) {
          final send = member.session.send;
          member.session.send = (frame) {
            if (watching) frames.add(json.encode(frame));
            send(frame);
          };
        }
        m.sync.prepareNext();
        m.sync.prepareNext();
        Timer(const Duration(seconds: 5), () {
          watching = false;
          expect(standing(), before);
        });
      },
    );
    final m = world.members.first;
    expect(m.builds.where((build) => build.itemId == 'ep2'), hasLength(1));
    final sent = world.routes
        .where((r) => !r.at.isBefore(from) && r.at.difference(from) < const Duration(seconds: 5))
        .map((r) => r.route)
        .where((route) => route.contains('/SyncPlay/') && !route.endsWith('/SyncPlay/Ping'));
    expect(sent, isEmpty);
    expect(frames, isEmpty);
  });

  test('a source the server would have to open is not opened ahead, and plays the usual way', () {
    final at = play(
      then: next,
      prepare: (w) {
        w.mediaSource = {'RequiresOpening': true};
        for (final m in w.members) {
          m.serverModels = true;
        }
      },
    );
    for (final m in world.members) {
      expect(m.model?.item.id, 'ep2');
      expect(builtAfter(m, at), ['ep2']);
    }
    for (final r in world.routes.where((r) => r.route.endsWith('/ep2/PlaybackInfo'))) {
      expect(r.body['AutoOpenLiveStream'], !r.at.isBefore(at));
    }
  });

  // Longer with --dart-define=FUZZ_RUNS=, as the other random runs.
  test('random histories near the end of an episode settle', () {
    const runs = int.fromEnvironment('FUZZ_RUNS', defaultValue: 20);
    const from = int.fromEnvironment('FUZZ_FROM', defaultValue: 1);
    var used = 0;
    final failed = <String>[];
    for (var seed = from; seed < from + runs; seed++) {
      final random = Scenario.random(seed);
      final outcome = runScenario(
        Scenario(seed, Start.createdThenQueued, random.links, random.skewMs, random.overrunMs, [
          const Step(3500, 0, Act.seek, 1700),
          for (final step in random.steps) Step(step.atMs + 3000, step.member, step.act, step.arg),
        ]),
        prefs,
        keepTrace: true,
      );
      if (outcome.trace.any((line) => line.contains('model prepared ahead'))) used++;
      if (outcome.failed) failed.add('${outcome.problems}\n${outcome.scenario}');
    }
    // ignore: avoid_print
    print('$runs runs, $used of them went on with an item set up ahead');
    expect(failed, isEmpty, reason: failed.join('\n'));
    expect(used, greaterThan(0));
  }, timeout: const Timeout(Duration(hours: 1)));

  group('set up again the usual way when', () {
    void dropped(
      String name,
      void Function(SimMember m, SimGroup group) then, {
      String item = 'ep2',
      Duration? start = Duration.zero,
      void Function(SimWorld world)? prepare,
      int atMs = 12000,
      List<Step> steps = const [_nearTheEnd],
    }) {
      test(name, () {
        final at = play(then: then, prepare: prepare, atMs: atMs, steps: steps, untilMs: atMs + 1000);
        final m = world.members.first;
        expect(m.builds.any((build) => build.itemId == 'ep2' && build.at.isBefore(at)), isTrue, reason: 'was set up');
        expect(m.model?.item.id, item);
        final again = m.builds.lastWhere((build) => build.itemId == item);
        expect(again.at.isBefore(at), isFalse);
        if (start != null) expect(again.startPosition, start);
      });
    }

    const all = ['ep0', 'ep1', 'ep2', 'ep3', 'ep4', 'ep5'];
    dropped('another item is picked', (m, group) => group.play(m.session, all, 4, 0), item: 'ep4');
    dropped('the item is started from where it was left', (m, group) => group.play(m.session, all, 2, 300 * ticksPerSecond),
        start: const Duration(minutes: 5));
    dropped('the queue is made anew', (m, group) => group.play(m.session, all.reversed.toList(), 3, 0));
    dropped('what came next is taken out', (m, group) {
      group.removeNext(m.session);
      next(m, group);
    }, item: 'ep3');
    dropped('the group went elsewhere first', (m, group) {
      group.stepItem(m.session, -1, group.playingPlaceId, 'PreviousItem');
      Timer(const Duration(seconds: 3), () => next(m, group));
      Timer(const Duration(seconds: 6), () => next(m, group));
    });
    dropped('the languages changed', (m, group) {
      m.container.read(languagePreferencesProvider.notifier).setAskToRemember(false);
      next(m, group);
    });
    dropped('the quality changed', (m, group) {
      final settings = m.container.read(videoPlayerSettingsProvider.notifier);
      settings.state = settings.state.copyWith(maxHomeBitrate: Bitrate.b40Mbps);
      next(m, group);
    });
    dropped('the server had no answer', next, prepare: (w) {
      Timer(const Duration(milliseconds: 4900), () => w.members.first.buildsToFail = 1);
    });
    dropped('it was a while ago', next, atMs: 20 * 60000, steps: const [_nearTheEnd, Step(8000, 0, Act.pause, 0)]);
    dropped('this member missed the switch and finds the group further on', (m, group) {
      m.dropSocket(const Duration(seconds: 8));
      next(world.members.last, group);
    }, start: null);
    dropped('this member left the group in between', (m, group) {
      unawaited(m.sync.leaveGroup().then((_) async {
        next(world.members.last, group);
        await m.sync.joinGroup(group.groupId);
      }));
    });
  });
}
