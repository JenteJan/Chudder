// The grid poster size in the visual settings, by remote: a switch under the
// poster size sets grids apart, and its slider, indented under it, is reached
// and moved with the arrows.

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
import 'package:chudder/widgets/shared/fladder_slider.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _english = lookupAppLocalizations(const Locale('en'));

void main() {
  testWidgets('the grid poster size is set apart, moved and joined again by remote', (tester) async {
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

    final toggle = find.widgetWithText(SettingsListTile, _english.settingsGridPosterSizeSeparate);
    await tester.scrollUntilVisible(toggle, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(ref.read(clientSettingsProvider).gridPosterSize, isNull, reason: 'grids follow the poster size');
    expect(find.text(_english.settingsGridPosterSize), findsNothing);

    // Down from the poster size's slider to the switch.
    await expectPress(
      tester,
      from: find.byType(FladderSlider).first,
      key: LogicalKeyboardKey.arrowDown,
      to: toggle,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final posterSize = ref.read(clientSettingsProvider).posterSize;
    expect(ref.read(clientSettingsProvider).gridPosterSize, posterSize, reason: 'starts where the posters are');
    expect(find.text(_english.settingsGridPosterSize), findsOneWidget);
    expect(
      tester.getTopLeft(find.text(_english.settingsGridPosterSize)).dx,
      greaterThan(tester.getTopLeft(find.text(_english.settingsGridPosterSizeSeparate)).dx),
      reason: 'indented under its switch',
    );

    // Down onto the grid's own slider, and right makes grids bigger only.
    await expectPress(
      tester,
      from: toggle,
      key: LogicalKeyboardKey.arrowDown,
      to: find.byType(FladderSlider).last,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final settings = ref.read(clientSettingsProvider);
    expect(settings.gridPosterSize, greaterThan(posterSize));
    expect(settings.posterSize, posterSize);

    // Off again: grids follow the poster size.
    await expectPress(tester, from: find.byType(FladderSlider).last, key: LogicalKeyboardKey.arrowUp, to: toggle);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(ref.read(clientSettingsProvider).gridPosterSize, isNull);
    expect(ref.read(clientSettingsProvider).gridPosterMultiplier, posterSize);

    // The settings are saved a second after the last change.
    await tester.pump(const Duration(seconds: 2));
  });
}
