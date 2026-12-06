import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/subtitle_position_calculator.dart';

void main() {
  group('mpvSubtitlePosition', () {
    test('at the default offset a picture subtitle stays where the disc put it', () {
      // It was moved a tenth of the frame up from there, and sat high.
      expect(SubtitlePositionCalculator.mpvSubtitlePosition(0.10), 100);
    });

    test('moving the setting moves the picture by as much', () {
      expect(SubtitlePositionCalculator.mpvSubtitlePosition(0.30), 80);
      expect(SubtitlePositionCalculator.mpvSubtitlePosition(0.6), 50);
      // Below the default: it cannot go past the bottom of the frame.
      expect(SubtitlePositionCalculator.mpvSubtitlePosition(0), 100);
    });

    test('an offset past the frame is held at its top', () {
      expect(SubtitlePositionCalculator.mpvSubtitlePosition(1.4), 0);
    });
  });

  group('text moves only as far as the controls cover it', () {
    test('text already above the controls stays put', () {
      expect(SubtitlePositionCalculator.liftForControls(restBottom: 200, controlsHeight: 120), 0);
    });

    test('text under the controls rises just past their top', () {
      // Bottom at 100, controls 120 tall: up to 120 plus the gap.
      expect(
        SubtitlePositionCalculator.liftForControls(restBottom: 100, controlsHeight: 120),
        20 + SubtitlePositionCalculator.controlsGap,
      );
    });

    test('with the controls away nothing moves', () {
      expect(SubtitlePositionCalculator.liftForControls(restBottom: 0, controlsHeight: 0), 0);
    });
  });
}
