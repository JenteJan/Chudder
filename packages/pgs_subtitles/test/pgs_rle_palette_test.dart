import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

void main() {
  group('decodePgsRle', () {
    test('reads every kind of run', () {
      final data = Uint8List.fromList([
        7, // one pixel of 7
        0x00, 0x03, // three of 0
        0x00, 0x40 | 0x00, 0x02, // two of 0, long form
        0x00, 0x80 | 0x02, 9, // two of 9
        0x00, 0xC0 | 0x00, 0x03, 5, // three of 5, long form
        0x00, 0x00, // end of line
        0x00, 0x8B, 4, // eleven of 4
        0x00, 0x00,
      ]);
      final pixels = decodePgsRle(data, 11, 2);
      expect(pixels.sublist(0, 11), [7, 0, 0, 0, 0, 0, 9, 9, 5, 5, 5]);
      expect(pixels.sublist(11), List.filled(11, 4));
    });

    test('cuts a line that runs long and leaves a short one transparent', () {
      final data = Uint8List.fromList([
        0x00, 0x86, 3, // six of 3 on a line four wide
        0x00, 0x00,
        2, // one pixel, then the line ends early
        0x00, 0x00,
      ]);
      final pixels = decodePgsRle(data, 4, 2);
      expect(pixels, [3, 3, 3, 3, 2, 0, 0, 0]);
    });

    test('stops at the end of the data without throwing', () {
      final pixels = decodePgsRle(Uint8List.fromList([1, 1, 0x00]), 4, 2);
      expect(pixels, [1, 1, 0, 0, 0, 0, 0, 0]);
    });

    test('rejects a picture with no size', () {
      expect(() => decodePgsRle(Uint8List(0), 0, 3), throwsA(isA<PgsFormatException>()));
    });

    test('decodes what encodePgsRle writes, long runs included', () {
      final random = Random(7);
      const width = 20000, height = 3;
      final pixels = Uint8List(width * height);
      for (var i = 0; i < pixels.length;) {
        final run = random.nextInt(300) + 1;
        final color = random.nextInt(4) == 0 ? 0 : random.nextInt(256);
        pixels.fillRange(i, min(i + run, pixels.length), color);
        i += run;
      }
      // A run longer than the longest code can say.
      pixels.fillRange(0, 17000, 6);
      final encoded = encodePgsRle(pixels, width, height);
      expect(decodePgsRle(encoded, width, height), pixels);
    });
  });

  group('palette', () {
    void expectColor(int argb, int a, int r, int g, int b) {
      expect(argb >>> 24, a, reason: 'alpha');
      expect((argb >> 16) & 0xff, closeTo(r, 2), reason: 'red');
      expect((argb >> 8) & 0xff, closeTo(g, 2), reason: 'green');
      expect(argb & 0xff, closeTo(b, 2), reason: 'blue');
    }

    test('converts limited range BT.709', () {
      expectColor(pgsYCbCrToArgb(235, 128, 128, 255, PgsColorMatrix.bt709), 255, 255, 255, 255);
      expectColor(pgsYCbCrToArgb(16, 128, 128, 255, PgsColorMatrix.bt709), 255, 0, 0, 0);
      expectColor(pgsYCbCrToArgb(63, 102, 240, 128, PgsColorMatrix.bt709), 128, 255, 0, 0);
    });

    test('converts limited range BT.601', () {
      // Pure red in BT.601: Y 81, Cb 90, Cr 240.
      expectColor(pgsYCbCrToArgb(81, 90, 240, 255, PgsColorMatrix.bt601), 255, 255, 0, 0);
      // The BT.709 red read as BT.601 is not red.
      final wrong = pgsYCbCrToArgb(63, 102, 240, 255, PgsColorMatrix.bt601);
      expect((wrong >> 16) & 0xff, lessThan(245));
    });

    test('picks the matrix by presentation height', () {
      expect(PgsColorMatrix.forHeight(1080), PgsColorMatrix.bt709);
      expect(PgsColorMatrix.forHeight(720), PgsColorMatrix.bt709);
      expect(PgsColorMatrix.forHeight(576), PgsColorMatrix.bt601);
      expect(PgsColorMatrix.forHeight(480), PgsColorMatrix.bt601);
    });

    test('premultiplies for Flutter and leaves undefined entries transparent', () {
      final palette = PgsPalette.empty(0).withEntries(1, {1: 0x80FF8000});
      final premultiplied = palette.toRgbaWords(premultiplied: true);
      expect(premultiplied[1] & 0xff, 128); // red
      expect((premultiplied[1] >> 8) & 0xff, 64); // green
      expect((premultiplied[1] >> 16) & 0xff, 0); // blue
      expect(premultiplied[1] >>> 24, 128); // alpha
      final straight = palette.toRgbaWords(premultiplied: false);
      expect(straight[1] & 0xff, 255);
      expect(premultiplied[0], 0);
      expect(premultiplied[200], 0);
    });

    test('an update leaves the palette it was made from alone', () {
      final first = PgsPalette.empty(0).withEntries(0, {1: 0xFFFFFFFF});
      final second = first.withEntries(1, {1: 0xFF000000, 2: 0xFFFFFFFF});
      expect(first[1], 0xFFFFFFFF);
      expect(first[2], 0);
      expect(second[1], 0xFF000000);
      expect(first.sameColorsAs(second), isFalse);
      expect(second.sameColorsAs(second.withEntries(2, {})), isTrue);
    });
  });
}
