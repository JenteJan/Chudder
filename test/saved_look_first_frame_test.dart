// ignore_for_file: deprecated_member_use
// The first frame of a start is already in the saved look: no default colours
// that fade into the chosen ones, and the system's colours from last time
// until it hands them over again.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/util/custom_color_themes.dart';
import 'package:chudder/widgets/shared/adaptive_color.dart';

CorePalette _palette(int color) => CorePalette.of(color);

void main() {
  // What the system hands over when asked; null where it has no colours.
  List<int>? system;

  setUp(() => system = null);

  void mockSystem(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      DynamicColorPlugin.channel,
      (call) async =>
          call.method == DynamicColorPlugin.methodName && system != null ? Int32List.fromList(system!) : null,
    );
  }

  /// The colours of every dark theme the app was built with, in order.
  Future<List<ColorScheme>> start(WidgetTester tester, SharedPreferences prefs) async {
    final built = <ThemeData>[];
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: AdaptiveColor(
        child: (dark, light) {
          if (built.isEmpty || !identical(built.last, dark)) built.add(dark);
          return const SizedBox();
        },
      ),
    ));
    await tester.pumpAndSettle();
    return built.map((theme) => theme.colorScheme).toList();
  }

  testWidgets('the saved settings are there before the first frame', (tester) async {
    final saved = ClientSettingsModel.defaultModel().copyWith(themeMode: ThemeMode.light, posterSize: 1.25);
    SharedPreferences.setMockInitialValues({'clientSettings': jsonEncode(saved.toJson())});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
    addTearDown(container.dispose);

    final settings = container.read(clientSettingsProvider);
    expect(settings.themeMode, ThemeMode.light);
    expect(settings.posterSize, 1.25);
  });

  testWidgets('settings that cannot be read are the default ones', (tester) async {
    SharedPreferences.setMockInitialValues({'clientSettings': '{not json'});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
    addTearDown(container.dispose);

    expect(container.read(clientSettingsProvider).themeMode, ClientSettingsModel.defaultModel().themeMode);
  });

  testWidgets('the system colours of last time are used at once, a changed wallpaper follows', (tester) async {
    mockSystem(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    system = _palette(0xFFB3261E).asList();
    final first = await start(tester, prefs);
    expect(first, hasLength(2), reason: 'nothing was kept yet');

    expect(await start(tester, prefs), [first.last]);

    system = _palette(0xFF1E6FB3).asList();
    final changed = await start(tester, prefs);
    expect(changed, hasLength(2));
    expect(changed.first, first.last);
    expect(changed.last, isNot(first.last));
    expect(await start(tester, prefs), [changed.last]);

    // Moved to a device without colours of its own.
    system = null;
    final none = await start(tester, prefs);
    expect(none.last, first.first);
    expect(AdaptiveColorState.systemColors.value, isFalse);
    expect(await start(tester, prefs), [first.first]);
  });

  testWidgets('with a preset chosen, the system colours make no new themes', (tester) async {
    mockSystem(tester);
    final saved = ClientSettingsModel.defaultModel().copyWith(themeColor: ColorThemes.values.first);
    SharedPreferences.setMockInitialValues({'clientSettings': jsonEncode(saved.toJson())});
    final prefs = await SharedPreferences.getInstance();
    system = _palette(0xFFB3261E).asList();

    expect(await start(tester, prefs), hasLength(1));
  });
}
