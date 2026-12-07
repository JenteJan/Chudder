// The audio delay is kept per output: by a key that says which output it is
// (a computer's device by its name, Android's by kind and name), shown by
// that name, stepped within two seconds either way, and forgotten at zero.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/wrappers/players/audio_output.dart';

void main() {
  test('the keys: automatic, a computer\'s device by name, Android\'s by kind and name', () {
    expect(audioDelayOutput(device: const AudioOutput('auto', '')), 'auto');
    expect(
      audioDelayOutput(device: const AudioOutput('wasapi/{a1}', 'Speakers (Realtek)')),
      'device:Speakers (Realtek)',
    );
    expect(audioDelayOutput(kind: 'hdmi', name: 'LG TV '), 'hdmi:LG TV');
    expect(audioDelayOutput(kind: 'speaker', name: ''), 'speaker:');
    expect(audioDelayOutput(kind: 'carrier pigeon', name: 'x'), 'other:x');
    expect(audioDelayOutput(kind: null, name: null), 'other:');
  });

  test('set, stepped within two seconds, and forgotten at zero', () {
    var delays = withAudioDelay(const {}, 'hdmi:LG TV', 125);
    expect(delays, {'hdmi:LG TV': 125});
    delays = withAudioDelay(delays, 'bluetooth:Buds', -9000);
    expect(delays, {'hdmi:LG TV': 125, 'bluetooth:Buds': -audioDelayMaxMs});
    delays = withAudioDelay(delays, 'hdmi:LG TV', 0);
    expect(delays, {'bluetooth:Buds': -audioDelayMaxMs});
    expect(audioDelayText(125), '+125 ms');
    expect(audioDelayText(-80), '-80 ms');
  });

  test('kept on this device and stored', () {
    expect(SettingFields.audioDelays.staysHere, isTrue);
    final saved = VideoPlayerSettingsModel(audioDelays: const {'hdmi:LG TV': 150}).toJson();
    expect(VideoPlayerSettingsModel.fromJson(saved).audioDelays, {'hdmi:LG TV': 150});
    expect(VideoPlayerSettingsModel().audioDelays, isEmpty);
  });

  testWidgets('each output shown by what it is called', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(audioDelayOutputLabel(context, 'auto'), context.localized.audioOutputAutomatic);
    expect(audioDelayOutputLabel(context, 'device:Speakers (Realtek)'), 'Speakers (Realtek)');
    expect(audioDelayOutputLabel(context, 'hdmi:LG TV'), 'LG TV (HDMI)');
    expect(audioDelayOutputLabel(context, 'bluetooth:'), 'Bluetooth');
    expect(audioDelayOutputLabel(context, 'speaker:'), 'Speaker');
    expect(audioDelayOutputLabel(context, 'headphones:'), 'Headphones');
    expect(audioDelayOutputLabel(context, 'other:'), 'This device');
  });
}
