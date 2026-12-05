// The sound device: mpv's list as choices, and the chosen device used while
// it is there - automatic while it is unplugged, without forgetting it.

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mpv;

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/wrappers/players/audio_output.dart';

void main() {
  const headset = mpv.AudioDevice('wasapi/{headset}', 'Headset (USB)');
  const speakers = mpv.AudioDevice('wasapi/{speakers}', 'Speakers (Realtek)');

  test('mpv\'s list: automatic first, its own "auto" and repeats left out, a nameless one by its name', () {
    final choices = audioOutputChoices([
      const mpv.AudioDevice('auto', 'Autoselect device'),
      speakers,
      headset,
      speakers,
      const mpv.AudioDevice('pulse/hdmi', ''),
    ]);
    expect(choices.map((output) => output.name), ['auto', 'wasapi/{speakers}', 'wasapi/{headset}', 'pulse/hdmi']);
    expect(choices.first.isAutomatic, isTrue);
    expect(choices[1].description, 'Speakers (Realtek)');
    expect(choices.last.description, 'pulse/hdmi');
    expect(audioOutputChoices(const []).map((output) => output.name), ['auto']);
  });

  test('the chosen device while it is there, automatic while it is away', () {
    final both = audioOutputChoices([speakers, headset]);
    final speakersOnly = audioOutputChoices([speakers]);
    expect(audioOutputToUse(null, both), 'auto');
    expect(audioOutputToUse('auto', both), 'auto');
    expect(audioOutputToUse(headset.name, both), headset.name);
    // Unplugged: automatic, and the setting itself is untouched...
    expect(audioOutputToUse(headset.name, speakersOnly), 'auto');
    // ...so plugged in again, it is the headset once more.
    expect(audioOutputToUse(headset.name, both), headset.name);
    // Before mpv has listed anything, nothing is forced.
    expect(audioOutputToUse(headset.name, const []), 'auto');
  });

  test('stored as before: a device name, read back as it was', () {
    final settings = VideoPlayerSettingsModel.fromJson({'audioDevice': headset.name});
    expect(settings.audioDevice, headset.name);
    expect(settings.toJson()['audioDevice'], headset.name);
  });

  test('a computer\'s setting, kept on it; not on a phone, a tablet or a television', () {
    expect(SettingFields.audioDevice.staysHere, isTrue);
    for (final platform in [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(SettingFields.audioDevice.appliesHere, isTrue, reason: '$platform');
    }
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(SettingFields.audioDevice.appliesHere, isFalse, reason: '$platform');
    }
    leanBackMode = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(SettingFields.audioDevice.appliesHere, isFalse);
    leanBackMode = false;
    debugDefaultTargetPlatformOverride = null;
  });
}
