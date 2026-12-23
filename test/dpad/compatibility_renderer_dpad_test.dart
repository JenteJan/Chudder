// "Compatibility renderer (legacy)" is reached and switched by remote on
// Windows and the Mac, and is not offered elsewhere.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

const _title = 'Compatibility renderer (legacy)';

Future<ProviderContainer> _open(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  await pumpDpad(
    tester,
    overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
    child: const PlayerSettingsPage(),
  );
  final container = ProviderScope.containerOf(tester.element(find.byType(PlayerSettingsPage)));
  container.read(videoPlayerSettingsProvider.notifier).state = container
      .read(videoPlayerSettingsProvider)
      .copyWith(playerOptions: PlayerOptions.libMPV);
  await tester.pumpAndSettle();
  return container;
}

/// Presses down until [text]'s row has the focus.
Future<void> _downTo(WidgetTester tester, String text) async {
  for (var i = 0; i < 200; i++) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null &&
        find.descendant(of: find.byWidget(focused.widget), matching: find.text(text)).evaluate().isNotEmpty) {
      return;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
  }
  fail('never reached "$text"');
}

void main() {
  testWidgets('off by default; on and off again by remote', (tester) async {
    final container = await _open(tester);
    expect(container.read(videoPlayerSettingsProvider).mpvRenderer, 'gpu-next');

    await _downTo(tester, _title);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).compatibilityRenderer, isTrue);
    expect(container.read(videoPlayerSettingsProvider).mpvRenderer, 'gpu');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).compatibilityRenderer, isFalse);
    expect(container.read(videoPlayerSettingsProvider).mpvRenderer, 'gpu-next');
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.macOS}));

  testWidgets('not offered where mpv draws with gpu only', (tester) async {
    await _open(tester);
    // Down through the whole page: the row never takes the focus.
    for (var i = 0; i < 120; i++) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused != null) {
        expect(find.descendant(of: find.byWidget(focused.widget), matching: find.text(_title)), findsNothing);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(find.text(_title), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.linux}));
}
