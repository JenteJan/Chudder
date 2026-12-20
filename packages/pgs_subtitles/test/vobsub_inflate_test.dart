import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';
import 'package:pgs_subtitles/src/vobsub_inflate_dart.dart';
import 'package:pgs_subtitles/src/vobsub_inflate_io.dart';

import 'support/vobsub_writer.dart';

/// The web's zlib for DVD subtitles (in Dart), against dart:io's, which the
/// other platforms use.
void main() {
  Uint8List zlib(List<int> data, {int level = 6}) => Uint8List.fromList(ZLibEncoder(level: level).convert(data));

  final random = math.Random(3);
  final samples = <String, Uint8List>{
    'empty': Uint8List(0),
    'one byte': Uint8List.fromList([7]),
    'an SPU-like run': Uint8List.fromList([for (var i = 0; i < 6000; i++) i % 97 < 80 ? 0x11 : i & 0xff]),
    'noise': Uint8List.fromList([for (var i = 0; i < 70000; i++) random.nextInt(256)]),
    'zeros': Uint8List(300000),
  };

  group('the same bytes as dart:io', () {
    for (final MapEntry(key: name, value: data) in samples.entries) {
      for (final level in [0, 1, 6, 9]) {
        test('$name, level $level', () {
          final packed = zlib(data, level: level);
          expect(inflateZlibInDart(packed, 1 << 20), data);
          expect(inflateZlibInDart(packed, 1 << 20), inflateZlib(packed, 1 << 20));
        });
      }
    }
  });

  group('limits', () {
    test('exactly the limit is read, a byte more is a format error', () {
      final packed = zlib(Uint8List(5000));
      expect(inflateZlibInDart(packed, 5000), hasLength(5000));
      expect(() => inflateZlibInDart(packed, 4999), throwsFormatException);
    });

    test('a bomb is refused as it passes the limit, not once it is all out', () {
      // 64 KiB of zlib standing for 64 MiB: stopped at 1 MiB.
      final bomb = zlib(Uint8List(64 << 20), level: 9);
      expect(bomb.length, lessThan(1 << 20));
      final watch = Stopwatch()..start();
      expect(() => inflateZlibInDart(bomb, 1 << 20), throwsFormatException);
      // Inflating all 64 MiB in Dart takes far longer than stopping at one.
      expect(watch.elapsedMilliseconds, lessThan(2000));
    });

    test('the result is its own bytes, not the grown buffer', () {
      final out = inflateZlibInDart(zlib(Uint8List(5000)), 1 << 20);
      expect(out.buffer.lengthInBytes, 5000);
    });
  });

  group('damage is a format error, never another error or a hang', () {
    final good = zlib(samples['an SPU-like run']!);

    test('header, checksum, cut short, garbage', () {
      final badMethod = Uint8List.fromList(good)..[0] = 0x77;
      final badCheck = Uint8List.fromList(good)..[1] ^= 1;
      final dictionary = Uint8List.fromList([0x78, 0xbb, ...good.sublist(2)]);
      final badSum = Uint8List.fromList(good)..[good.length - 1] ^= 0xff;
      for (final bytes in [
        Uint8List(0),
        Uint8List.fromList([0x78, 0x9c]),
        badMethod,
        badCheck,
        dictionary,
        badSum,
        good.sublist(0, good.length - 5),
        good.sublist(0, good.length ~/ 2),
        Uint8List.fromList([0x78, 0x9c, 0xff, 0xff, 0xff, 0xff]),
      ]) {
        expect(() => inflateZlibInDart(bytes, 1 << 20), throwsFormatException, reason: '$bytes');
      }
    });

    test('random damage', () {
      final random = math.Random(11);
      for (var round = 0; round < 3000; round++) {
        final damaged = Uint8List.fromList(good);
        for (var i = 0, n = 1 + random.nextInt(4); i < n; i++) {
          damaged[random.nextInt(damaged.length)] = random.nextInt(256);
        }
        final bytes = round.isOdd ? damaged.sublist(0, random.nextInt(damaged.length + 1)) : damaged;
        try {
          final out = inflateZlibInDart(bytes, 1 << 20);
          // Read anyway: then it is what dart:io reads too.
          expect(out, inflateZlib(bytes, 1 << 20));
        } on FormatException {
          // Fine: the track is handed back.
        }
      }
    });
  });

  group('a zlib track read with it', () {
    const pixels = [1, 1, 1, 1, 2, 2, 2, 2];

    test('frames and header compressed: the same timeline as with dart:io', () {
      const track = VobSubTrack(encodings: [(0, 3, 0, [])]);
      final file = matroska(
        tracks: const [track],
        clusters: [
          for (var i = 0; i < 20; i++) (i * 1000, blockGroup(1, 0, track.store(spu(pixels, 4)), duration: 500)),
        ],
      );
      final web = parseVobSubWith(file, inflateZlibInDart);
      final io = parseVobSub(file);
      expect(web.sets, hasLength(io.sets.length));
      expect(web.canvasSize, io.canvasSize);
      for (var i = 0; i < io.sets.length; i++) {
        expect(web.sets[i].start, io.sets[i].start);
        expect(web.sets[i].end, io.sets[i].end);
        expect(web.sets[i].decode().single.rgba, io.sets[i].decode().single.rgba);
      }
    });

    test('a frame that inflates past any SPU is refused', () {
      const track = VobSubTrack(encodings: [(0, 1, 0, [])]);
      final bomb = matroska(
        tracks: const [track],
        clusters: [(0, blockGroup(1, 0, track.store(Uint8List(64 << 20)), duration: 500))],
      );
      expect(() => parseVobSubWith(bomb, inflateZlibInDart), throwsFormatException);
    });
  });
}
