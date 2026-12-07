// "Reduce banding" smooths 8-bit SDR pictures with the tuned settings, and
// leaves 10-bit and HDR pictures alone.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_deband.dart';

void main() {
  test('the tuned settings, not mpv\'s defaults', () {
    expect(mpvDebandOptions, {
      'deband-iterations': '2',
      'deband-threshold': '48',
      'deband-range': '20',
      'deband-grain': '12',
    });
  });

  test('8-bit formats are debanded, deeper ones are not', () {
    for (final format in [
      'yuv420p',
      'yuvj420p',
      'nv12',
      'nv21',
      'yuv444p',
      'bgr0',
      'rgb24',
      'gray',
    ]) {
      expect(isHighBitDepthFormat(format), isFalse, reason: format);
      expect(
        debandsPicture(pixelFormat: format, gamma: 'bt.1886'),
        isTrue,
        reason: format,
      );
    }
    for (final format in [
      'yuv420p10',
      'yuv420p10le',
      'yuv422p12',
      'p010',
      'p016',
      'gbrp10',
      'y210',
      'y410',
      'rgba64',
      'gray10',
    ]) {
      expect(isHighBitDepthFormat(format), isTrue, reason: format);
      expect(
        debandsPicture(pixelFormat: format, gamma: 'bt.1886'),
        isFalse,
        reason: format,
      );
    }
  });

  test('under hardware decoding the frames\' own layout decides', () {
    expect(
      debandsPicture(
        pixelFormat: 'd3d11',
        hwPixelFormat: 'nv12',
        gamma: 'bt.1886',
      ),
      isTrue,
    );
    expect(
      debandsPicture(
        pixelFormat: 'd3d11',
        hwPixelFormat: 'p010',
        gamma: 'bt.1886',
      ),
      isFalse,
    );
    // A hardware format that does not say: taken for 8-bit, as most is.
    expect(debandsPicture(pixelFormat: 'mediacodec', gamma: 'bt.1886'), isTrue);
  });

  test('HDR is never debanded, and nothing is decided before mpv says', () {
    expect(debandsPicture(pixelFormat: 'yuv420p', gamma: 'pq'), isFalse);
    expect(debandsPicture(pixelFormat: 'nv12', gamma: 'hlg'), isFalse);
    expect(debandsPicture(), isNull);
    expect(debandsPicture(pixelFormat: ''), isNull);
  });
}
