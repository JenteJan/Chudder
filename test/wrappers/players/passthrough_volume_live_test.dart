// The volume of a passed-through track, in the app's own player on a real
// libmpv: what the output carries decides whether the volume means anything,
// and "Volume of surround sound" counts at once, in the middle of a film.
//
// By hand, on Windows, without a sound: mpv's null output takes any format.
// CHUDDER_TEST_LIBMPV=<path to libmpv-2.dll>, with ffmpeg on the PATH to make
// the films.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/passthrough_volume.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

final _libmpv = Platform.environment['CHUDDER_TEST_LIBMPV'];

void main() {
  final skip = _libmpv == null
      ? 'no libmpv given (CHUDDER_TEST_LIBMPV)'
      : false;

  test(
    'E-AC-3 passed through: kept as it is, and decoded for the volume when chosen, live',
    skip: skip,
    () async {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null;
      for (final channel in [
        'com.alexmercerind/media_kit_video',
        'com.ryanheise.audio_session',
      ]) {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(channel),
          (_) async => null,
        );
      }
      // As on a television whose output takes the usual formats.
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('uk.jentejan.chudder/audio_output'),
        (call) async =>
            call.method == 'passthroughFormats' ? ['ac3', 'eac3', 'dts'] : null,
      );
      MediaKit.ensureInitialized(libmpv: _libmpv);
      NativePlayer.test = true;
      final dir = Directory.systemTemp.createTempSync('mpv_passthrough');
      Future<String> film(String codec) async {
        final path = '${dir.path}/$codec.mkv';
        final result = await Process.run('ffmpeg', [
          '-loglevel', 'error', '-y', //
          '-f', 'lavfi', '-i', 'testsrc=size=320x240:rate=24',
          '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000',
          '-t',
          '60',
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-ac',
          '6',
          '-c:a',
          codec,
          path,
        ]);
        if (result.exitCode != 0) throw StateError('ffmpeg: ${result.stderr}');
        return path;
      }

      final surround = await film('eac3');
      final plain = await film('aac');
      PassthroughVolume.reset();
      final settings = VideoPlayerSettingsModel(
        audioPassthrough: true,
        hardwareAccel: false,
        surroundVolume: SurroundVolume.device,
      );
      Logger.root.onRecord.listen(
        (record) => printOnFailure('${record.time} $record'),
      );
      final player = LibMPV();
      final ready = player.init(settings);
      // No window here for the picture's texture, which every command waits for.
      while (player.debugNative == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final native = player.debugNative;
      if (!(native.videoControllerCompleter.isCompleted as bool)) {
        native.videoControllerCompleter.complete();
      }
      await ready.timeout(const Duration(seconds: 20));
      await native.setProperty('ao', 'null');
      await native.setProperty('vo', 'null');

      Future<void> sounds(String format, RemoteVolumeControl control) async {
        var heard = '';
        for (var i = 0; i < 80; i++) {
          heard = await native.getProperty('audio-out-params/format') as String;
          if (heard.startsWith(format) &&
              player.volumeControl.value == control) {
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        printOnFailure(
          "spdif ${await native.getProperty('audio-spdif')} codec ${await native.getProperty('audio-codec')} ao ${await native.getProperty('current-ao')}",
        );
        fail(
          '$heard, volume ${player.volumeControl.value}; not $format, $control',
        );
      }

      await player.setVolume(100);
      await player.loadVideo(surround, true);
      await sounds('spdif-eac3', RemoteVolumeControl.fixed);
      await player.setVolume(40);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await sounds('spdif-eac3', RemoteVolumeControl.fixed);

      await player.applySoundSettings(
        settings.copyWith(surroundVolume: SurroundVolume.chudder),
      );
      await sounds('float', RemoteVolumeControl.adjustable);
      await player.applySoundSettings(settings);
      await sounds('spdif-eac3', RemoteVolumeControl.fixed);

      await player.loadVideo(plain, true);
      await sounds('float', RemoteVolumeControl.adjustable);
      expect(
        await native.getProperty('volume'),
        startsWith('40'),
        reason: 'the kept level is there for this one',
      );

      await player.dispose();
      PassthroughVolume.reset();
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
