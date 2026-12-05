// The settings that take one choice of several are one kind of row: the
// value beside the label, and on a remote a sheet of the choices that opens
// on the one in use.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_image_cache.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_theme.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _english = lookupAppLocalizations(const Locale('en'));

late WidgetRef _ref;

Future<void> _rows(WidgetTester tester, List<Widget> Function(BuildContext, WidgetRef) build) async {
  SharedPreferences.setMockInitialValues({});
  await pumpDpad(
    tester,
    overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
    child: Material(
      child: Consumer(
        builder: (context, ref, _) {
          _ref = ref;
          return ListView(children: build(context, ref));
        },
      ),
    ),
  );
}

/// Opens [label]'s choices by remote and picks [choice] from them.
Future<void> _choose(WidgetTester tester, String label, String choice) async {
  focusNodeIn(find.widgetWithText(SettingsListTile, label).first).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
  final sheet = find.ancestor(of: find.text(choice).last, matching: find.byType(ListView)).first;
  final walk = await walkDpad(tester);
  walk.expectAllReachable(within: sheet);
  Focus.of(tester.element(find.text(choice).last)).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

/// The settings are saved a second after the last change.
Future<void> _saved(WidgetTester tester) => tester.pump(const Duration(seconds: 2));

void main() {
  testWidgets('the theme\'s mode, colour and scheme are drop-downs', (tester) async {
    await _rows(tester, buildClientSettingsTheme);
    for (final label in [_english.mode, _english.color, _english.clientSettingsSchemeVariantTitle]) {
      expect(find.widgetWithText(SettingsListTileEnum, label), findsOneWidget, reason: label);
    }
    await _choose(tester, _english.mode, _english.themeModeDark);
    expect(_ref.read(clientSettingsProvider).themeMode, ThemeMode.dark);
    await _choose(tester, _english.color, 'Chudder Blue');
    expect(_ref.read(clientSettingsProvider).themeColor?.name, 'Chudder Blue');
    await _saved(tester);
  });

  testWidgets('the image cache\'s size, keep time and low memory mode are drop-downs', (tester) async {
    await _rows(tester, buildClientSettingsImageCache);
    for (final label in [_english.imageCacheSize, _english.imageKeepTime, _english.lowMemoryMode]) {
      expect(find.widgetWithText(SettingsListTileEnum, label), findsOneWidget, reason: label);
    }
    // The low memory mode: choosing a cache size or keep time would set the
    // real cache's clean-up going.
    final other = LowMemoryMode.values.firstWhere((mode) => mode != _ref.read(clientSettingsProvider).lowMemoryMode);
    await _choose(tester, _english.lowMemoryMode, other.label(tester.element(find.byType(ListView).first)));
    expect(_ref.read(clientSettingsProvider).lowMemoryMode, other);
    await _saved(tester);
  });

  testWidgets('the subtitle timing step is a drop-down', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpDpad(
      tester,
      overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
      child: const PlayerSettingsPage(),
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(PlayerSettingsPage)));
    final row = find.widgetWithText(SettingsListTileEnum, _english.subtitleTimingStepSetting);
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    await _choose(tester, _english.subtitleTimingStepSetting, '0.5');
    expect(container.read(videoPlayerSettingsProvider).subtitleDelayStepMs, 500);
  });
}
