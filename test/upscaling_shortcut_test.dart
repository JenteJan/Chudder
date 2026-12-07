// The sharper scaling shortcut: U steps the tier Off - Sharp - Best and
// round on the film playing, and names the tier now in use for a moment.
// Windows only, like the setting.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/key_combinations.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/video_player/components/video_player_scaling_indicator.dart';

import 'dpad/dpad_fakes.dart';
import 'dpad/dpad_walk.dart';

Future<ProviderContainer> _pump(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  await pumpDpad(
    tester,
    overrides: [
      ...playerFakes,
      sharedPreferencesProvider.overrideWithValue(
        await SharedPreferences.getInstance(),
      ),
    ],
    child: const Material(
      child: Stack(children: [VideoPlayerScalingIndicator()]),
    ),
  );
  return ProviderScope.containerOf(
    tester.element(find.byType(VideoPlayerScalingIndicator)),
  );
}

/// How visible the notice is (its fade's opacity).
double _opacity(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.descendant(
        of: find.byType(VideoPlayerScalingIndicator),
        matching: find.byType(AnimatedOpacity),
      ),
    )
    .opacity;

void main() {
  test('the tiers step round', () {
    expect(VideoUpscaling.off.next, VideoUpscaling.sharp);
    expect(VideoUpscaling.sharp.next, VideoUpscaling.best);
    expect(VideoUpscaling.best.next, VideoUpscaling.off);
  });

  test('U by default, and listed on Windows only', () {
    expect(
      VideoPlayerSettingsModel()
          .currentShortcuts[VideoHotKeys.cycleUpscaling]
          ?.key,
      LogicalKeyboardKey.keyU,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(VideoHotKeys.cycleUpscaling.appliesHere, isTrue);
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.android,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        VideoHotKeys.cycleUpscaling.appliesHere,
        isFalse,
        reason: '$platform',
      );
    }
    debugDefaultTargetPlatformOverride = null;
    // No other default takes U.
    final defaults = VideoPlayerSettingsModel().currentShortcuts;
    final onU = defaults.entries.where(
      (entry) =>
          entry.value.key == LogicalKeyboardKey.keyU ||
          entry.value.altKey == LogicalKeyboardKey.keyU,
    );
    expect(onU.map((entry) => entry.key), [VideoHotKeys.cycleUpscaling]);
  });

  testWidgets('each press steps the tier and names it', (tester) async {
    final container = await _pump(tester);
    expect(_opacity(tester), 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
    await tester.pump();
    expect(
      container.read(videoPlayerSettingsProvider).upscaling,
      VideoUpscaling.sharp,
    );
    expect(find.text('Sharper scaling: Sharp'), findsOneWidget);
    expect(_opacity(tester), 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
    await tester.pump();
    expect(
      container.read(videoPlayerSettingsProvider).upscaling,
      VideoUpscaling.best,
    );
    // At Best, what the shader is tuned for on this film.
    expect(find.text('Sharper scaling: Best · Film'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
    await tester.pump();
    expect(
      container.read(videoPlayerSettingsProvider).upscaling,
      VideoUpscaling.off,
    );
    expect(find.text('Sharper scaling: Off'), findsOneWidget);

    // Gone a moment after the last press.
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    expect(_opacity(tester), 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a rebound key steps it instead', (tester) async {
    final container = await _pump(tester);
    container
        .read(videoPlayerSettingsProvider.notifier)
        .setShortcuts(
          MapEntry(
            VideoHotKeys.cycleUpscaling,
            KeyCombination(key: LogicalKeyboardKey.keyY),
          ),
        );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
    await tester.pump();
    expect(
      container.read(videoPlayerSettingsProvider).upscaling,
      VideoUpscaling.off,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyY);
    await tester.pump();
    expect(
      container.read(videoPlayerSettingsProvider).upscaling,
      VideoUpscaling.sharp,
    );
    await tester.pump(const Duration(seconds: 2));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('elsewhere the key does nothing', (tester) async {
    final container = await _pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyU);
    await tester.pump();
    expect(
      container.read(videoPlayerSettingsProvider).upscaling,
      VideoUpscaling.off,
    );
    expect(_opacity(tester), 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
