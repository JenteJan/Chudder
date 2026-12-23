import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_renderer.dart';
import 'package:chudder/wrappers/players/playback_diagnostics.dart';

void main() {
  test('a picture counts when it is there and keeps up', () {
    PlaybackDiagnostics sample({String? codec = 'hevc', String? hardware = 'mediacodec', String? output = 'gpu'}) => (
      codec: codec,
      hardware: hardware,
      output: output,
      renderer: null,
      transfer: null,
      outputDrops: 0,
      decoderDrops: 0,
      cacheSeconds: null,
      displayHz: null,
      fallback: null,
    );
    bool keepsUp(PlaybackDiagnostics sample, [int dropped = 0]) => pictureKeepsUp(sample, dropped: dropped, frames: 84);

    expect(keepsUp(sample()), isTrue);
    expect(keepsUp(sample(), 10), isTrue);
    expect(keepsUp(sample(), 40), isFalse);
    // Only its sound is left.
    expect(keepsUp(sample(codec: null)), isFalse);
    expect(keepsUp(sample(output: 'null')), isFalse);
    // The processor decodes: fine where mpv draws, black where the decoder does.
    expect(keepsUp(sample(hardware: 'no')), isTrue);
    expect(keepsUp(sample(hardware: 'no', output: 'mediacodec_embed')), isFalse);
  });

  test('keeps decoder and output drops separate, including zero', () async {
    const values = {
      'current-tracks/video/codec': 'hevc',
      'hwdec-current': 'd3d11va',
      'current-vo': 'libmpv',
      'video-params/gamma': 'pq',
      'frame-drop-count': '0',
      'decoder-frame-drop-count': '12',
      'demuxer-cache-duration': '8.125',
      'display-fps': '59.94',
    };
    final sample = await readPlaybackDiagnostics((key) async => values[key]);
    expect(sample.codec, 'hevc');
    expect(sample.hardware, 'd3d11va');
    expect(sample.transfer, 'pq');
    expect(sample.output, 'libmpv');
    expect(sample.outputDrops, 0);
    expect(sample.decoderDrops, 12);
    expect(sample.cacheSeconds, 8.125);
    expect(sample.displayHz, 59.94);
    expect(sample.fallback, isNull);
  });

  test('polling goes on after a sample that could not be read (the file still opening)', () async {
    const sample = (
      codec: 'hevc',
      hardware: null,
      output: null,
      renderer: null,
      transfer: null,
      outputDrops: null,
      decoderDrops: null,
      cacheSeconds: null,
      displayHz: null,
      fallback: null,
    );
    final answers = <PlaybackDiagnostics?>[null, sample, null, sample];
    var reads = 0;
    var stopped = false;
    final seen = await pollPlaybackDiagnostics(
      () async => answers[reads++],
      stopped: () => stopped,
      interval: Duration.zero,
    ).take(4).toList();
    expect(seen, [null, sample, null, sample]);

    // Stopped (the panel closed): no further read.
    stopped = true;
    reads = 0;
    expect(await pollPlaybackDiagnostics(() async => answers[reads++], stopped: () => stopped).toList(), isEmpty);
    expect(reads, 0);
  });

  test('missing measurements stay unknown after a decoder fallback', () async {
    const values = {
      'hwdec-current': 'no',
      'current-vo': ' ',
      'frame-drop-count': '-1',
      'decoder-frame-drop-count': 'unavailable',
      'display-fps': 'NaN',
      'demuxer-cache-duration': 'Infinity',
    };
    final sample = await readPlaybackDiagnostics((key) async => values[key], fallback: 'mediacodec → auto-safe');
    expect(sample.hardware, 'no');
    expect(sample.fallback, 'mediacodec → auto-safe');
    expect(sample.output, isNull);
    expect(sample.codec, isNull);
    expect(sample.outputDrops, isNull);
    expect(sample.decoderDrops, isNull);
    expect(sample.cacheSeconds, isNull);
    expect(sample.displayHz, isNull);
    expect(sample.renderer, isNull);
  });

  test('the renderer media_kit reports comes without its JSON quotes', () async {
    final sample = await readPlaybackDiagnostics((key) async => {mpvRendererProperty: '"gpu-next"'}[key]);
    expect(sample.renderer, 'gpu-next');
    expect(mpvRendererName('"gpu"'), 'gpu');
    expect(mpvRendererName('sw'), 'sw');
    expect(mpvRendererName(' "gpu-next" '), 'gpu-next');
    expect(mpvRendererName('""'), isNull);
    expect(mpvRendererName(null), isNull);
  });
}
