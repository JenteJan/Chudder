// The commands the system media session passes on - the notification, a
// headset, a car, and the media keys the app does not take itself - mean what
// the same keys mean in the player: play plays, pause pauses, and a headset's
// one button toggles. Each is written down.

import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/cast/cast_phone_hold.dart';

import 'syncplay_sim/sim_world.dart';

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

  /// A film playing for a while, past the grace that holds back a pause from
  /// outside, with the session's handler over it.
  void playing(void Function(FakeAsync async, SimMember phone, OutsideControls session, List<String> logged) check) {
    final logged = <String>[];
    final listening = Logger.root.onRecord.listen((record) {
      if (record.loggerName == 'Playback') logged.add(record.message);
    });
    FakeAsync(initialTime: DateTime.utc(2026, 12, 6)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final phone = SimMember(world, 'phone', Link.lan, prefs);
      phone.container.read(playBackModel.notifier).state = phone.lonelyModel(phone.firstEpisodes.first);
      async.elapse(const Duration(milliseconds: 100));
      final controls = phone.container.read(videoPlayerProvider);
      controls.play();
      async.elapse(const Duration(seconds: 3));
      check(async, phone, OutsideControls(controls), logged);
      world.server.close();
    });
    listening.cancel();
  }

  test('play while playing leaves it playing, and says so', () {
    playing((async, phone, session, logged) {
      expect(phone.sim.lastState.playing, isTrue);
      session.play();
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.playing, isTrue);
      expect(phone.container.read(playBackModel), isNotNull, reason: 'play stopped the film');
      expect(logged, contains('Media key: play (source: media session) → ignored, already playing'));
    });
  });

  test('pause pauses and play resumes', () {
    playing((async, phone, session, logged) {
      session.pause();
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.playing, isFalse);
      session.play();
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.playing, isTrue);
      expect(
        logged,
        containsAll([
          'Media key: pause (source: media session) → pausing',
          'Media key: play (source: media session) → resuming',
        ]),
      );
    });
  });

  test('a speed picked in the system is the one the app shows', () {
    playing((async, phone, session, logged) {
      final controls = phone.container.read(videoPlayerProvider);
      expect(controls.playbackState.value.systemActions, contains(MediaAction.setSpeed));
      session.setSpeed(1.5);
      async.elapse(const Duration(seconds: 1));
      expect(phone.container.read(playbackRateProvider), 1.5);
      session.setSpeed(9);
      async.elapse(const Duration(seconds: 1));
      expect(phone.container.read(playbackRateProvider), 3);
      // SyncPlay's own small steps are not the person's choice.
      controls.setSpeed(1.02);
      async.elapse(const Duration(seconds: 1));
      expect(phone.container.read(playbackRateProvider), 3);
    });
  });

  test("a Linux desktop's volume is the player's", () {
    playing((async, phone, session, logged) {
      dynamic answer;
      session.customAction('dbusVolume', {'value': 0.3}).then((value) => answer = value);
      async.elapse(const Duration(seconds: 1));
      expect(answer, 0.3);
      expect(phone.container.read(videoPlayerSettingsProvider).internalVolume, 30);
    });
  });

  for (final platform in TargetPlatform.values) {
    final printed = platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
    test('the skip lengths on the system\'s buttons: ${platform.name}', () {
      final before = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = before);
      final told = <(Duration, Duration)>[];
      final labels = SkipLabels(
        configure: (request) async => told.add((request.config.rewindInterval, request.config.fastForwardInterval)),
      );
      labels.show(back: const Duration(seconds: 10), forward: const Duration(seconds: 30));
      expect(told, isEmpty, reason: 'what they say already');
      labels.show(back: const Duration(seconds: 5), forward: const Duration(seconds: 20));
      labels.show(back: const Duration(seconds: 5), forward: const Duration(seconds: 20));
      expect(told, printed ? [(const Duration(seconds: 5), const Duration(seconds: 20))] : isEmpty);
    });
  }

  test("a headset's one button toggles", () {
    playing((async, phone, session, logged) {
      session.click(MediaButton.media);
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.playing, isFalse);
      session.click(MediaButton.media);
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.playing, isTrue);
    });
  });

  // Google TV's Assistant pauses the film when it is called up, and starts it
  // again when it goes: also with the person on the home screen by then.
  group('the app gone from the screen with the film paused', () {
    /// Paused from outside, then left; [body] goes on from there.
    void left(
      void Function(FakeAsync async, SimMember device, OutsideControls session, void Function(AppLifecycleState) goes)
      body, {
      bool television = true,
      bool inBackground = false,
    }) => playing((async, device, session, logged) {
      final binding = WidgetsBinding.instance;
      final controls = device.container.read(videoPlayerProvider);
      void goes(AppLifecycleState state) {
        binding.handleAppLifecycleStateChanged(state);
        controls.didChangeAppLifecycleState(state);
        async.elapse(const Duration(milliseconds: 50));
      }

      device.container.read(argumentsStateProvider.notifier).state = ArgumentsModel(
        htpcMode: television,
        leanBackMode: television,
      );
      device.container.read(videoPlayerSettingsProvider.notifier).setPlayVideoInBackground(inBackground);
      goes(AppLifecycleState.resumed);
      session.pause();
      async.elapse(const Duration(seconds: 1));
      goes(AppLifecycleState.paused);
      expect(device.sim.lastState.playing, isFalse);
      body(async, device, session, goes);
      goes(AppLifecycleState.resumed);
    });

    test('on a television a play, or the button, leaves it paused', () {
      left((async, device, session, goes) {
        session.play();
        async.elapse(const Duration(seconds: 1));
        expect(device.sim.lastState.playing, isFalse);
        session.click(MediaButton.media);
        async.elapse(const Duration(seconds: 10));
        expect(device.sim.lastState.playing, isFalse);
        goes(AppLifecycleState.resumed);
        async.elapse(const Duration(seconds: 1));
        expect(device.sim.lastState.playing, isFalse, reason: 'back long after, it waits as after any leaving');
        session.play();
        async.elapse(const Duration(seconds: 1));
        expect(device.sim.lastState.playing, isTrue, reason: 'one press plays it');
      });
    });

    test('back at once - it was only the Assistant over the film - it plays', () {
      left((async, device, session, goes) {
        session.play();
        async.elapse(const Duration(seconds: 1));
        goes(AppLifecycleState.resumed);
        async.elapse(const Duration(seconds: 1));
        expect(device.sim.lastState.playing, isTrue);
      });
    });

    test('back at once without a play, or with a pause after it, it stays paused', () {
      left((async, device, session, goes) {
        goes(AppLifecycleState.resumed);
        async.elapse(const Duration(seconds: 1));
        expect(device.sim.lastState.playing, isFalse);
        goes(AppLifecycleState.paused);
        session.play();
        session.pause();
        async.elapse(const Duration(seconds: 1));
        goes(AppLifecycleState.resumed);
        async.elapse(const Duration(seconds: 1));
        expect(device.sim.lastState.playing, isFalse);
      });
    });

    test('a phone, and a television meant to play on in the background, play', () {
      for (final television in [false, true]) {
        left(television: television, inBackground: television, (async, device, session, goes) {
          session.play();
          async.elapse(const Duration(seconds: 1));
          expect(device.sim.lastState.playing, isTrue);
        });
      }
    });
  });

  group('a film left paused', () {
    void leaves({
      required TargetPlatform on,
      required bool gone,
      bool pausedFirst = false,
      bool television = false,
      bool inBackground = false,
    }) => playing((async, device, session, logged) {
      debugDefaultTargetPlatformOverride = on;
      addTearDown(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);
      final binding = WidgetsBinding.instance;
      final controls = device.container.read(videoPlayerProvider);
      void goes(AppLifecycleState state) {
        binding.handleAppLifecycleStateChanged(state);
        controls.didChangeAppLifecycleState(state);
        async.elapse(const Duration(seconds: 3));
      }

      device.container.read(argumentsStateProvider.notifier).state = ArgumentsModel(
        htpcMode: television,
        leanBackMode: television,
      );
      device.container.read(videoPlayerSettingsProvider.notifier).setPlayVideoInBackground(inBackground);
      goes(AppLifecycleState.resumed);
      if (pausedFirst) {
        controls.pause();
        async.elapse(const Duration(seconds: 1));
      }
      goes(AppLifecycleState.paused);
      AudioProcessingState state() => controls.playbackState.value.processingState;
      expect(state() == AudioProcessingState.idle, gone);
      if (!gone) return;
      expect(controls.playbackState.value.controls, isEmpty);
      // The player's own news does not bring it back.
      async.elapse(const Duration(minutes: 1));
      expect(state(), AudioProcessingState.idle);
      goes(AppLifecycleState.resumed);
      expect(state(), isNot(AudioProcessingState.idle));
      expect(controls.playbackState.value.controls, contains(MediaControl.play));
      expect(device.container.read(playBackModel), isNotNull);
      controls.play();
      async.elapse(const Duration(seconds: 1));
      expect(device.sim.lastState.playing, isTrue);
      expect(controls.playbackState.value.playing, isTrue);
    });

    test('is not paused by the app coming to the front, only by it going', () {
      playing((async, device, session, logged) {
        final controls = device.container.read(videoPlayerProvider);
        void goes(List<AppLifecycleState> states) {
          for (final state in states) {
            WidgetsBinding.instance.handleAppLifecycleStateChanged(state);
            controls.didChangeAppLifecycleState(state);
          }
          async.elapse(const Duration(seconds: 1));
        }

        const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
        const back = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];
        goes([AppLifecycleState.resumed]);
        goes(away);
        expect(device.sim.lastState.playing, isFalse);
        // Started from outside with the app still away, as it opens.
        controls.play();
        async.elapse(const Duration(seconds: 1));
        goes(back);
        expect(device.sim.lastState.playing, isTrue);
        goes(away);
        expect(device.sim.lastState.playing, isFalse);
        goes(back);
      });
    });

    test('has no notification on a phone until the app is back', () {
      leaves(on: TargetPlatform.android, gone: true);
      leaves(on: TargetPlatform.android, gone: true, pausedFirst: true);
    });

    test('keeps its controls on a television and where a video may play on', () {
      leaves(on: TargetPlatform.android, gone: false, pausedFirst: true, television: true);
      leaves(on: TargetPlatform.android, gone: false, pausedFirst: true, inBackground: true);
      leaves(on: TargetPlatform.windows, gone: false, pausedFirst: true);
    });
  });

  test('the skips move the film', () {
    playing((async, phone, session, logged) {
      phone.sim.lastState = phone.sim.lastState.update(position: const Duration(minutes: 5));
      session.fastForward();
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.position.inSeconds, closeTo(331, 1.5));
      expect(logged, contains('Media key: fast forward (source: media session) → seeking forward'));
    });
  });

  test('a held fast-forward key moves on by every press, not by those that had landed', () {
    playing((async, phone, session, logged) {
      phone.sim.lastState = phone.sim.lastState.update(position: const Duration(minutes: 5));
      // A remote's key repeat: a press every 50 ms, quicker than a seek lands.
      for (var i = 0; i < 6; i++) {
        session.fastForward();
        async.elapse(const Duration(milliseconds: 50));
      }
      async.elapse(const Duration(seconds: 2));
      // Six steps of 30 s, counted from where the run was heading each time.
      expect(phone.sim.lastState.position.inSeconds, closeTo(300 + 6 * 30, 3));
    });
  });
}
