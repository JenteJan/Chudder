// Adjust quality automatically is set by remote: down to it under the
// streaming qualities, OK to turn it off and on again.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

/// Presses down until [text]'s row has the focus.
Future<void> _downTo(WidgetTester tester, String text) async {
  for (var i = 0; i < 200; i++) {
    // A scope holds the whole page: not a row.
    final node = FocusManager.instance.primaryFocus;
    final focused = node is FocusScopeNode ? null : node?.context;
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
  testWidgets('adjust quality automatically, off and on by remote', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpDpad(
      tester,
      overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
      child: const PlayerSettingsPage(),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(PlayerSettingsPage)));
    expect(container.read(videoPlayerSettingsProvider).adaptiveQuality, isTrue, reason: 'on by default');

    await _downTo(tester, 'Adjust quality automatically');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).adaptiveQuality, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).adaptiveQuality, isTrue);
  });
}
