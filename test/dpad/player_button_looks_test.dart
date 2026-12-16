// The full player's controls under each button look: they build without
// overflow, a remote reaches every one of them, and glass puts the transport
// in its one frosted capsule.

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/look_capture.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

SubStreamModel _sub(int index, String language) => SubStreamModel(
  name: language,
  id: '$index',
  title: language,
  displayTitle: '${language.toUpperCase()} - SUBRIP',
  language: language,
  codec: 'subrip',
  isDefault: false,
  isExternal: false,
  index: index,
);

final _streams = MediaStreamsModel(
  defaultAudioStreamIndex: 1,
  defaultSubStreamIndex: 2,
  versionStreams: [
    VersionStreamModel(
      name: 'main',
      index: 0,
      id: 'source',
      defaultAudioStreamIndex: 1,
      defaultSubStreamIndex: 2,
      videoStreams: const [],
      audioStreams: const [],
      subStreams: [_sub(2, 'eng'), _sub(3, 'dut')],
    ),
  ],
);

PlaybackModel get _playing => DirectPlaybackModel(
  item: MovieModel(
    originalTitle: 'Film',
    premiereDate: DateTime(2019),
    sortName: 'Film',
    status: '',
    name: 'Film',
    id: 'film',
    overview: const OverviewModel(),
    userData: const UserData(),
    parentId: null,
    playlistId: null,
    images: null,
    childCount: null,
    primaryRatio: null,
    parentImages: null,
    mediaStreams: _streams,
    canDownload: null,
    canDelete: null,
  ),
  media: const Media(url: 'film'),
  mediaStreams: _streams,
);

Future<List<Override>> _overrides() async {
  SharedPreferences.setMockInitialValues({});
  return [
    ...playerFakes,
    playBackModel.overrideWith((ref) => _playing),
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
  ];
}

/// The app as [dpadApp] builds it, in [look].
Future<BuildContext> _pump(
  WidgetTester tester,
  ButtonLook look,
  Widget child, {
  Size size = tvSize,
  InputDevice input = InputDevice.dPad,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final theme = FladderTheme.theme(
    FladderTheme.defaultScheme(Brightness.dark),
    DynamicSchemeVariant.tonalSpot,
    look: look,
  );
  late BuildContext pageContext;
  await loadLookCaptureFonts(tester);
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
                return child;
              },
            ),
          ),
        ),
      ),
    ),
  );
  await lookCaptureAfter(tester, 'player');
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  return pageContext;
}

/// The bar's pieces as the player lays them out: the values on the left, the
/// transport in the middle (glass's capsule), the rest on the right, over a
/// picture.
Widget _bar({required bool previous}) => ColoredBox(
  color: Colors.black,
  child: PlayerControlsTheme(
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Row(
          children: [
            Expanded(
              child: Builder(
                builder: (context) => Row(
                  spacing: playerControlGap(context),
                  children: [
                    PlayerValueButton(
                      icon: const Icon(IconsaxPlusLinear.subtitle),
                      label: 'Subtitles',
                      value: 'English',
                      onPressed: () {},
                    ),
                    PlayerValueButton(
                      icon: const Icon(IconsaxPlusLinear.audio_square),
                      label: 'Audio',
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),
            if (!previous) const SizedBox(width: 44),
            PlayerControlGroup(
              children: [
                if (previous)
                  PlayerIconButton(
                    tooltip: 'Previous',
                    iconSize: 30,
                    onPressed: () {},
                    icon: const Icon(IconsaxPlusLinear.previous),
                  ),
                // The full player's skips: the seconds in the arrow, the
                // forward one mirrored.
                PlayerIconButton(
                  tooltip: '-10',
                  iconSize: 32,
                  onPressed: () {},
                  icon: const Stack(
                    alignment: Alignment.center,
                    children: [Icon(IconsaxPlusBroken.refresh), Text('-10', style: TextStyle(fontSize: 9))],
                  ),
                ),
                PlayerPlayButton(playing: false, onPressed: () {}),
                PlayerIconButton(
                  tooltip: '30',
                  iconSize: 32,
                  onPressed: () {},
                  icon: Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.flip(flipX: true, child: const Icon(IconsaxPlusBroken.refresh)),
                      const Text('30', style: TextStyle(fontSize: 9)),
                    ],
                  ),
                ),
                // While buffering: dimmed and out of the remote's way. (A
                // phone-wide bar has no arrows, as the player's does not.)
                if (previous)
                  const PlayerIconButton(
                    tooltip: 'Next',
                    iconSize: 30,
                    onPressed: null,
                    icon: Icon(IconsaxPlusLinear.next),
                  ),
              ],
            ),
            Expanded(
              child: Builder(
                builder: (context) => Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: playerControlGap(context),
                  children: [
                    PlayerIconButton(tooltip: 'Queue', onPressed: () {}, icon: const PlayerGlyph.queue()),
                    PlayerIconButton(tooltip: 'Options', onPressed: () {}, icon: const Icon(IconsaxPlusLinear.more)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);

/// No live blur anywhere on the bar: over video it is redone every frame and
/// the player lagged. Glass tints instead.
Finder get _blur => find.descendant(
  of: find.byType(PlayerControlsTheme),
  matching: find.byWidgetPredicate((widget) => widget is BackdropFilter && widget.filter is ImageFilter),
);

/// Glass's transport capsule: the tinted pane behind the group's controls.
Finder get _capsule => find.descendant(
  of: find.byType(PlayerControlGroup),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is DecoratedBox &&
        widget.decoration is BoxDecoration &&
        (widget.decoration as BoxDecoration).border != null &&
        (widget.decoration as BoxDecoration).color != null,
  ),
);

/// The fill a [LookButton] paints at the moment.
Color? _fillOf(WidgetTester tester, Finder button) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(of: button, matching: find.byType(AnimatedContainer)).first,
  );
  return (container.decoration as BoxDecoration?)?.color;
}

void main() {
  for (final look in ButtonLook.values) {
    group(look.name, () {
      testWidgets('the bar builds, every control is a stop, and the transport sits in glass\'s capsule', (
        tester,
      ) async {
        await _pump(tester, look, _bar(previous: true));
        expect(tester.takeException(), isNull);
        final walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(PlayerControlsTheme));
        expect(find.byType(LookButton), findsNWidgets(9), reason: 'every bar control is drawn by the look');
        expect(find.byTooltip('Next'), findsOneWidget);
        expect(_blur, findsNothing);
        expect(_capsule, look == ButtonLook.glass ? findsOneWidget : findsNothing);
      });

      testWidgets('glass capsules have room round what is in them; the other looks keep their sizes', (tester) async {
        await _pump(tester, look, _bar(previous: true));
        final glass = look == ButtonLook.glass;
        // An icon button with a 24 px icon.
        final options = tester.getSize(find.byTooltip('Options'));
        expect(options.height, glass ? greaterThanOrEqualTo(44) : 40);
        expect(options.width, options.height, reason: 'an icon capsule is round');
        // The valueless value button is as square as the icon buttons beside it.
        final audio = tester.getSize(find.byTooltip('Audio'));
        expect(audio.height, 44);
        if (glass) expect(audio.width, 44);
        // A value button: room either side of its icon and words.
        final subtitles = find.byTooltip('Subtitles');
        final words = find.descendant(of: subtitles, matching: find.byType(Row)).first;
        final side = (tester.getSize(subtitles).width - tester.getSize(words).width) / 2;
        expect(side, glass ? greaterThanOrEqualTo(14) : 10);
        // Neighbouring capsules do not touch.
        if (glass) {
          final gap = tester.getTopLeft(find.byTooltip('Audio')).dx - tester.getTopRight(subtitles).dx;
          expect(gap, greaterThanOrEqualTo(6));
        }
        // The transport: room round its controls, and the same room between
        // each of them.
        final group = find.byType(PlayerControlGroup);
        final controls = find.descendant(of: group, matching: find.byType(LookButton));
        final rects = [for (var i = 0; i < controls.evaluate().length; i++) tester.getRect(controls.at(i))]
          ..sort((a, b) => a.left.compareTo(b.left));
        if (glass) {
          final capsule = tester.getRect(find.descendant(of: group, matching: find.byType(Stack)).first);
          expect(rects.first.left - capsule.left, greaterThanOrEqualTo(6));
          expect(capsule.right - rects.last.right, greaterThanOrEqualTo(6));
          final gaps = {for (var i = 1; i < rects.length; i++) (rects[i].left - rects[i - 1].right).round()};
          expect(gaps, {6}, reason: 'evenly spaced inside the capsule');
        }
      });

      testWidgets('a picker\'s selected row is drawn as every selected row is, with nothing of its own', (
        tester,
      ) async {
        final context = await _pump(tester, look, const SizedBox.expand(), input: InputDevice.pointer);
        showSpeedPicker(context);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 120));
        }
        expect(tester.takeException(), isNull);
        final data = ButtonLookData.of(tester.element(find.byType(LookChoiceRow).first));
        final selected = find.descendant(
          of: find.byType(LookChoiceRow),
          matching: find.byWidgetPredicate((widget) => widget is LookButton && widget.selected),
        );
        expect(selected, findsOneWidget);
        // Under a mouse nothing is landed on: the selected fill alone, no
        // focus glow or ring over it.
        expect(_fillOf(tester, selected), data.rowSelectedFill);
        expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<LookChoiceRow>(), isNull);
        // Its mark is the app's one radio, on, in the look's accent - the
        // same as every radio of every list.
        final mark = tester.widget<LookStateMark>(find.descendant(of: selected, matching: find.byType(LookStateMark)));
        expect(mark.kind, LookMarkKind.radio);
        expect(mark.value, isTrue);
        // The rest are the look's plain rows.
        final others = find.descendant(
          of: find.byType(LookChoiceRow),
          matching: find.byWidgetPredicate((widget) => widget is LookButton && !widget.selected),
        );
        expect(_fillOf(tester, others.first), Colors.transparent);
      });

      testWidgets('the bar on a phone-wide screen does not overflow', (tester) async {
        await _pump(tester, look, _bar(previous: false), size: const Size(700, 400));
        expect(tester.takeException(), isNull);
      });

      testWidgets('the options menu from the player: no live blur over the picture, every stop by remote', (tester) async {
        final context = await _pump(tester, look, const SizedBox.expand());
        showVideoPlayerOptions(context, () {});
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 120));
        }
        expect(tester.takeException(), isNull);
        final panel = find.byType(PlayerSidePanel);
        expect(panel, findsOneWidget);
        final frosted = find.descendant(of: find.byType(PlayerPanelMaterial), matching: find.byType(BackdropFilter));
        expect(frosted, findsNothing, reason: 'a live blur over video is redone every frame');
        final walk = await walkDpad(tester);
        walk.expectStartsInside(find.byType(PlayerQuickTile).first);
        walk.expectAllReachable(within: panel);
      });

      testWidgets('the subtitle picker: every track by remote', (tester) async {
        final context = await _pump(tester, look, const SizedBox.expand());
        showSubSelection(context);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 120));
        }
        expect(tester.takeException(), isNull);
        final picker = find.byType(PlayerSidePanel);
        final walk = await walkDpad(tester);
        walk.expectStartsInside(picker);
        walk.expectAllReachable(within: picker);
      });
    });
  }
}
