// Windows' media session is told what changed - a pause, a jump - at once,
// and the place in the film every few seconds, not at every frame.

import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smtc_windows/smtc_windows.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/windows_thumbnail_controls.dart';

import 'syncplay_sim/sim_world.dart';

class _Taskbar implements WindowsThumbnailControls {
  bool shown = false;

  @override
  Future<void> show({required bool playing}) async => shown = true;

  @override
  Future<void> hide() async => shown = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session implements SMTCWindows {
  final places = <Duration>[];
  final statuses = <PlaybackStatus>[];
  bool on = false;
  bool titled = false;

  @override
  Future<void> setPosition(Duration position) async => places.add(position);

  @override
  Future<void> setPlaybackStatus(PlaybackStatus status) async => statuses.add(status);

  @override
  Future<void> enableSmtc() async => on = true;

  @override
  Future<void> disableSmtc() async => on = false;

  @override
  Future<void> updateMetadata(MusicMetadata metadata) async => titled = true;

  @override
  Future<void> clearMetadata() async => titled = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  test('the place now and then, a pause and a jump at once', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    FakeAsync(initialTime: DateTime.utc(2026, 12, 25, 20)).run((async) {
      final world = SimWorld(Random(3), prefs);
      final member = SimMember(world, 'pc', Link.lan, prefs);
      world.members.add(member);
      final controls = member.container.read(videoPlayerProvider);
      final session = controls.smtc = _Session();
      async.elapse(const Duration(milliseconds: 100));
      unawaited(
        member.player.loadPlaybackItem(
          member.lonelyModel(member.firstEpisodes.first),
          Duration.zero,
          openFullScreen: true,
        ),
      );
      async.elapse(const Duration(seconds: 5));
      expect(member.sim.lastState.playing, isTrue);
      expect(session.statuses.last, PlaybackStatus.playing);

      session.places.clear();
      session.statuses.clear();
      async.elapse(const Duration(seconds: 30));
      expect(session.places.length, inInclusiveRange(5, 7));
      expect(session.statuses.toSet(), {PlaybackStatus.playing});

      session.places.clear();
      unawaited(controls.seek(const Duration(minutes: 10)));
      async.elapse(const Duration(seconds: 1));
      expect(session.places, isNotEmpty);
      expect(session.places.last, greaterThan(const Duration(minutes: 9)));

      session.statuses.clear();
      unawaited(controls.pause());
      async.elapse(const Duration(seconds: 1));
      expect(session.statuses.last, PlaybackStatus.paused);
      unawaited(controls.play());
      async.elapse(const Duration(seconds: 1));
      expect(session.statuses.last, PlaybackStatus.playing);
      world.server.close();
    });
  });

  test('with media controls off Windows hears nothing, and the switch works while a film plays', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    FakeAsync(initialTime: DateTime.utc(2026, 12, 25, 20)).run((async) {
      final world = SimWorld(Random(3), prefs);
      final member = SimMember(world, 'pc', Link.lan, prefs);
      world.members.add(member);
      final settings = member.container.read(clientSettingsProvider.notifier)..setMediaKeys(false);
      final controls = member.container.read(videoPlayerProvider);
      final session = controls.smtc = _Session();
      final taskbar = controls.thumbnailControls = _Taskbar();
      async.elapse(const Duration(milliseconds: 100));
      unawaited(
        member.player.loadPlaybackItem(
          member.lonelyModel(member.firstEpisodes.first),
          Duration.zero,
          openFullScreen: true,
        ),
      );
      async.elapse(const Duration(seconds: 10));
      expect(member.sim.lastState.playing, isTrue);
      expect((session.on, session.titled, taskbar.shown), (false, false, false));
      expect(session.statuses, isNot(contains(PlaybackStatus.playing)));
      expect(session.places, isEmpty);

      settings.setMediaKeys(true);
      async.elapse(const Duration(seconds: 1));
      expect((session.on, session.titled, session.statuses.last), (true, true, PlaybackStatus.playing));
      expect(taskbar.shown, isTrue);

      settings.setMediaKeys(false);
      async.elapse(const Duration(seconds: 1));
      session.statuses.clear();
      async.elapse(const Duration(seconds: 10));
      expect((session.on, session.titled, taskbar.shown), (false, false, false));
      expect(session.statuses, isEmpty);
      expect(member.sim.lastState.playing, isTrue, reason: 'the film goes on');
      world.server.close();
    });
  });

  test("the taskbar's Stop stops, with an episode to go on to on screen as well", () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    FakeAsync(initialTime: DateTime.utc(2026, 12, 25, 20)).run((async) {
      final world = SimWorld(Random(3), prefs);
      final member = SimMember(world, 'pc', Link.lan, prefs);
      world.members.add(member);
      unawaited(
        member.player.loadPlaybackItem(
          member.lonelyModel(member.firstEpisodes.first),
          Duration.zero,
          openFullScreen: true,
        ),
      );
      async.elapse(const Duration(seconds: 5));
      var wentOn = false;
      member.container.read(nextUpPlayNowProvider.notifier).state = () => wentOn = true;
      member.container.read(videoPlayerProvider).thumbnailControls.onStop();
      async.elapse(const Duration(seconds: 2));
      expect(wentOn, isFalse);
      expect(member.container.read(playBackModel), isNull);
      world.server.close();
    });
  });
}
