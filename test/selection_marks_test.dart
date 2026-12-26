// Which control is selected has to read at a glance: glass rings it, on a
// white button with a gap between, and play never looks selected when it is not.
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'dpad/dpad_walk.dart';

Future<void> _pump(WidgetTester tester, ButtonLook look, Brightness brightness, Widget child) async {
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(brightness), DynamicSchemeVariant.tonalSpot, look: look);
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AdaptiveLayout(
        data: dpadLayout(const Size(1280, 720)),
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
  await tester.pump();
}

LookFocusMarkPainter? _mark(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.descendant(of: find.byType(LookButton), matching: find.byType(CustomPaint)))
    .map((paint) => paint.foregroundPainter)
    .whereType<LookFocusMarkPainter>()
    .firstOrNull;

void main() {
  Widget button(LookRole role) => LookButton(role: role, forceFocused: true, onTap: () {}, child: const Text('Play'));

  testWidgets('glass rings a white button in white, with a dark gap between', (tester) async {
    await _pump(tester, ButtonLook.glass, Brightness.dark, button(LookRole.primary));
    final mark = _mark(tester)!;
    expect(mark.ring.computeLuminance(), greaterThan(0.5));
    expect(mark.strongGap, isTrue);
    expect(mark.edge.computeLuminance(), lessThan(0.1));
    expect(mark.edge.a, 1);
  });

  testWidgets('glass rings a see-through button without a gap, dark in the light theme', (tester) async {
    await _pump(tester, ButtonLook.glass, Brightness.dark, button(LookRole.secondary));
    expect(_mark(tester)!.ring.computeLuminance(), greaterThan(0.5));
    expect(_mark(tester)!.strongGap, isFalse);
    await _pump(tester, ButtonLook.glass, Brightness.light, button(LookRole.secondary));
    expect(_mark(tester)!.ring.computeLuminance(), lessThan(0.5));
  });

  for (final look in ButtonLook.values) {
    testWidgets('${look.name}: play rests on a see-through disc with a light glyph', (tester) async {
      await _pump(
        tester,
        look,
        Brightness.dark,
        PlayerControlsTheme(child: PlayerControlGroup(children: [PlayerPlayButton(playing: true, onPressed: () {})])),
      );
      final button = tester.widget<LookButton>(
        find.descendant(of: find.byType(PlayerPlayButton), matching: find.byType(LookButton)),
      );
      expect(button.fill!.a, lessThan(0.5));
      expect(button.content!.computeLuminance(), greaterThan(0.5));
      expect(_mark(tester), isNull);
    });
  }
}
