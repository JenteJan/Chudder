// Which renderer mpv draws with: gpu-next on Windows unless the compatibility
// renderer is chosen, gpu everywhere else; and a change of it builds a new
// mpv context, which is where the renderer is fixed.

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('Windows draws with gpu-next, or gpu with the compatibility renderer', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(VideoPlayerSettingsModel().compatibilityRenderer, isFalse);
    expect(VideoPlayerSettingsModel().mpvRenderer, 'gpu-next');
    expect(VideoPlayerSettingsModel(compatibilityRenderer: true).mpvRenderer, 'gpu');
    expect(SettingFields.compatibilityRenderer.appliesHere, isTrue);
  });

  test('a Mac asks for gpu-next, for its video layer, and has the row too', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(VideoPlayerSettingsModel().mpvRenderer, 'gpu-next');
    expect(VideoPlayerSettingsModel(compatibilityRenderer: true).mpvRenderer, 'gpu');
    expect(SettingFields.compatibilityRenderer.appliesHere, isTrue);
  });

  test('every other platform keeps gpu, and has no row for it', () {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.linux,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(VideoPlayerSettingsModel().mpvRenderer, 'gpu', reason: '$platform');
      expect(VideoPlayerSettingsModel(compatibilityRenderer: true).mpvRenderer, 'gpu', reason: '$platform');
      expect(SettingFields.compatibilityRenderer.appliesHere, isFalse, reason: '$platform');
      expect(SettingFields.compatibilityRenderer.staysHere, isTrue, reason: '$platform');
    }
  });

  test('a settings file from before the setting reads as gpu-next on Windows', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final settings = VideoPlayerSettingsModel.fromJson({'bufferSize': 64});
    expect(settings.compatibilityRenderer, isFalse);
    expect(settings.mpvRenderer, 'gpu-next');
    expect(VideoPlayerSettingsModel.fromJson(VideoPlayerSettingsModel(compatibilityRenderer: true).toJson())
        .compatibilityRenderer, isTrue);
  });

  test('switching the renderer makes the next film build a new context', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    const plan = VideoOutputPlan.plain;
    final next = VideoPlayerSettingsModel();
    final legacy = next.copyWith(compatibilityRenderer: true);
    expect(LibMPV.keepsContext(next, plan, next, plan), isTrue);
    expect(LibMPV.keepsContext(next, plan, legacy, plan), isFalse);
    expect(LibMPV.keepsContext(legacy, plan, next, plan), isFalse);

    // Where the renderer does not change with the setting, the context stays.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(LibMPV.keepsContext(next, plan, legacy, plan), isTrue);
  });
}
