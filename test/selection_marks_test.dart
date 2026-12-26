// Which control is selected has to read at a glance: glass rings it, on a
// white button with a gap between, and play never looks selected when it is not.
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/screens/shared/media/components/card_hover_controls.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'dpad/dpad_walk.dart';

Future<void> _pump(
  WidgetTester tester,
  ButtonLook look,
  Brightness brightness,
  Widget child,
) async {
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(brightness),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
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
    .widgetList<CustomPaint>(
      find.descendant(
        of: find.byType(LookButton),
        matching: find.byType(CustomPaint),
      ),
    )
    .map((paint) => paint.foregroundPainter)
    .whereType<LookFocusMarkPainter>()
    .firstOrNull;

void main() {
  Widget button(LookRole role, {Color? fill, Color? content}) => LookButton(
    role: role,
    fill: fill,
    content: content,
    forceFocused: true,
    onTap: () {},
    child: const Text('Play'),
  );

  testWidgets('glass rings a white button in white, with a dark gap between', (
    tester,
  ) async {
    await _pump(
      tester,
      ButtonLook.glass,
      Brightness.dark,
      button(LookRole.secondary, fill: Colors.white, content: Colors.black),
    );
    final mark = _mark(tester)!;
    expect(mark.ring.computeLuminance(), greaterThan(0.5));
    expect(mark.strongGap, isTrue);
    expect(mark.edge.computeLuminance(), lessThan(0.1));
    expect(mark.edge.a, 1);
  });

  testWidgets(
    'glass rings the light theme\'s dark button in dark, with a light gap between',
    (tester) async {
      await _pump(
        tester,
        ButtonLook.glass,
        Brightness.light,
        button(LookRole.secondary, fill: Colors.black, content: Colors.white),
      );
      final mark = _mark(tester)!;
      expect(mark.ring.computeLuminance(), lessThan(0.1));
      expect(mark.strongGap, isTrue);
      expect(mark.edge.computeLuminance(), greaterThan(0.5));
    },
  );

  testWidgets(
    'glass rings a see-through button without a gap, dark in the light theme',
    (tester) async {
      await _pump(
        tester,
        ButtonLook.glass,
        Brightness.dark,
        button(LookRole.secondary),
      );
      expect(_mark(tester)!.ring.computeLuminance(), greaterThan(0.5));
      expect(_mark(tester)!.strongGap, isFalse);
      await _pump(
        tester,
        ButtonLook.glass,
        Brightness.light,
        button(LookRole.secondary),
      );
      expect(_mark(tester)!.ring.computeLuminance(), lessThan(0.5));
    },
  );

  Color fillOf(WidgetTester tester) =>
      (tester
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: find.byType(LookButton),
                      matching: find.byType(AnimatedContainer),
                    ),
                  )
                  .decoration!
              as BoxDecoration)
          .color!;

  for (final brightness in Brightness.values) {
    testWidgets('glass main buttons are frosted, never solid: $brightness', (
      tester,
    ) async {
      await _pump(
        tester,
        ButtonLook.glass,
        brightness,
        LookButton(
          role: LookRole.primary,
          onTap: () {},
          child: const Text('Save'),
        ),
      );
      expect(fillOf(tester).a, lessThan(0.5));
      final fab = Theme.of(
        tester.element(find.byType(LookButton)),
      ).floatingActionButtonTheme.backgroundColor!;
      final light = fab.computeLuminance();
      expect(light, brightness == Brightness.dark ? lessThan(0.3) : greaterThan(0.4));
    });
  }

  testWidgets('the play disc on a card reads on a white picture in glass', (
    tester,
  ) async {
    await _pump(
      tester,
      ButtonLook.glass,
      Brightness.dark,
      CardHoverPlay(onPressed: () {}),
    );
    expect(
      Color.alphaBlend(fillOf(tester), Colors.white).computeLuminance(),
      lessThan(0.25),
    );
  });

  testWidgets('the other looks keep their accent main button', (tester) async {
    for (final look in [ButtonLook.classic, ButtonLook.spotlight]) {
      await _pump(
        tester,
        look,
        Brightness.dark,
        CardHoverPlay(onPressed: () {}),
      );
      final scheme = Theme.of(
        tester.element(find.byType(LookButton)),
      ).colorScheme;
      expect(fillOf(tester), scheme.primary);
    }
  });

  testWidgets(
    'play on its own over the picture is dark enough for its glyph on a white scene',
    (tester) async {
      await _pump(
        tester,
        ButtonLook.glass,
        Brightness.dark,
        PlayerPlayButton(playing: true, onPressed: () {}),
      );
      final button = tester.widget<LookButton>(find.byType(LookButton));
      expect(
        Color.alphaBlend(button.fill!, Colors.white).computeLuminance(),
        lessThan(0.45),
      );
    },
  );

  testWidgets(
    'play on a bar of the light theme is drawn in that theme\'s ink',
    (tester) async {
      await _pump(
        tester,
        ButtonLook.glass,
        Brightness.light,
        PlayerControlPlace(
          overMedia: false,
          child: PlayerPlayButton(playing: true, onPressed: () {}),
        ),
      );
      expect(
        tester
            .widget<LookButton>(find.byType(LookButton))
            .content!
            .computeLuminance(),
        lessThan(0.1),
      );
    },
  );

  for (final look in ButtonLook.values) {
    testWidgets(
      '${look.name}: play rests on a see-through disc with a light glyph',
      (tester) async {
        await _pump(
          tester,
          look,
          Brightness.dark,
          PlayerControlsTheme(
            child: PlayerControlGroup(
              children: [PlayerPlayButton(playing: true, onPressed: () {})],
            ),
          ),
        );
        final button = tester.widget<LookButton>(
          find.descendant(
            of: find.byType(PlayerPlayButton),
            matching: find.byType(LookButton),
          ),
        );
        expect(
          button.fill!.computeLuminance() * button.fill!.a,
          lessThan(0.25),
          reason: 'white as if selected',
        );
        expect(button.content!.computeLuminance(), greaterThan(0.5));
        expect(_mark(tester), isNull);
      },
    );
  }
}
