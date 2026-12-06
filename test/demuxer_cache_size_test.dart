import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/lib_mpv.dart';

const _mb = 1 << 20;
const _gb = 1 << 30;

void main() {
  test(
    'a 1.4 GB television keeps less behind the picture than ahead of it',
    () {
      final cache = demuxerCacheMegabytes(
        totalBytes: 1434 * _mb,
        bufferSizeMb: 32,
      );
      expect(cache.ahead, 35);
      expect(cache.back, 17);
    },
  );

  test('a buffer setting of 256 MB does not go both ways on a television', () {
    final cache = demuxerCacheMegabytes(
      totalBytes: 1434 * _mb,
      bufferSizeMb: 256,
    );
    expect(cache.ahead, 256);
    expect(cache.back, 17);
  });

  test(
    'a phone with 4 GB keeps a hundred megabytes ahead and the buffer setting behind',
    () {
      final cache = demuxerCacheMegabytes(
        totalBytes: 4 * _gb,
        bufferSizeMb: 32,
      );
      expect(cache.ahead, 102);
      expect(cache.back, 32);
    },
  );

  test(
    'a computer keeps 150 MB ahead and the buffer setting behind, as before',
    () {
      final cache = demuxerCacheMegabytes(
        totalBytes: 32 * _gb,
        bufferSizeMb: 32,
      );
      expect(cache.ahead, 150);
      expect(cache.back, 32);
    },
  );

  test('a machine that does not say its memory gets the computer sizes', () {
    final cache = demuxerCacheMegabytes(totalBytes: null, bufferSizeMb: 32);
    expect(cache.ahead, 150);
    expect(cache.back, 32);
  });

  test('a tiny box still keeps 16 MB behind, within the buffer setting', () {
    expect(
      demuxerCacheMegabytes(totalBytes: 512 * _mb, bufferSizeMb: 32).back,
      16,
    );
    expect(
      demuxerCacheMegabytes(totalBytes: 512 * _mb, bufferSizeMb: 16).back,
      16,
    );
  });
}
