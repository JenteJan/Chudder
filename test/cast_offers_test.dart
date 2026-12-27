// What a cast device can't do is not offered, nor said to be done: a speed on
// one that knows none, a subtitle file that is on this device only, the sound
// picked away.

import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'syncplay_sim/sim_world.dart';

class _Here extends SimPlayer {
  _Here() : super(Random(5));

  final speeds = <double>[];

  @override
  Future<void> setSpeed(double speed) async => speeds.add(speed);
}

class _Tv extends _Here implements RemotePlayer {
  _Tv({this.supportsPlaybackRate = false});

  @override
  final bool supportsPlaybackRate;

  final picked = <int?>[];
  int? volume;

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    picked.add(model?.index);
    return model?.index ?? -1;
  }

  @override
  String get deviceName => 'TV';

  @override
  bool get reportsOwnProgress => false;

  @override
  int? get remoteVolumeLevel => volume;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => unknownVolumeControl;

  @override
  bool get canLeavePlaying => false;

  @override
  bool? get transcoding => null;

  @override
  Future<void> leave() async {}
}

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

  void cast(_Tv tv, void Function(FakeAsync async, SimMember pc, _Here here, MediaControlsWrapper controls) body) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 27)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final pc = SimMember(world, 'pc', Link.lan, prefs);
      final controls = pc.container.read(videoPlayerProvider);
      final here = _Here();
      controls.setup(here);
      pc.container.read(playBackModel.notifier).state = pc.lonelyModel(pc.firstEpisodes.first);
      async.elapse(const Duration(seconds: 1));
      pc.container.read(playbackRateProvider.notifier).state = 1.5;
      here.speeds.clear();
      controls.startCasting(tv);
      async.elapse(const Duration(seconds: 3));
      expect(controls.isCasting, isTrue);
      body(async, pc, here, controls);
      world.server.close();
    });
  }

  test('a television without speeds: 1x is what is said, and no key changes it', () {
    final tv = _Tv();
    cast(tv, (async, pc, here, controls) {
      double shown() => pc.container.read(playbackRateProvider);
      expect(shown(), 1);
      expect(here.speeds, [1], reason: 'what plays on after the cast goes by the same number');
      pc.container.read(videoPlayerSettingsProvider.notifier).steppedSpeed(0.25);
      expect(shown(), 1);
      expect(tv.speeds, isEmpty);
    });
  });

  test('one that has them goes on at the speed chosen', () {
    final tv = _Tv(supportsPlaybackRate: true);
    cast(tv, (async, pc, here, controls) {
      expect(pc.container.read(playbackRateProvider), 1.5);
      expect(tv.speeds, [1.5]);
    });
  });

  // In real time: a subscription given up answers outside of a faked zone.
  test('back on this device: its own volume, at the speed shown', () async {
    final world = SimWorld(Random(1), prefs);
    final pc = SimMember(world, 'pc', Link.lan, prefs);
    final controls = pc.container.read(videoPlayerProvider);
    final settings = pc.container.read(videoPlayerSettingsProvider.notifier);
    double shown() => pc.container.read(videoPlayerSettingsProvider).internalVolume;
    double kept() => pc.container.read(sharedUtilityProvider).videoPlayerSettings.internalVolume;
    final here = _Here();
    await controls.setup(here);
    settings.setVolume(80);
    pc.container.read(playbackRateProvider.notifier).state = 1.5;

    await controls.startCasting(_Tv()..volume = 12);
    expect(shown(), 12, reason: 'the television\'s, as it says');
    expect(kept(), 80, reason: 'closed now, the app comes back at its own');
    // Muted there, and on to another television.
    settings.toggleMute();
    await controls.setup(_Tv(supportsPlaybackRate: true)..volume = 50);
    expect(shown(), 50);

    // The next episode sets the usual speed.
    here.speeds.clear();
    await controls.stopCasting();
    expect(shown(), 80);
    expect(kept(), 80);
    expect(here.speeds, [1]);
    settings.toggleMute();
    settings.toggleMute();
    expect(shown(), 80, reason: 'not what the television was muted at');
    world.server.close();
  });

  test('a subtitle file of this device is off on the television', () {
    final tv = _Tv();
    cast(tv, (async, pc, here, controls) {
      tv.picked.clear();
      final local = SubStreamModel.no().copyWith(index: -1001);
      controls.setSubtitleTrack(local, pc.container.read(playBackModel)!);
      async.flushMicrotasks();
      expect(tv.picked, [-1]);
      expect(controls.shownSubtitle(local), isNull);
    });
  });
}
