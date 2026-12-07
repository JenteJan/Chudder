import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as generated;

import 'package:chudder/wrappers/players/mpv_sound.dart';

// In the diagnostics log with the rest of playback.
final _log = Logger('Playback');

/// The libmpv to probe on [platform], by the name the app loads it by; null
/// where the filters are known beforehand or nobody has measured the probe
/// (see [mpvAudioFilters]).
String? mpvProbeLibrary(TargetPlatform platform) => switch (platform) {
  TargetPlatform.windows => 'libmpv-2.dll',
  _ => null,
};

/// Finds which audio filters the app's libmpv carries and that work, and
/// puts them in [MpvAudioFilters.probed]: once a run, in the background.
///
/// Each [MpvFilterTest] plays a fifth of a second of a sine from a WAV file
/// through its filter into mpv's file output (ao=pcm, as fast as it goes:
/// about 15 ms each), next to the same tone unfiltered. A filter the
/// libmpv lacks leaves no file; one it has that does nothing leaves the
/// tone as it was. So a libmpv swapped for an older one turns the features
/// off by itself instead of failing the sound.
Future<void> probeMpvAudioFilters() async {
  if (MpvAudioFilters.probed.value != null) return;
  final library = mpvProbeLibrary(defaultTargetPlatform);
  if (library == null) return;
  try {
    final directory = await Directory.systemTemp.createTemp(
      'chudder_mpv_probe',
    );
    try {
      final peaks = await Isolate.run(
        () => probeMpvLibrary(library, directory.path),
      );
      final found = filtersPassing(peaks[''], peaks);
      _log.info(
        'libmpv audio filters: ${found.isEmpty ? 'none' : found.join(', ')} (peaks $peaks)',
      );
      MpvAudioFilters.probed.value = found;
    } finally {
      await directory.delete(recursive: true).catchError((_) => directory);
    }
  } catch (error) {
    _log.warning('libmpv audio filters not probed: $error');
    MpvAudioFilters.probed.value = const {};
  }
}

/// The output peak of each [MpvFilterTest]'s chain by its name, and of the
/// tone unfiltered under ''.
@visibleForTesting
Map<String, double?> probeMpvLibrary(String library, String directory) {
  final mpv = generated.MPV(DynamicLibrary.open(library));
  final source = '$directory${Platform.pathSeparator}tone.wav';
  File(source).writeAsBytesSync(sineWav(MpvFilterTest.tone, peak: 0.25));
  return {
    '': _play(mpv, source, directory, ''),
    for (final test in MpvFilterTest.all)
      test.name: _play(mpv, source, directory, 'lavfi=[${test.chain}]'),
  };
}

/// Plays [source] through [af] into a file and returns the peak of what came
/// out, or null when nothing did.
double? _play(generated.MPV mpv, String source, String directory, String af) {
  final output = File('$directory${Platform.pathSeparator}out.wav');
  if (output.existsSync()) output.deleteSync();
  final handle = mpv.mpv_create();
  if (handle == nullptr) return null;
  var destroyed = false;
  try {
    return using((arena) {
      Pointer<Char> text(String value) =>
          value.toNativeUtf8(allocator: arena).cast();
      final options = {
        'config': 'no',
        'terminal': 'no',
        'load-scripts': 'no',
        'vid': 'no',
        'vo': 'null',
        'ao': 'pcm',
        'ao-pcm-file': output.path,
        'audio-format': 's16',
        'af': af,
      };
      for (final MapEntry(:key, :value) in options.entries) {
        mpv.mpv_set_option_string(handle, text(key), text(value));
      }
      if (mpv.mpv_initialize(handle) < 0) return null;
      final command = arena<Pointer<Char>>(3);
      command[0] = text('loadfile');
      command[1] = text(source);
      command[2] = nullptr;
      if (mpv.mpv_command(handle, command) < 0) return null;
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(deadline)) {
        final event = mpv.mpv_wait_event(handle, 0.25).ref;
        if (event.event_id == generated.mpv_event_id.MPV_EVENT_END_FILE ||
            event.event_id == generated.mpv_event_id.MPV_EVENT_SHUTDOWN) {
          break;
        }
      }
      // The output is written and closed when the core shuts down.
      mpv.mpv_terminate_destroy(handle);
      destroyed = true;
      return output.existsSync() ? wavPeak(output.readAsBytesSync()) : null;
    });
  } finally {
    if (!destroyed) mpv.mpv_terminate_destroy(handle);
  }
}

/// A fifth of a second of a [hz] sine at [peak] (of full scale), 48 kHz
/// 16-bit stereo, as a WAV file.
@visibleForTesting
Uint8List sineWav(
  int hz, {
  required double peak,
  int rate = 48000,
  int frames = 9600,
}) {
  final bytes = ByteData(44 + frames * 4);
  void tag(int at, String text) {
    for (var i = 0; i < 4; i++) {
      bytes.setUint8(at + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  bytes.setUint32(4, 36 + frames * 4, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 2, Endian.little);
  bytes.setUint32(24, rate, Endian.little);
  bytes.setUint32(28, rate * 4, Endian.little);
  bytes.setUint16(32, 4, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  bytes.setUint32(40, frames * 4, Endian.little);
  for (var i = 0; i < frames; i++) {
    final sample = (peak * 32767 * math.sin(2 * math.pi * hz * i / rate))
        .round();
    bytes.setInt16(44 + i * 4, sample, Endian.little);
    bytes.setInt16(46 + i * 4, sample, Endian.little);
  }
  return bytes.buffer.asUint8List();
}

/// The largest sample of a 16-bit WAV file, of full scale; null when it is
/// not one or holds no sound. mpv's file output writes the extensible
/// header, so the chunks are walked rather than taken at fixed places.
@visibleForTesting
double? wavPeak(Uint8List wav) {
  final bytes = ByteData.sublistView(wav);
  String tag(int at) => String.fromCharCodes(wav, at, at + 4);
  if (wav.length < 12 || tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  var bits = 0;
  var at = 12;
  while (at + 8 <= wav.length) {
    final size = bytes.getUint32(at + 4, Endian.little);
    if (tag(at) == 'fmt ' && at + 24 <= wav.length) {
      bits = bytes.getUint16(at + 22, Endian.little);
    }
    if (tag(at) == 'data') {
      if (bits != 16) return null;
      var peak = 0;
      for (var i = at + 8; i + 1 < wav.length; i += 2) {
        peak = math.max(peak, bytes.getInt16(i, Endian.little).abs());
      }
      return peak == 0 ? null : peak / 32767;
    }
    at += 8 + size + (size & 1);
  }
  return null;
}
