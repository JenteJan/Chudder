import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_file_opening.dart';
import 'package:chudder/wrappers/players/mpv_shader_cache.dart';

void main() {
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
