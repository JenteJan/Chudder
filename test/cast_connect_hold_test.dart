// Connecting to a cast device takes seconds. The phone holds still meanwhile:
// it used to play on aloud behind the "connecting" screen until the TV had
// taken over - also right after a cast was stopped and the phone had just
// picked the film back up.

import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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

  /// A phone playing an episode; [check] runs with its controls.
  void playing(void Function(FakeAsync async, SimMember phone, MediaControlsWrapper controls) check) {
    FakeAsync(initialTime: DateTime.utc(2026, 11, 29)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final phone = SimMember(world, 'phone', Link.lan, prefs);
      phone.container.read(playBackModel.notifier).state = phone.lonelyModel(phone.firstEpisodes.first);
      async.elapse(const Duration(milliseconds: 100));
      final controls = phone.container.read(videoPlayerProvider);
      phone.sim.lastState = phone.sim.lastState.update(playing: true);
      check(async, phone, controls);
      world.server.close();
    });
  }

  test('a connect pauses what plays here, and its end does not start it again', () {
    playing((async, phone, controls) {
      controls.holdForCastConnect(true);
      async.elapse(const Duration(milliseconds: 100));
      expect(phone.sim.lastState.playing, isFalse, reason: 'held while connecting');
      controls.holdForCastConnect(false);
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.playing, isFalse, reason: 'a failed or finished connect leaves it paused');
    });
  });

  test('nothing playing: a connect changes nothing', () {
    playing((async, phone, controls) {
      phone.sim.lastState = phone.sim.lastState.update(playing: false);
      controls.holdForCastConnect(true);
      async.elapse(const Duration(milliseconds: 100));
      expect(phone.sim.lastState.playing, isFalse);
      controls.holdForCastConnect(false);
    });
  });
}
