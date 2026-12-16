// The one language picker and the shared rows it is made of, in every look:
// the search first, Down into the list, a pick taken, the chosen language
// marked - and every row of a picker or a dialog list the same height.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/language_picker.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';

import '../helpers/look_capture.dart';
import 'dpad_fakes.dart';
import 'dpad_walk.dart';

const _cultures = [
  CultureDto(displayName: 'English', twoLetterISOLanguageName: 'en', threeLetterISOLanguageName: 'eng'),
  CultureDto(displayName: 'Dutch; Flemish', twoLetterISOLanguageName: 'nl', threeLetterISOLanguageName: 'dut'),
  CultureDto(displayName: 'French', twoLetterISOLanguageName: 'fr', threeLetterISOLanguageName: 'fre'),
  CultureDto(displayName: 'German', twoLetterISOLanguageName: 'de', threeLetterISOLanguageName: 'ger'),
  CultureDto(displayName: 'Japanese', twoLetterISOLanguageName: 'ja', threeLetterISOLanguageName: 'jpn'),
];

Future<List<Override>> _overrides() async {
  SharedPreferences.setMockInitialValues({});
  return [sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()), ...playerFakes];
}

/// The app in [look], with [input] in hand; resolves with a page context.
Future<BuildContext> _pump(
  WidgetTester tester,
  ButtonLook look, {
  Widget? child,
  InputDevice input = InputDevice.dPad,
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await loadLookCaptureFonts(tester);
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  late BuildContext pageContext;
  await tester.pumpWidget(
    ProviderScope(
      overrides: await _overrides(),
      child: AdaptiveLayout(
        data: dpadLayout(size).copyWith(inputDevice: input, television: input == InputDevice.dPad),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                pageContext = context;
                return child ?? const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return pageContext;
}

bool _focusInside(Finder finder) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final targets = finder.evaluate().toSet();
  var inside = targets.contains(focused);
  (focused as Element).visitAncestorElements((element) {
    if (targets.contains(element)) inside = true;
    return !inside;
  });
  return inside;
}

void main() {
  // The first result's focus node goes to whichever row is first: as the
  // filter moved the list, a row kept the node it had been given, two rows
  // held it at once, and the row that went disposed it - Down then asked a
  // dead node for the focus, and closing the picker disposed it again.
  testWidgets('typing moves the first result: Down still lands on one row, and the picker closes cleanly', (
    tester,
  ) async {
    // Typed at a keyboard, walked with its arrows.
    final context = await _pump(tester, ButtonLook.classic, input: InputDevice.pointer);
    showLanguagePicker(context, cultures: _cultures, suggestions: [_cultures.first, _cultures[2]]);
    await tester.pumpAndSettle();
    // Several matches and no headings first, then one.
    for (final typed in ['e', 'jap']) {
      await tester.enterText(find.byType(EditableText), typed);
      await tester.pump();
    }
    expect(find.widgetWithText(LookChoiceRow, 'Japanese'), findsOneWidget);
    focusNodeIn(find.byType(OutlinedTextField)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(_focusInside(find.widgetWithText(LookChoiceRow, 'Japanese')), isTrue);
    Navigator.of(tester.element(find.byType(LanguagePicker))).pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'the node is disposed once, by its owner');
  });

  for (final look in ButtonLook.values) {
    group(look.name, () {
      testWidgets('the language picker: search, Down into the list, a pick, the chosen one marked', (tester) async {
        final context = await _pump(tester, look);
        String? picked = 'unset';
        showLanguagePicker(
          context,
          cultures: _cultures,
          title: 'Subtitles',
          offLabel: 'Off',
          selected: 'dut',
        ).then((value) => picked = value);
        await tester.pumpAndSettle();
        final picker = find.byType(LanguagePicker);
        expect(picker, findsOneWidget);

        // The search has the remote first.
        expect(_focusInside(find.byType(OutlinedTextField)), isTrue, reason: 'the search field is where it starts');
        final walk = await walkDpad(tester);
        walk.expectStartsInside(picker);
        walk.expectAllReachable(within: picker);

        // The chosen language is marked, and only it (once in the likely list
        // too, when it is likely).
        final dutch = find.widgetWithText(LookChoiceRow, 'Dutch');
        expect(dutch, findsWidgets);
        for (final row in dutch.evaluate()) {
          expect((row.widget as LookChoiceRow).selected, isTrue);
        }
        expect(find.descendant(of: dutch.first, matching: find.byIcon(IconsaxPlusBold.tick_circle)), findsOneWidget);
        final marked = find.byWidgetPredicate((widget) => widget is LookChoiceRow && widget.selected);
        expect(marked, findsNWidgets(dutch.evaluate().length));
        await lookCaptureAfter(tester, 'language_picker');

        // Down from the search walks into the list - Off first - and OK
        // takes the row it is on.
        focusNodeIn(find.byType(OutlinedTextField)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(_focusInside(find.widgetWithText(LookChoiceRow, 'Off')), isTrue, reason: 'the first entry is Off');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        final landed = FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<LookChoiceRow>();
        expect(landed, isNotNull, reason: 'the next language');
        await lookCaptureAfter(tester, 'language_picker');
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(picker, findsNothing);
        final code = _cultures.firstWhere((c) => c.displayName!.startsWith(landed!.title)).threeLetterISOLanguageName;
        expect(picked, code);
      });

      testWidgets('the language picker at a keyboard: typed into, the list narrows, Enter takes the top', (tester) async {
        final context = await _pump(tester, look, input: InputDevice.pointer);
        String? picked;
        showLanguagePicker(context, cultures: _cultures).then((value) => picked = value);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(EditableText), 'fre');
        await tester.pump();
        expect(find.widgetWithText(LookChoiceRow, 'French'), findsOneWidget);
        expect(find.widgetWithText(LookChoiceRow, 'German'), findsNothing);
        await lookCaptureAfter(tester, 'language_picker');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(picked, 'fre');
      });

      testWidgets('a choice, an action and a heading line up, every row 48 tall', (tester) async {
        await _pump(
          tester,
          look,
          input: InputDevice.pointer,
          child: Center(
            child: SizedBox(
              width: 420,
              child: Material(
                type: MaterialType.transparency,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const LookSectionLabel('Section', padding: EdgeInsets.fromLTRB(20, 12, 20, 4)),
                    LookChoiceRow(key: const Key('radio'), title: 'English', selected: true, onTap: () {}),
                    LookChoiceRow(
                      key: const Key('radio-off'),
                      title: 'Dutch',
                      subtitle: 'SubRip · Next to the video',
                      tags: const ['SDH'],
                      selected: false,
                      onTap: () {},
                    ),
                    LookChoiceRow(
                      key: const Key('check'),
                      title: 'Japanese',
                      mark: LookChoiceMark.check,
                      selected: true,
                      trailing: const Text('JPN'),
                      onTap: () {},
                    ),
                    LookActionRow(
                      key: const Key('action'),
                      leading: const Icon(IconsaxPlusLinear.search_normal_1),
                      title: 'Find subtitles',
                      value: 'On',
                      chevron: true,
                      onTap: () {},
                    ),
                    LookActionRow(
                      key: const Key('beside'),
                      leading: const Icon(IconsaxPlusLinear.global),
                      title: 'Any other language',
                      beside: PlayerIconButton(
                        tooltip: 'Remove',
                        overMedia: false,
                        icon: const Icon(IconsaxPlusLinear.trash),
                        onPressed: () {},
                      ),
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        double height(String key) => tester.getSize(find.byKey(Key(key))).height;
        expect(height('radio'), 52, reason: '48 and the 2 px inset either side');
        expect(height('check'), height('radio'));
        expect(height('action'), height('radio'));
        // The words of a choice and of an action start in one line.
        double left(String text) => tester.getTopLeft(find.text(text)).dx;
        expect(left('Find subtitles'), left('English'));
        expect(left('Japanese'), left('English'));
        final data = ButtonLookData.of(tester.element(find.byKey(const Key('radio'))));
        final selected = find.descendant(
          of: find.byKey(const Key('radio')),
          matching: find.byWidgetPredicate((widget) => widget is LookButton && widget.selected),
        );
        expect(selected, findsOneWidget, reason: 'the chosen row is the look\'s selected row');
        expect(data.rowSelectedFill, isNotNull);
        await lookCaptureAfter(tester, 'look_rows');
        // A remote's mark on a choice, on an action and on the button beside.
        for (final key in ['radio-off', 'action']) {
          focusNodeIn(
            find.descendant(of: find.byKey(Key(key)), matching: find.byType(FocusButton)).first,
          ).requestFocus();
          await tester.pump(const Duration(milliseconds: 300));
          await lookCaptureAfter(tester, 'look_rows');
        }
        await expectPress(
          tester,
          from: find.descendant(of: find.byKey(const Key('beside')), matching: find.byType(FocusButton)).first,
          key: LogicalKeyboardKey.arrowRight,
          to: find.byType(PlayerIconButton),
        );
        await lookCaptureAfter(tester, 'look_rows');
      });
    });
  }

  testWidgets('holding a choice opens the menu beside it', (tester) async {
    var opened = 0;
    await _pump(
      tester,
      ButtonLook.classic,
      child: Material(
        child: LookChoiceRow(
          title: 'English',
          selected: false,
          onTap: () {},
          menu: PlayerIconButton(
            tooltip: 'More options',
            overMedia: false,
            icon: const PlayerGlyph.more(),
            onPressed: () => opened++,
          ),
        ),
      ),
    );
    await tester.longPress(find.text('English'));
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('the player\'s own glyphs paint', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: Key('glyphs'),
            child: IconTheme(
              data: IconThemeData(color: Colors.white, size: 24),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [PlayerGlyph.more(), PlayerGlyph.queue(), PlayerGlyph.episodes()],
              ),
            ),
          ),
        ),
      ),
    );
    // The SVG is parsed off the frame.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('glyphs')));
    final painted = await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final data = bytes!.buffer.asUint8List();
      var lit = 0;
      for (var i = 3; i < data.length; i += 4) {
        if (data[i] > 0) lit++;
      }
      return lit;
    });
    expect(painted, greaterThan(30), reason: 'a glyph whose SVG does not parse draws nothing');
  });
}
