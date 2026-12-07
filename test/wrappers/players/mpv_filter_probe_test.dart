// The filter probe's tone and how it reads mpv's output back, and that a
// libmpv it cannot load leaves the sound features off instead of failing.

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_filter_probe_native.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';

void main() {
  tearDown(() {
    MpvAudioFilters.probed.value = null;
    debugDefaultTargetPlatformOverride = null;
  });

  test('the tone reads back at the peak it was made with', () {
    expect(wavPeak(sineWav(1500, peak: 0.25)), closeTo(0.25, 0.001));
    expect(wavPeak(sineWav(1500, peak: 0.5)), closeTo(0.5, 0.001));
  });

  test('mpv\'s extensible header is walked to the samples', () {
    // As ao=pcm writes it: a 40-byte fmt chunk (WAVE_FORMAT_EXTENSIBLE).
    final plain = sineWav(1500, peak: 0.25);
    final samples = plain.sublist(44);
    final header = ByteData(68);
    void tag(int at, String text) {
      for (var i = 0; i < 4; i++) {
        header.setUint8(at + i, text.codeUnitAt(i));
      }
    }

    tag(0, 'RIFF');
    header.setUint32(4, 60 + samples.length, Endian.little);
    tag(8, 'WAVE');
    tag(12, 'fmt ');
    header.setUint32(16, 40, Endian.little);
    header.setUint16(20, 0xFFFE, Endian.little);
    header.setUint16(22, 2, Endian.little);
    header.setUint32(24, 48000, Endian.little);
    header.setUint32(28, 192000, Endian.little);
    header.setUint16(32, 4, Endian.little);
    header.setUint16(34, 16, Endian.little);
    tag(60, 'data');
    header.setUint32(64, samples.length, Endian.little);
    final wav = Uint8List.fromList([
      ...header.buffer.asUint8List(),
      ...samples,
    ]);
    expect(wavPeak(wav), closeTo(0.25, 0.001));
  });

  test('silence, a truncated file and a float file read as no sound', () {
    expect(wavPeak(sineWav(1500, peak: 0)), isNull);
    expect(wavPeak(Uint8List(8)), isNull);
    final float = sineWav(1500, peak: 0.25);
    ByteData.sublistView(float).setUint16(34, 32, Endian.little);
    expect(wavPeak(float), isNull);
  });

  test('only Windows is probed', () {
    expect(mpvProbeLibrary(TargetPlatform.windows), 'libmpv-2.dll');
    for (final platform in TargetPlatform.values.where(
      (platform) => platform != TargetPlatform.windows,
    )) {
      expect(mpvProbeLibrary(platform), isNull);
    }
  });

  // Against a real libmpv, by hand: CHUDDER_PROBE_LIBMPV=<path to the DLL>
  // and CHUDDER_PROBE_EXPECT=<the filters it should pass, comma-separated>.
  test(
    'a real libmpv passes the filters it is known to have',
    () {
      final library = Platform.environment['CHUDDER_PROBE_LIBMPV']!;
      final directory = Directory.systemTemp.createTempSync(
        'mpv_filter_probe_test',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final peaks = probeMpvLibrary(library, directory.path);
      final expected = Platform.environment['CHUDDER_PROBE_EXPECT']!
          .split(',')
          .where((name) => name.isNotEmpty);
      expect(
        filtersPassing(peaks[''], peaks),
        expected.toSet(),
        reason: '$peaks',
      );
    },
    skip: Platform.environment['CHUDDER_PROBE_LIBMPV'] == null
        ? 'no libmpv given'
        : false,
  );

  test(
    'a libmpv that cannot be loaded leaves no filter, and the probe runs once',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      // No libmpv-2.dll beside the test runner.
      await probeMpvAudioFilters();
      expect(MpvAudioFilters.probed.value, isEmpty);
      expect(mpvAudioFilters(TargetPlatform.windows), isEmpty);
    },
  );
}
