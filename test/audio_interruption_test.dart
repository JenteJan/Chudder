// Another app's sound over what plays here, and headphones pulled out: the
// app's own player pauses as Android's own player does for itself, and goes
// on after a call - unless someone touched it meanwhile, or nobody sees it.

import 'dart:async';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'syncplay_sim/sim_world.dart';

/// Android's own player, which takes the audio focus itself.
class _OwnFocus extends SimPlayer {
  _OwnFocus() : super(Random(2));

  @override
  bool get takesAudioFocus => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  final call = AudioInterruptionEvent(true, AudioInterruptionType.pause);
  final callOver = AudioInterruptionEvent(false, AudioInterruptionType.pause);
  final otherApp = AudioInterruptionEvent(true, AudioInterruptionType.unknown);

  /// A film that has only just started on a phone.
  void playing(
    void Function(SimPlayer player, MediaControlsWrapper controls, void Function(Future<void> Function()) go) check, {
    SimPlayer? player,
  }) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 27)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final phone = SimMember(world, 'phone', Link.lan, prefs);
      world.members.add(phone);
      final controls = phone.container.read(videoPlayerProvider);
      async.elapse(const Duration(milliseconds: 100));
      if (player != null) controls.debugPlayer = player;
      void go(Future<void> Function() act) {
        unawaited(act());
        async.elapse(const Duration(milliseconds: 500));
      }

      phone.container.read(playBackModel.notifier).state = phone.lonelyModel(phone.firstEpisodes.first);
      go(controls.play);
      final used = player ?? phone.sim;
      expect(used.lastState.playing, isTrue);
      check(used, controls, go);
      world.server.close();
    });
  }

  test('a call pauses, and it plays on after', () {
    playing((player, controls, go) {
      go(() => controls.audioInterrupted(call));
      expect(player.lastState.playing, isFalse);
      go(() => controls.audioInterrupted(callOver));
      expect(player.lastState.playing, isTrue);
    });
  });

  test('another app that starts to play pauses it for good', () {
    playing((player, controls, go) {
      go(() => controls.audioInterrupted(otherApp));
      expect(player.lastState.playing, isFalse);
      go(() => controls.audioInterrupted(callOver));
      expect(player.lastState.playing, isFalse);
    });
  });

  test('a short sound over it does not', () {
    playing((player, controls, go) {
      go(() => controls.audioInterrupted(AudioInterruptionEvent(true, AudioInterruptionType.duck)));
      expect(player.lastState.playing, isTrue);
    });
  });

  test('headphones pulled out pause it, and nothing starts it again', () {
    playing((player, controls, go) {
      go(controls.audioBecameNoisy);
      expect(player.lastState.playing, isFalse);
      go(() => controls.audioInterrupted(callOver));
      expect(player.lastState.playing, isFalse);
    });
  });

  test('paused by hand during the call, it stays paused', () {
    playing((player, controls, go) {
      go(() => controls.audioInterrupted(call));
      go(controls.play);
      go(controls.pause);
      go(() => controls.audioInterrupted(callOver));
      expect(player.lastState.playing, isFalse);
    });
  });

  test('already paused, a call does not start it', () {
    playing((player, controls, go) {
      go(controls.pause);
      go(() => controls.audioInterrupted(call));
      go(() => controls.audioInterrupted(callOver));
      expect(player.lastState.playing, isFalse);
    });
  });

  test('a film the app was left with does not play on unseen', () {
    playing((player, controls, go) {
      go(() => controls.audioInterrupted(call));
      WidgetsBinding.instance.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      go(() => controls.audioInterrupted(callOver));
      expect(player.lastState.playing, isFalse);
    });
  });

  test('a player that takes the sound itself is left to it', () {
    playing(player: _OwnFocus(), (player, controls, go) {
      go(() => controls.audioInterrupted(call));
      go(controls.audioBecameNoisy);
      expect(player.lastState.playing, isTrue);
    });
  });
}
