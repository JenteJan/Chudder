// Settings that only work on some devices, and what they become elsewhere:
// the room around the camera (phones and tablets), card previews (not by finger),
// passthrough taking the device, subtitles mpv draws, the lock's options.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/util/settings_transfer.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    leanBackMode = false;
    debugDefaultTargetPlatformOverride = null;
  });

  group('the room around the camera', () {
    test('a phone or tablet\'s: a computer reads it as off, and neither takes nor sends it', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(SettingFields.cameraArea.appliesHere, isTrue);
      expect(VideoPlayerSettingsModel(cameraArea: true).usesCameraArea, isTrue);

      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(SettingFields.cameraArea.appliesHere, isFalse);
      expect(VideoPlayerSettingsModel(cameraArea: true).usesCameraArea, isFalse);
      expect(SettingFields.stayingHere(SettingsSection.player), contains('cameraArea'));
      final held = SettingFields.withFixedValues(SettingsSection.player, {'cameraArea': true});
      expect(VideoPlayerSettingsModel.fromJson(held).cameraArea, isFalse);
    });

    test('nor a television', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      leanBackMode = true;
      expect(SettingFields.cameraArea.appliesHere, isFalse);
    });
  });

  test('card previews: on a computer and a television, not by finger', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(SettingFields.cardPreviews.appliesHere, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(SettingFields.cardPreviews.appliesHere, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(SettingFields.cardPreviews.appliesHere, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    leanBackMode = true;
    expect(SettingFields.cardPreviews.appliesHere, isTrue);
  });

  // mpv opens WASAPI (Windows) and CoreAudio (macOS) exclusively for every
  // format it passes through, not only TrueHD and DTS-HD: ao_wasapi_utils.c
  // takes exclusive mode for any non-PCM format, ao_coreaudio redirects it to
  // coreaudio_exclusive.
  test('passthrough takes the device for every format on Windows and macOS, nowhere else', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        passthroughTakesDevice(),
        platform == TargetPlatform.windows || platform == TargetPlatform.macOS,
        reason: platform.name,
      );
    }
  });

  group('subtitles mpv draws take the settings\' look', () {
    test('the defaults: two-thirds size on mpv\'s 720 lines, white with a dark outline and a soft shadow', () {
      final style = mpvTextSubtitleStyle(const SubtitleSettingsModel());
      expect(style['sub-font-size'], '40.0');
      expect(style['sub-bold'], 'no');
      expect(style['sub-color'], '#FFFFFFFF');
      expect(style['sub-border-style'], 'outline-and-shadow');
      expect(style['sub-border-color'], '#D9000000');
      expect(style['sub-border-size'], '1.3');
      expect(style['sub-shadow-offset'], '1.0');
      expect(style['sub-back-color'], '#99000000');
      expect(style['sub-pos'], isNotEmpty);
    });

    test('bold, bigger, no shadow, and a box behind', () {
      final style = mpvTextSubtitleStyle(
        const SubtitleSettingsModel(
          fontSize: 90,
          fontWeight: FontWeight.bold,
          shadow: 0,
          backGroundColor: Color.fromARGB(128, 20, 30, 40),
        ),
      );
      expect(style['sub-font-size'], '60.0');
      expect(style['sub-bold'], 'yes');
      expect(style['sub-shadow-offset'], '0.0');
      expect(style['sub-border-style'], 'opaque-box');
      expect(style['sub-border-color'], '#80141E28');
    });

    test("with the app's font it is Open Sans at the size Flutter draws it, foot where the app has it", () {
      final style = mpvTextSubtitleStyle(const SubtitleSettingsModel(), fontsDir: '/app/fonts');
      expect(style['sub-fonts-dir'], '/app/fonts');
      expect(style['sub-font'], 'Open Sans');
      // libass sizes by Open Sans's whole height, 1.44 em.
      expect(double.parse(style['sub-font-size']!), closeTo(40 * 1.442, 0.1));
      // 16 + 1048 x 0.1 - half of a 1.4 x 60 line, at two thirds.
      expect(double.parse(style['sub-margin-y']!), closeTo((16 + 104.8 - 42) * 2 / 3, 0.5));
      expect(style['sub-use-margins'], 'yes');
      expect(style['sub-scale-with-window'], 'yes');

      final higher = mpvTextSubtitleStyle(const SubtitleSettingsModel(verticalOffset: 0.3), fontsDir: '/app/fonts');
      expect(double.parse(higher['sub-margin-y']!), greaterThan(double.parse(style['sub-margin-y']!)));
      expect(mpvTextSubtitleStyle(const SubtitleSettingsModel()).containsKey('sub-font'), isFalse);
    });

    test('the margins are whole numbers, as mpv only takes integers there', () {
      for (final offset in [0.0, 0.05, 0.1, 0.27, 0.5, 1.0]) {
        for (final size in [30.0, 47.0, 60.0, 90.0]) {
          final style = mpvTextSubtitleStyle(SubtitleSettingsModel(verticalOffset: offset, fontSize: size));
          expect(int.tryParse(style['sub-margin-y']!), isNotNull, reason: 'margin-y ${style['sub-margin-y']}');
          expect(int.tryParse(style['sub-margin-x']!), isNotNull, reason: 'margin-x ${style['sub-margin-x']}');
        }
      }
    });
  });

  test('the lock\'s options open where there is nothing to check a finger with', () async {
    // No local_auth here, as on Linux: the question fails, and the rest is offered.
    final options = await Authentication.available();
    expect(options, containsAll([Authentication.autoLogin, Authentication.passcode, Authentication.none]));
    expect(options, isNot(contains(Authentication.biometrics)));
  });
}
