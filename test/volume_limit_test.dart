// The maximum volume setting: 100 to 200 wherever mpv plays (a desktop, a
// phone, a television), always 100 where it cannot amplify (the native player, a browser, a
// cast device whose volume is its own 0-100).

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/arguments_provider.dart';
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

  test('a phone and a television go as far as the setting too', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(VideoPlayerSettingsModel(volumeLimit: 180).maxVolume, 180);
  });

  // A phone: its system volume is the first 100, and the player stays at
  // full under it. Past 100 - from Chudder's slider - the player carries the
  // boost with the system at its top.
  test('on a phone the player is at full under the system volume, and carries a boost past it', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    VideoPlayerSettingsModel.systemVolumeIsTheKnob = true;
    addTearDown(() => VideoPlayerSettingsModel.systemVolumeIsTheKnob = null);
    expect(VideoPlayerSettingsModel(internalVolume: 40).volume, 100);
    expect(VideoPlayerSettingsModel(internalVolume: 100).volume, 100);
    expect(VideoPlayerSettingsModel(internalVolume: 150, volumeLimit: 200).volume, 150);
  });

  test('only mpv playing here goes past 100', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final settings = VideoPlayerSettingsModel(volumeLimit: 150);
    expect(settings.maxVolumeFor(casting: false, backend: PlayerOptions.libMPV), 150);
    expect(settings.maxVolumeFor(casting: false, backend: PlayerOptions.nativePlayer), 100);
    expect(settings.maxVolumeFor(casting: true, backend: PlayerOptions.libMPV), 100);
    expect(VideoPlayerSettingsModel(volumeLimit: 150).maxVolumeFor(casting: false),
        150,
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

    test('the native player: 100, by key and by slider', () {
      player.wrapper.playing = PlayerOptions.nativePlayer;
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

  test('a step on a phone goes from the volume it has, not from the 100 of its player', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      videoPlayerProvider.overrideWith((ref) => _Player(ref)),
    ]);
    addTearDown(container.dispose);
    addTearDown(() => VideoPlayerSettingsModel.systemVolumeIsTheKnob = null);
    final settings = container.read(videoPlayerSettingsProvider.notifier);
    VideoPlayerSettingsModel.systemVolumeIsTheKnob = true;
    settings.noteVolume(20);
    settings.steppedVolume(-5);
    expect(container.read(videoPlayerSettingsProvider).internalVolume, 15);
    settings.steppedVolume(5);
    expect(container.read(videoPlayerSettingsProvider).internalVolume, 20);
  });

  // A television: the box is a full-volume device on HDMI, so the player's
  // own volume is the only one. Taken for a phone's (held at 100 under the
  // system volume), every step down started from 100: 95 was as low as it got.
  test('on a television the volume keys step down from where it is, and a new film keeps it', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    late _Player player;
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      videoPlayerProvider.overrideWith((ref) => player = _Player(ref)),
    ]);
    addTearDown(container.dispose);
    addTearDown(() => VideoPlayerSettingsModel.systemVolumeIsTheKnob = null);
    final settings = container.read(videoPlayerSettingsProvider.notifier);
    container.read(videoPlayerProvider);
    // The test host is no phone, as a television is not.
    expect(settings.usesSystemVolume, isFalse);
    settings.setVolume(100);
    for (var i = 0; i < 4; i++) {
      settings.steppedVolume(-5);
    }
    expect(container.read(videoPlayerSettingsProvider).internalVolume, 80);
    expect(container.read(videoPlayerSettingsProvider).volume, 80, reason: 'what a new film starts at');
    expect(player.wrapper.sent.last, 80);
  });

  // Lean-back mode ticked by hand, or put on after the first screen: the
  // volume was still taken for a phone's, and each film started at 100.
  test('lean-back mode that comes later makes the player\'s volume the knob', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      videoPlayerProvider.overrideWith(_Player.new),
    ]);
    addTearDown(container.dispose);
    addTearDown(() => VideoPlayerSettingsModel.systemVolumeIsTheKnob = null);
    container.read(videoPlayerSettingsProvider.notifier).setVolume(60);
    // As on a phone; the test host is none.
    VideoPlayerSettingsModel.systemVolumeIsTheKnob = true;
    expect(container.read(videoPlayerSettingsProvider).volume, 100);
    container.read(argumentsStateProvider.notifier).update((state) => state.copyWith(leanBackMode: true));
    await container.pump();
    expect(container.read(videoPlayerSettingsProvider).volume, 60);
  });
}
