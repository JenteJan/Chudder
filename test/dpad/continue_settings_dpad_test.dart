// The Continue watching settings, by remote: the half-watched episodes choice
// shows with the combined row, and can be changed without a pointer.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_continue.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

Future<List<Override>> _overrides() async {
  SharedPreferences.setMockInitialValues({});
  return [
    ...playerFakes,
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
  ];
}

void main() {
  testWidgets('every control is reachable, and the choice changes by Enter', (tester) async {
    late WidgetRef widgetRef;
    await pumpDpad(
      tester,
      overrides: await _overrides(),
      child: Material(
        child: Consumer(builder: (context, ref, _) {
          widgetRef = ref;
          return ListView(children: buildClientSettingsContinue(context, ref));
        }),
      ),
    );
    expect(find.text('Half-watched episodes'), findsOneWidget);
    expect(find.text('Last watched'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(ListView));

    focusNodeIn(find.widgetWithText(SettingsListTile, 'Half-watched episodes')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('All unfinished'), findsOneWidget);

    // The sheet's choices are all in reach of the arrows.
    final sheet = find.ancestor(of: find.text('All unfinished'), matching: find.byType(ListView)).first;
    final menu = await walkDpad(tester);
    menu.expectAllReachable(within: sheet);

    Focus.of(tester.element(find.text('All unfinished'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(widgetRef.read(homeSettingsProvider).continueEpisodes, ContinueEpisodes.all);
  });

  testWidgets('with the rows apart the choice is not offered', (tester) async {
    late WidgetRef widgetRef;
    await pumpDpad(
      tester,
      overrides: await _overrides(),
      child: Material(
        child: Consumer(builder: (context, ref, _) {
          widgetRef = ref;
          return ListView(children: buildClientSettingsContinue(context, ref));
        }),
      ),
    );
    widgetRef.read(homeSettingsProvider.notifier).update((value) => value.copyWith(nextUp: HomeNextUp.separate));
    await tester.pumpAndSettle();
    expect(find.text('Half-watched episodes'), findsNothing);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(ListView));
  });

  testWidgets('the shows hidden from Next up: listed, each put back by Enter', (tester) async {
    late WidgetRef widgetRef;
    await pumpDpad(
      tester,
      overrides: await _overrides(),
      child: Material(
        child: Consumer(builder: (context, ref, _) {
          widgetRef = ref;
          return ListView(children: buildClientSettingsContinue(context, ref));
        }),
      ),
    );
    expect(find.text('No shows hidden'), findsOneWidget);
    widgetRef.read(hiddenSeriesProvider.notifier).hide('a', 'Show A');
    widgetRef.read(hiddenSeriesProvider.notifier).hide('b', 'Show B');
    await tester.pumpAndSettle();
    expect(find.text('2 shows'), findsOneWidget);

    focusNodeIn(find.widgetWithText(SettingsListTile, 'Hidden from Next up')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(HiddenSeriesDialog), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.byType(HiddenSeriesDialog));
    walk.expectAllReachable(within: find.byType(HiddenSeriesDialog));

    Focus.of(tester.element(find.text('Show A'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(widgetRef.read(hiddenSeriesIdsProvider), {'b'});
    expect(find.text('Show A'), findsNothing);
    // The push of the change to the account.
    await tester.pump(const Duration(seconds: 10));
  });
}
