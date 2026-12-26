// The browsing controls - a details page's action row, its genre chips, a
// filter bar's joined choices, the episode view switch, side bar entries -
// in each button look: Classic, Glass and Spotlight. Each lays out without
// overflowing, is drawn by the look's own button, and a remote reaches every
// one of them.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/look_capture.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/screens/shared/media/components/chip_button.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/episode_details_list.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_button.dart';
import 'package:chudder/widgets/shared/button_group.dart';
import 'package:chudder/widgets/shared/clickable_text.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/selectable_icon_button.dart';
import 'package:chudder/widgets/shared/subtle_icon_button.dart';

import 'dpad/dpad_walk.dart';

EpisodeModel _episode({double progress = 0}) => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: 1,
  episodeEnd: null,
  name: 'Episode 1',
  id: 'show-1-1',
  overview: const OverviewModel(),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: UserData(progress: progress),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

List<ItemAction> _choices(BuildContext context) => [
  ItemActionButton(label: const Text('English'), selected: true, action: () {}),
  ItemActionButton(label: const Text('Dutch'), action: () {}),
];

class _Screen extends StatefulWidget {
  const _Screen();

  @override
  State<_Screen> createState() => _ScreenState();
}

class _ScreenState extends State<_Screen> {
  Set<int> groups = {0};
  EpisodeDetailsViewType view = EpisodeDetailsViewType.row;
  int nav = 0;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 200,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 2,
            children: [
              for (final (index, name) in ['Home', 'Library'].indexed)
                NavigationButton(
                  label: name,
                  horizontal: true,
                  expanded: true,
                  selected: nav == index,
                  icon: const Icon(IconsaxPlusLinear.home),
                  selectedIcon: const Icon(IconsaxPlusBold.home, key: Key('selected-glyph')),
                  onPressed: () => setState(() => nav = index),
                ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    MediaPlayButton(item: _episode(progress: 40), onPressed: (_) {}, onLongPressed: (_) {}),
                    const SizedBox(
                      height: 40,
                      child: EnumBox(subtle: true, current: 'English', itemBuilder: _choices),
                    ),
                    SubtleIconButton(icon: IconsaxPlusLinear.shuffle, tooltip: 'Shuffle', onTap: () {}),
                    const SubtleIconButton(
                      key: Key('disabled-shuffle'),
                      icon: IconsaxPlusLinear.shuffle,
                      tooltip: 'Nothing to shuffle',
                    ),
                    SelectableIconButton(
                      onPressed: () {},
                      refreshOnEnd: false,
                      selected: true,
                      icon: IconsaxPlusLinear.heart,
                      selectedIcon: IconsaxPlusBold.heart,
                      tooltip: 'Favourite',
                    ),
                  ],
                ),
                Wrap(
                  children: [
                    for (final genre in ['Drama', 'Comedy', 'Science fiction'])
                      ChipButton(label: genre, onPressed: () {}),
                  ],
                ),
                SizedBox(
                  height: 44,
                  child: ExpressiveButtonGroup<int>(
                    multiSelection: true,
                    options: [
                      for (final (index, name) in ['Recommended', 'Favourites', 'Genres'].indexed)
                        ButtonGroupOption(value: index, icon: const Icon(IconsaxPlusLinear.star), child: Text(name)),
                    ],
                    selectedValues: groups,
                    onSelected: (value) => setState(() => groups = value),
                  ),
                ),
                EpisodeViewTypeButton(current: view, onChanged: (value) => setState(() => view = value)),
                // A track's album link: the caller's own colour and underline at
                // rest, and a stop for the remote.
                ClickableText(
                  text: 'The Album',
                  style: const TextStyle(color: Colors.amber, decoration: TextDecoration.underline),
                  dpadFocusable: true,
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Future<void> _pump(WidgetTester tester, ButtonLook look) async {
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  tester.view.physicalSize = tvSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  await loadLookCaptureFonts(tester);
  await tester.pumpWidget(
    ProviderScope(
      child: AdaptiveLayout(
        data: dpadLayout(tvSize),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: _Screen()),
        ),
      ),
    ),
  );
  await lookCaptureAfter(tester, 'browsing');
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  for (final look in ButtonLook.values) {
    group(look.name, () {
      testWidgets('lays out, every control is the look\'s, and the remote reaches them all', (tester) async {
        await _pump(tester, look);
        expect(tester.takeException(), isNull);

        // Play, picker, shuffle, favourite, three chips, three choices, two
        // view segments: all drawn by the look's button.
        expect(find.byType(LookButton), findsAtLeastNWidgets(12));

        // The page opens on Play, as a details page does on a remote.
        final walk = await walkDpad(tester);
        walk.expectStartsInside(find.byType(MediaPlayButton));
        walk.expectAllReachable(within: find.byType(_Screen));
        expect(tester.takeException(), isNull);
      });

      testWidgets('play, selected, is the chosen button of the look; Glass rests frosted', (tester) async {
        await _pump(tester, look);
        final play = find.descendant(of: find.byType(MediaPlayButton), matching: find.byType(LookButton)).first;
        // The page opens on Play with the remote in hand.
        expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<MediaPlayButton>(), isNotNull);
        final context = tester.element(play);
        final data = ButtonLookData.of(context);
        final colors = Theme.of(context).colorScheme;
        final selected = tester.widget<LookButton>(play).fill;
        switch (look) {
          case ButtonLook.classic:
            expect(selected, colors.onSurface, reason: 'Classic turns over');
          case ButtonLook.glass:
            expect(selected, data.primaryFill, reason: 'Glass fills to white');
          case ButtonLook.spotlight:
            expect(selected, data.focusFill, reason: 'Spotlight lights up');
        }
        // Away from it, Glass is frosted glass again.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        final rest = tester.widget<LookButton>(play).fill!;
        if (look == ButtonLook.glass) {
          expect(rest.a, lessThan(0.5), reason: 'not frosted at rest');
        } else {
          expect(rest, isNot(selected));
        }
      });

      testWidgets('play holding the selection is not turned over for a mouse or a finger', (tester) async {
        await _pump(tester, look);
        final play = find.descendant(of: find.byType(MediaPlayButton), matching: find.byType(LookButton)).first;
        final selected = tester.widget<LookButton>(play).fill;
        FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<MediaPlayButton>(), isNotNull);
        expect(tester.widget<LookButton>(play).fill, isNot(selected));
      });

      testWidgets('a link keeps the colour and underline it is given', (tester) async {
        await _pump(tester, look);
        final text = tester.widget<Text>(find.text('The Album'));
        expect(text.style?.color?.toARGB32(), Colors.amber.toARGB32());
        expect(text.style?.decoration, TextDecoration.underline);
      });

      testWidgets('a button with nothing to do looks it', (tester) async {
        await _pump(tester, look);
        final dimmed = tester.widget<Opacity>(
          find.descendant(of: find.byKey(const Key('disabled-shuffle')), matching: find.byType(Opacity)).first,
        );
        expect(dimmed.opacity, 0.38);
      });

      testWidgets('the side bar draws the selected glyph of the entry you are on', (tester) async {
        await _pump(tester, look);
        expect(find.byKey(const Key('selected-glyph')), findsOneWidget);
        await tester.tap(find.text('Library'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byKey(const Key('selected-glyph')), findsOneWidget);
      });

      testWidgets('the episode view switch takes the remote and changes with Enter', (tester) async {
        await _pump(tester, look);
        final list = find.descendant(of: find.byType(EpisodeViewTypeButton), matching: find.byType(LookButton)).last;
        Focus.of(tester.element(find.descendant(of: list, matching: find.byType(Icon)))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 200));
        final selected = tester.widget<LookButton>(list).selected;
        expect(selected, isTrue);
      });
    });
  }
}
