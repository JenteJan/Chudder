import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_file_opening.dart';
import 'package:chudder/wrappers/players/mpv_shader_cache.dart';

void main() {
  group('a file coming in', () {
    late StreamController<bool> buffering;
    late StreamController<Duration> duration;
    late Duration length;
    late int arrived;

    FileArrival load() => FileArrival(
      buffering: buffering.stream,
      duration: duration.stream,
      lengthNow: () => length,
      onArrived: () => arrived++,
    );

    setUp(() {
      buffering = StreamController.broadcast(sync: true);
      duration = StreamController.broadcast(sync: true);
      length = Duration.zero;
      arrived = 0;
    });

    test('is told once, by its length or by the loading ending', () {
      load();
      buffering.add(false);
      duration.add(Duration.zero);
      expect(arrived, 0, reason: 'nothing is open yet');
      duration.add(const Duration(minutes: 3));
      length = const Duration(minutes: 3);
      buffering.add(false);
      expect(arrived, 1);

      load();
      buffering.add(false);
      expect(arrived, 2);
      expect(buffering.hasListener || duration.hasListener, isFalse);
    });

    test('a load that was replaced hears nothing more', () {
      load().cancel();
      expect(buffering.hasListener || duration.hasListener, isFalse);
      duration.add(const Duration(minutes: 3));
      expect(arrived, 0);
    });
  });

  group('the open timing line', () {
    test('one line per file: when it was in, and when playback started, and on what', () {
      final timing = MpvOpenTiming()..begin();
      timing.fileLoaded();
      final line = timing.playbackRestarted(output: 'layer');
      expect(line, matches(RegExp(r'^load: mpv started after \d+ms \(file in after \d+ms, layer\)$')));
    });

    test('a seek later in the file writes nothing', () {
      final timing = MpvOpenTiming()..begin();
      expect(timing.playbackRestarted(), isNotNull);
      expect(timing.playbackRestarted(), isNull, reason: 'every seek ends in a playback-restart too');
    });

    test('nothing before a file is asked for, or once it is given up', () {
      expect(MpvOpenTiming().playbackRestarted(), isNull);
      final timing = MpvOpenTiming()
        ..begin()
        ..cancel();
      expect(timing.playbackRestarted(), isNull);
    });

    test('a file that never came in says so by leaving the part out', () {
      final timing = MpvOpenTiming()..begin();
      expect(timing.playbackRestarted(output: 'texture'), isNot(contains('file in')));
    });

    test('only the first file-loaded counts, and the next file starts over', () {
      final timing = MpvOpenTiming()..begin();
      timing.fileLoaded();
      timing.playbackRestarted();
      timing.begin();
      expect(timing.playbackRestarted(), isNot(contains('file in')), reason: 'the last file\'s load is not this one\'s');
    });
  });

  group('the shader cache', () {
    test('mpv is told where to keep what it builds', () {
      expect(MpvShaderCache.options('/cache/mpv-shaders'), {
        'gpu-shader-cache': 'yes',
        'gpu-shader-cache-dir': '/cache/mpv-shaders',
      });
    });

    test('no folder to be had leaves mpv as it was rather than failing', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      MpvShaderCache.debugReset();
      addTearDown(MpvShaderCache.debugReset);
      // No path_provider in a test: the folder cannot be asked for.
      expect(await MpvShaderCache.directory(), isNull);
    });
  });
}
