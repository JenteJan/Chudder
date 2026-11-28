// A bare one-line field (the search bar) is a pill in the pill looks, with no
// square slab behind it; a labelled form field keeps the row's corners.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

import 'dpad/dpad_walk.dart';

Future<void> _pump(WidgetTester tester, ButtonLook look, Widget field) async {
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: dpadLayout(const Size(1280, 800)),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(child: SizedBox(width: 400, child: field)),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

BorderRadius _boxRadius(WidgetTester tester) {
  final box = tester.widget<AnimatedContainer>(
    find.descendant(of: find.byType(OutlinedTextField), matching: find.byType(AnimatedContainer)).first,
  );
  return (box.decoration! as BoxDecoration).borderRadius!.resolve(TextDirection.ltr);
}

void main() {
  for (final look in [ButtonLook.glass, ButtonLook.spotlight]) {
    testWidgets('${look.name}: a search field is a pill', (tester) async {
      await _pump(tester, look, const OutlinedTextField(placeHolder: 'Search...'));
      final height = tester.getSize(find.byType(AnimatedContainer).first).height;
      expect(_boxRadius(tester).topLeft.x, greaterThanOrEqualTo(height / 2));
    });

    testWidgets('${look.name}: a labelled form field keeps the row corners', (tester) async {
      await _pump(tester, look, const OutlinedTextField(label: 'Name'));
      expect(_boxRadius(tester).topLeft.x, lessThan(20));
    });
  }

  testWidgets('classic: a search field keeps the small shape', (tester) async {
    await _pump(tester, ButtonLook.classic, const OutlinedTextField(placeHolder: 'Search...'));
    expect(_boxRadius(tester).topLeft.x, lessThan(20));
  });
}
