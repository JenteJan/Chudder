// The remember-languages question in its three shapes: up from the bottom on
// a phone, a card by its button on a desk, today's dialog on a television.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/screens/subtitles/subtitle_finder.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/remember_languages_prompt.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

import 'dpad/dpad_fakes.dart';
import 'dpad/dpad_walk.dart';

const _scope = LanguageScope(id: 'show', name: 'A show', kind: LanguageScopeKind.series);
const PlayingLanguages _languages = (audio: 'ja', subtitle: 'en', subtitlesOff: false);

final _anchor = GlobalKey();

Future<List<Override>> _preferences() async {
  SharedPreferences.setMockInitialValues({languagePreferencesKey: const LanguagePreferences().toJson()});
  return [sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()), ...playerFakes];
}

/// The app at [size] with [input] in hand, a button at the bottom left to
/// stand in for the player's subtitles button.
Future<BuildContext> _pump(WidgetTester tester, {required Size size, required InputDevice input}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  late BuildContext pageContext;
  await tester.pumpWidget(
    ProviderScope(
      overrides: await _preferences(),
      child: AdaptiveLayout(
        data: dpadLayout(size).copyWith(inputDevice: input, television: input == InputDevice.dPad, isDesktop: input == InputDevice.pointer),
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                pageContext = context;
                return Align(
                  alignment: Alignment.bottomLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: SizedBox(key: _anchor, width: 80, height: 44),
                  ),
                );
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

void main() {
  testWidgets('on a phone: up from the bottom, the two languages side by side, by remote too', (tester) async {
    final context = await _pump(tester, size: const Size(400, 860), input: InputDevice.touch);
    PlayingLanguages? answered;
    expect(rememberLanguagesAsDialog(context), isFalse);
    showPlayerChoice(
      context,
      title: 'Remember these languages?',
      builder: (_) => RememberLanguagesPrompt(
        scope: _scope,
        languages: _languages,
        onAnswer: (remember, _, languages) => answered = remember ? languages : null,
      ),
    );
    await tester.pumpAndSettle();
    final prompt = find.byType(RememberLanguagesPrompt);
    expect(prompt, findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.textContaining('every episode of A show'), findsOneWidget);
    expect(find.text('Press a language to change it first.'), findsOneWidget);
    expect(find.text("Don't ask again"), findsOneWidget);
    // The same question as the television's dialog: a row each for the
    // audio and the subtitles, the language at its end.
    expect(find.widgetWithText(LookActionRow, 'Audio'), findsOneWidget);
    expect(find.widgetWithText(LookActionRow, 'Subtitles'), findsOneWidget);
    expect(find.byType(LookTile), findsOneWidget, reason: "don't ask again, the look's checkbox row");

    final walk = await walkDpad(tester);
    walk.expectStartsInside(prompt);
    walk.expectAllReachable(within: prompt);

    // The subtitles button opens the language picker; Off is taken.
    final subtitles = find.widgetWithText(LookActionRow, 'Subtitles');
    focusNodeIn(find.descendant(of: subtitles, matching: find.byType(FocusButton)).first).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(LanguagePicker), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(LanguagePicker), matching: find.text('Off')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remember'));
    await tester.pumpAndSettle();
    expect(answered, (audio: 'ja', subtitle: null, subtitlesOff: true));
    expect(prompt, findsNothing);
  });

  testWidgets('on a desk: a card right above the button it came from', (tester) async {
    final context = await _pump(tester, size: const Size(1600, 900), input: InputDevice.pointer);
    expect(rememberLanguagesAsDialog(context, anchorKey: _anchor), isFalse);
    expect(rememberLanguagesAsDialog(context), isTrue, reason: 'no button to stand by: the dialog');
    showPlayerChoice(
      context,
      title: 'Remember these languages?',
      anchorKey: _anchor,
      menuWidth: 400,
      builder: (_) => RememberLanguagesPrompt(scope: _scope, languages: _languages, onAnswer: (_, _, _) {}),
    );
    await tester.pumpAndSettle();
    final prompt = find.byType(RememberLanguagesPrompt);
    expect(prompt, findsOneWidget);
    final button = tester.getRect(find.byKey(_anchor));
    final card = tester.getRect(prompt);
    expect(card.bottom, lessThanOrEqualTo(button.top), reason: 'above its button');
    expect(card.width, lessThanOrEqualTo(400));
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(prompt, findsNothing);
  });

  testWidgets('asked on a phone, answered with Remember, it is remembered', (tester) async {
    final context = await _pump(tester, size: const Size(400, 860), input: InputDevice.touch);
    final container = ProviderScope.containerOf(context);
    askToRememberLanguages(context, container, _scope, _languages);
    await tester.pumpAndSettle();
    expect(find.byType(RememberLanguagesPrompt), findsOneWidget);
    expect(find.byType(RememberLanguagesDialog), findsNothing);
    await tester.tap(find.text('Remember'));
    await tester.pumpAndSettle();
    final remembered = container.read(languagePreferencesProvider).rememberedFor('user', 'show');
    expect(remembered?.audioLanguage, 'ja');
    expect(remembered?.subtitleLanguage, 'en');
  });

  testWidgets('on a television: today\'s dialog', (tester) async {
    final context = await _pump(tester, size: tvSize, input: InputDevice.dPad);
    expect(rememberLanguagesAsDialog(context, anchorKey: _anchor), isTrue);
  });
}
