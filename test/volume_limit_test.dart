// The maximum volume setting: 100 to 200 where mpv can amplify (a desktop),
// always 100 where it cannot (a phone's volume is the system's, MDK does not
// amplify, a cast device's volume is its own 0-100).

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

/// A wrapper that says which player it has without having one.
class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});

  bool casting = false;
  PlayerOptions? playing = PlayerOptions.libMPV;
  final sent = <double>[];

  @override
  bool get isCasting => casting;

  @override
  PlayerOptions? get backend => playing;

  @override
  Future<void> setVolume(double volume) async => sent.add(volume);
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = wrapper = _Wrapper(ref: ref);
  }

  late _Wrapper wrapper;
}

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('a desktop goes as far as the setting, within 100 to 200', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(VideoPlayerSettingsModel().maxVolume, 100, reason: 'off by default');
    expect(VideoPlayerSettingsModel(volumeLimit: 150).maxVolume, 150);
    expect(VideoPlayerSettingsModel(volumeLimit: 500).maxVolume, 200);
    expect(VideoPlayerSettingsModel(volumeLimit: 20).maxVolume, 100);
  });

  test('a phone stays at 100', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(VideoPlayerSettingsModel(volumeLimit: 180).maxVolume, 100);
  });

  test('only mpv playing here goes past 100', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final settings = VideoPlayerSettingsModel(volumeLimit: 150);
    expect(settings.maxVolumeFor(casting: false, backend: PlayerOptions.libMPV), 150);
    expect(settings.maxVolumeFor(casting: false, backend: PlayerOptions.libMDK), 100);
    expect(settings.maxVolumeFor(casting: true, backend: PlayerOptions.libMPV), 100);
    expect(VideoPlayerSettingsModel(volumeLimit: 150, playerOptions: PlayerOptions.libMDK).maxVolumeFor(casting: false),
        100,
        reason: 'no player yet: the one that will start');
  });

  group('the volume keys, slider and unmute follow it', () {
    late ProviderContainer container;
    late _Player player;
    late VideoPlayerSettingsProviderNotifier volume;

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        videoPlayerProvider.overrideWith((ref) => player = _Player(ref)),
      ]);
      addTearDown(container.dispose);
      container.read(videoPlayerProvider);
      volume = container.read(videoPlayerSettingsProvider.notifier);
      volume.setVolumeLimit(150);
      volume.setVolume(100);
    });

    test('mpv: up to the limit', () {
      for (var i = 0; i < 20; i++) {
        volume.steppedVolume(5);
      }
      expect(container.read(videoPlayerSettingsProvider).internalVolume, 150);
    });

    test('MDK: 100, by key and by slider', () {
      player.wrapper.playing = PlayerOptions.libMDK;
      expect(volume.maxVolume, 100);
      volume.steppedVolume(5);
      expect(container.read(videoPlayerSettingsProvider).internalVolume, 100);
      volume.setVolume(140);
      expect(container.read(videoPlayerSettingsProvider).internalVolume, 100);
    });

    test('casting: 100, and an unmute does not bring back a boost', () {
      volume.setVolume(140);
      volume.toggleMute();
      expect(container.read(videoPlayerSettingsProvider).internalVolume, 0);
      player.wrapper.casting = true;
      volume.toggleMute();
      expect(container.read(videoPlayerSettingsProvider).internalVolume, 100);
      expect(player.wrapper.sent.last, 100);
    });
  });
}
