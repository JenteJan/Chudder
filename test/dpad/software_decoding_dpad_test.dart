// "Allow software decoding" is reached and switched by remote, for either
// player.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

Future<ProviderContainer> _open(WidgetTester tester, PlayerOptions player) async {
  SharedPreferences.setMockInitialValues({});
  await pumpDpad(
    tester,
    overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
    child: const PlayerSettingsPage(),
  );
  final container = ProviderScope.containerOf(tester.element(find.byType(PlayerSettingsPage)));
  container.read(videoPlayerSettingsProvider.notifier).state = container
      .read(videoPlayerSettingsProvider)
      .copyWith(playerOptions: player);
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
  testWidgets('Android\'s own player cannot ask whether anybody is watching, and is not offered it', (tester) async {
    leanBackMode = true;
    MediaControlsWrapper.useSystemMediaSession = false;
    addTearDown(() {
      leanBackMode = false;
      MediaControlsWrapper.useSystemMediaSession = true;
    });
    await _open(tester, PlayerOptions.libMPV);
    final row = find.text("Ask if I'm still watching", skipOffstage: false);
    await tester.scrollUntilVisible(row, 300, scrollable: find.byType(Scrollable).first);
    expect(row, findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(PlayerSettingsPage)));
    final settings = container.read(videoPlayerSettingsProvider.notifier);
    settings.state = settings.state.copyWith(playerOptions: PlayerOptions.nativePlayer);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
  });

  testWidgets('off on Android; on and off again by remote', (tester) async {
    final container = await _open(tester, PlayerOptions.libMPV);
    expect(container.read(videoPlayerSettingsProvider).softwareDecodingAllowed, isFalse);

    await _downTo(tester, 'Allow software decoding');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).softwareDecodingAllowed, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).allowSoftwareDecoding, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('on a computer it starts on', (tester) async {
    final container = await _open(tester, PlayerOptions.libMPV);
    await _downTo(tester, 'Allow software decoding');
    expect(container.read(videoPlayerSettingsProvider).softwareDecodingAllowed, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(videoPlayerSettingsProvider).softwareDecodingAllowed, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
