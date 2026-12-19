import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'support/vobsub_writer.dart';

const _pixels = [1, 1, 1, 1, 2, 2, 2, 2];

/// The handoff's lab track, when verify.ps1 (or anyone) copied it to TEMP.
File get _labTrack => File('${Platform.environment['TEMP'] ?? Directory.systemTemp.path}/chudder-lab-vobsub.mks');

/// Parses [bytes] and decodes every picture: a FormatException is the only
/// failure allowed.
void _survives(Uint8List bytes, String what) {
  try {
    for (final set in parseVobSub(bytes).sets) {
      set.decode();
    }
  } on FormatException {
    // Fine: the app hands the track back to the player.
  } catch (error, stack) {
    fail('$what: ${error.runtimeType}: $error\n$stack');
  }
}

Uint8List _mutate(Uint8List source, math.Random random) {
  final bytes = Uint8List.fromList(source);
  switch (random.nextInt(4)) {
    case 0: // a few random bytes
      for (var i = random.nextInt(8) + 1; i > 0; i--) {
        bytes[random.nextInt(bytes.length)] = random.nextInt(256);
      }
      return bytes;
    case 1: // truncated
      return bytes.sublist(0, random.nextInt(bytes.length));
    case 2: // a run of 0xff or 0x00 (all-ones sizes, zero markers)
      final at = random.nextInt(bytes.length);
      bytes.fillRange(at, math.min(bytes.length, at + random.nextInt(6) + 1), random.nextBool() ? 0xff : 0);
      return bytes;
    default: // bit flips
      for (var i = random.nextInt(16) + 1; i > 0; i--) {
        final at = random.nextInt(bytes.length);
        bytes[at] ^= 1 << random.nextInt(8);
      }
      return bytes;
  }
}

void main() {
  group('fuzz', () {
    final seeds = <String, Uint8List>{
      'plain': matroska(
        clusters: [
          for (var i = 0; i < 4; i++) (i * 1000, blockGroup(1, 0, spu(_pixels, 4), duration: 500)),
          (5000, simpleBlock(1, 0, spu(_pixels, 4, stop: null))),
        ],
      ),
      'zlib': () {
        const track = VobSubTrack(encodings: [(0, 3, 0, [])]);
        return matroska(
          tracks: const [track],
          clusters: [
            for (var i = 0; i < 4; i++) (i * 1000, blockGroup(1, 0, track.store(spu(_pixels, 4)), duration: 500)),
          ],
        );
      }(),
      'laced': matroska(
        clusters: [
          for (final lacing in [1, 2, 3])
            (
              lacing * 1000,
              blockGroup(1, 0, const [], frames: [spu(_pixels, 4), spu(_pixels, 4)], lacing: lacing, duration: 400),
            ),
        ],
      ),
      'unknown size': matroska(
        unknownClusterSize: true,
        clusters: [(0, blockGroup(1, 0, spu(_pixels, 4), duration: 500)), (1000, simpleBlock(1, 0, spu(_pixels, 4)))],
      ),
    };

    for (final MapEntry(key: name, value: seed) in seeds.entries) {
      test('$name: 3000 damaged copies are read or refused, never crash', () {
        expect(parseVobSub(seed).sets, isNotEmpty);
        final random = math.Random(name.hashCode);
        for (var round = 0; round < 3000; round++) {
          _survives(_mutate(seed, random), '$name round $round');
        }
      });
    }

    test('the lab track: 3000 damaged copies', () {
      final source = _labTrack.readAsBytesSync();
      expect(parseVobSub(source).sets, isNotEmpty);
      final random = math.Random(19);
      for (var round = 0; round < 3000; round++) {
        _survives(_mutate(source, random), 'lab round $round');
      }
    }, skip: _labTrack.existsSync() ? false : 'copy chudder-lab-vobsub.mks to TEMP (verify.ps1 does)');

    test('random bytes, with and without a Matroska segment around them', () {
      final random = math.Random(5);
      for (var round = 0; round < 3000; round++) {
        final noise = List.generate(random.nextInt(400), (_) => random.nextInt(256));
        _survives(Uint8List.fromList(noise), 'noise $round');
        _survives(Uint8List.fromList(ebml(0x18538067, noise)), 'segment $round');
        _survives(
          Uint8List.fromList(
            ebml(0x18538067, [
              ...const VobSubTrack().entry.let((entry) => ebml(0x1654ae6b, entry)),
              ...ebml(0x1f43b675, [
                ...ebml(0xe7, [0]),
                ...ebml(0xa3, [0x81, 0, 0, 0, ...noise]),
              ]),
            ]),
          ),
          'block $round',
        );
      }
    });
  });
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
