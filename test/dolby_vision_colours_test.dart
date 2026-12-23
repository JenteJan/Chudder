// Whether the server is asked for a Dolby Vision profile 5 film as it is: only
// while mpv was seen drawing with gpu-next and is to do so again.

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/wrappers/players/mpv_renderer.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
    );
  });

  tearDown(() {
    container.dispose();
    mpvRendererInUse.value = null;
    debugDefaultTargetPlatformOverride = null;
  });

  bool takesProfile5(PlayerOptions player) {
    final profile = container.read(playerProfileProvider(player));
    return (profile.codecProfiles ?? const []).any(
      (rule) =>
          rule.codec == 'hevc' &&
          (rule.conditions ?? const []).any((condition) => (condition.value ?? '').split('|').contains('DOVI')),
    );
  }

  test('only once gpu-next is seen drawing, and not after a fall back to gpu', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(takesProfile5(PlayerOptions.libMPV), isFalse);
    mpvRendererInUse.value = 'gpu-next';
    expect(takesProfile5(PlayerOptions.libMPV), isTrue);
    mpvRendererInUse.value = 'gpu';
    expect(takesProfile5(PlayerOptions.libMPV), isFalse);
  });

  test('not with the compatibility renderer or without hardware acceleration chosen for the next film', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final settings = VideoPlayerSettingsModel();
    expect(showsDolbyVisionColours(settings, 'gpu-next'), isTrue);
    expect(showsDolbyVisionColours(settings.copyWith(compatibilityRenderer: true), 'gpu-next'), isFalse);
    expect(showsDolbyVisionColours(settings.copyWith(hardwareAccel: false), 'gpu-next'), isFalse);
    expect(showsDolbyVisionColours(settings, 'sw'), isFalse);
  });

  test('not on a platform that draws with gpu', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    mpvRendererInUse.value = 'gpu-next';
    expect(takesProfile5(PlayerOptions.libMPV), isFalse);
  });

  test('on a Mac while the layer has the picture, not once it fell back to the texture', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(takesProfile5(PlayerOptions.libMPV), isFalse);
    mpvRendererInUse.value = 'gpu-next';
    expect(takesProfile5(PlayerOptions.libMPV), isTrue);
    mpvRendererInUse.value = null;
    expect(takesProfile5(PlayerOptions.libMPV), isFalse);
  });
}
