import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/util/subtitle_position_calculator.dart';

/// Subtitles clear the player's controls while those are up: libass's lines
/// through mpv's `sub-pos`, set once each time the controls come or go, and
/// the app's own text moving with them rather than jumping. A libass line in
/// the black bar under the picture sat under the seek bar.
void main() {
  group('libass position', () {
    test('with the controls away the lines stay at the setting', () {
      expect(SubtitlePositionCalculator.mpvLiftedPosition(100, 0), 100);
      expect(SubtitlePositionCalculator.mpvLiftedPosition(90, 0), 90);
    });

    test('with them up the lines move up by their share of the window', () {
      expect(SubtitlePositionCalculator.mpvLiftedPosition(100, 0.12), 88);
      // Rounded up, never short of them.
      expect(SubtitlePositionCalculator.mpvLiftedPosition(100, 0.121), 87);
      expect(SubtitlePositionCalculator.mpvLiftedPosition(90, 0.12), 78);
      expect(SubtitlePositionCalculator.mpvLiftedPosition(5, 0.5), 0);
    });

    // libass moves a bottom line by its share of the way from where the line
    // sits to the top of the window: from wherever the script put the line,
    // its foot ends above the controls.
    test('a line at any margin ends above the controls', () {
      const window = 1080.0;
      for (final controls in [90.0, 160.0, 300.0]) {
        final fraction = (controls + SubtitlePositionCalculator.controlsGap) / window;
        final share = (100 - SubtitlePositionCalculator.mpvLiftedPosition(100, fraction)) / 100;
        for (final margin in [0.0, 20.0, 60.0, 120.0]) {
          final foot = margin + (window - margin) * share;
          expect(foot, greaterThanOrEqualTo(controls), reason: 'controls $controls, margin $margin');
        }
      }
    });
  });

  group("the app's text", () {
    Widget host(double controlsHeight) => ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1280,
            height: 720,
            child: SubtitleText(
              subModel: const SubtitleSettingsModel(),
              padding: EdgeInsets.zero,
              offset: const SubtitleSettingsModel().verticalOffset,
              controlsHeight: controlsHeight,
              text: 'A line at the bottom',
            ),
          ),
        ),
      ),
    );

    double bottomOf(WidgetTester tester) => tester.getBottomLeft(find.text('A line at the bottom').last).dy;

    testWidgets('moves up with the controls at once, and back down with their fade', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(host(0));
      await tester.pumpAndSettle();
      final rest = bottomOf(tester);

      // Up in the frame the controls come in: a line that stood low for a
      // moment and then jumped is what the controls used to do.
      await tester.pumpWidget(host(300));
      final lifted = bottomOf(tester);
      expect(lifted, lessThanOrEqualTo(720 - 300 - SubtitlePositionCalculator.controlsGap + 1));
      await tester.pumpAndSettle();
      expect(bottomOf(tester), lifted, reason: 'nothing more to move');

      // Down in step with their fade, not dropped at once.
      await tester.pumpWidget(host(0));
      expect(bottomOf(tester), closeTo(lifted, 1), reason: 'the move down starts where the line was');
      await tester.pump(SubtitlePositionCalculator.liftDuration ~/ 2);
      final halfway = bottomOf(tester);
      expect(halfway, greaterThan(lifted + 1));
      expect(halfway, lessThan(rest - 1));
      await tester.pumpAndSettle();
      expect(bottomOf(tester), closeTo(rest, 0.5));

      // Called back on the way down: up again at once.
      await tester.pumpWidget(host(300));
      await tester.pump(SubtitlePositionCalculator.liftDuration ~/ 2);
      await tester.pumpWidget(host(0));
      await tester.pump(SubtitlePositionCalculator.liftDuration ~/ 3);
      await tester.pumpWidget(host(300));
      expect(bottomOf(tester), closeTo(lifted, 0.5));
    });
  });
}
