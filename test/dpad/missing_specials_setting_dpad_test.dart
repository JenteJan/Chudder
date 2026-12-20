// The switch for missing specials on a show's page, by remote: reached from
// the row above it, and flipped with the select key.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_visual.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _english = lookupAppLocalizations(const Locale('en'));

void main() {
  testWidgets('missing specials are switched on and off by remote', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late WidgetRef ref;
    await pumpDpad(
      tester,
      overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
      child: Material(
        child: Consumer(
          builder: (context, widgetRef, _) {
            ref = widgetRef;
            return ListView(children: buildClientSettingsVisual(context, widgetRef, TextEditingController()));
          },
        ),
      ),
    );

    final row = find.widgetWithText(SettingsListTile, _english.settingsShowMissingSpecialsTitle);
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(ref.read(clientSettingsProvider).showMissingSpecials, isFalse, reason: 'hidden by default');

    await expectPress(
      tester,
      from: find.widgetWithText(SettingsListTile, _english.settingsBlurEpisodesTitle),
      key: LogicalKeyboardKey.arrowDown,
      to: row,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ref.read(clientSettingsProvider).showMissingSpecials, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ref.read(clientSettingsProvider).showMissingSpecials, isFalse);

    // The settings are saved a second after the last change.
    await tester.pump(const Duration(seconds: 2));
  });
}
