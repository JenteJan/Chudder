// The commands the system media session passes on - the notification, a
// headset, a car, and the media keys the app does not take itself - mean what
// the same keys mean in the player: play plays, pause pauses, and a headset's
// one button toggles. Each is written down.

import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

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
