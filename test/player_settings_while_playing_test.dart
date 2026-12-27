// The settings the player is made with - hardware acceleration, libass, the
// buffer - changed while something plays: it plays on, and the next player
// is made with them.

import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'syncplay_sim/sim_world.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  test('changed in the settings, a film playing minimised plays on', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    FakeAsync(initialTime: DateTime.utc(2026, 12, 27)).run((async) {
      final world = SimWorld(Random(3), prefs);
      final pc = SimMember(world, 'pc', Link.lan, prefs);
      world.members.add(pc);
      async.elapse(const Duration(milliseconds: 100));
      unawaited(pc.player.loadPlaybackItem(pc.lonelyModel(pc.firstEpisodes.first), Duration.zero, openFullScreen: true));
      async.elapse(const Duration(seconds: 5));
      expect(pc.sim.lastState.playing, isTrue);

      final settings = pc.container.read(videoPlayerSettingsProvider.notifier);
      settings.setHardwareAccel(false);
      settings.setUseLibass(true);
      settings.setBufferSize(64);
      async.elapse(const Duration(seconds: 5));
      expect(pc.container.read(playBackModel)?.item.id, pc.firstEpisodes.first.id);
      expect(pc.sim.lastState.playing, isTrue);
      expect(pc.container.read(videoPlayerSettingsProvider).bufferSize, 64);
      world.server.close();
    });
  });
}
