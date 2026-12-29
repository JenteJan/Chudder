// Audio passthrough is set by remote: the switch, then a format under it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'all_player_settings.dart';

import '../helpers/look_capture.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

Future<ProviderContainer> _open(WidgetTester tester, {Size size = tvSize}) async {
  SharedPreferences.setMockInitialValues({});
  await pumpDpad(
    tester,
    overrides: [
      ...playerFakes,
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    ],
    size: size,
    child: const AllPlayerSettings(),
  );
  final container = ProviderScope.containerOf(tester.element(find.byType(AllPlayerSettings)));
  container.read(videoPlayerSettingsProvider.notifier).state =
      container.read(videoPlayerSettingsProvider).copyWith(playerOptions: PlayerOptions.libMPV);
  await tester.pumpAndSettle();
  return container;
}

/// Presses down until [text]'s row has the focus.
Future<void> _downTo(WidgetTester tester, String text) async {
  for (var i = 0; i < 200; i++) {
    final focused = FocusManager.instance.primaryFocus?.context;
    // Before the first press it is the page as a whole.
    if (focused != null &&
        FocusManager.instance.primaryFocus is! FocusScopeNode &&
        find.descendant(of: find.byWidget(focused.widget), matching: find.text(text)).evaluate().isNotEmpty) {
      return;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
  }
  fail('never reached "$text"');
}

void main() {
  testWidgets('on Android it says what turning the TV up and down from a phone takes', (tester) async {
    final container = await _open(tester, size: const Size(420, 900));
    container.read(videoPlayerSettingsProvider.notifier)
      ..setAudioPassthrough(true)
      ..setSurroundVolume(SurroundVolume.device);
    await tester.pumpAndSettle();
    await _downTo(tester, 'Volume of surround sound');
    expect(find.textContaining('HDMI (CEC)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await lookCaptureAfter(tester, 'passthrough');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('passthrough on, then a format, by remote', (tester) async {
    final container = await _open(tester);
    expect(find.text('Dolby TrueHD (Atmos)'), findsNothing);

    await _downTo(tester, 'Audio passthrough');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).audioPassthrough, isTrue);

    // Who turns it up and down: in Chudder unless chosen otherwise.
    await _downTo(tester, 'Volume of surround sound');
    await lookCaptureAfter(tester, 'passthrough');
    expect(container.read(videoPlayerSettingsProvider).surroundVolume, SurroundVolume.chudder);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await _downTo(tester, 'On the TV or receiver');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).surroundVolume, SurroundVolume.device);
    expect(find.textContaining("Chudder's volume does nothing on those films"), findsOneWidget);
    expect(find.textContaining('are not amplified'), findsOneWidget, reason: 'the maximum volume says so too');
    await lookCaptureAfter(tester, 'passthrough');

    // The formats show under it, the common three already on.
    expect(container.read(videoPlayerSettingsProvider).passthroughFormats, ['ac3', 'eac3', 'dts']);
    await _downTo(tester, 'Dolby TrueHD (Atmos)');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).passthroughFormats, contains('truehd'));
    // Offered on desktops; on Android only with Chudder's own libmpv.
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
