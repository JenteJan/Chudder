// The combined chrome sheets and buttons, by remote and in every look: the
// SyncPlay and Cast buttons of the app's chrome, the one sheet both open
// (the player's side panel in the player, the app's bottom sheet outside
// it), the links button of a details page, and the look's ⋯ menu button.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/screens/details_screens/components/ratings_row.dart';
import 'package:chudder/screens/shared/media/external_links_row.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_group_sheet.dart';
import 'package:chudder/widgets/syncplay/syncplay_utils.dart';

import '../helpers/look_capture.dart';
import '../widgets/syncplay/syncplay_fakes.dart';
import 'dpad_walk.dart';

AdaptiveLayoutModel _layout(Size size, InputDevice input) => AdaptiveLayoutModel(
  viewSize: size.width < 600 ? ViewSize.phone : (size.width >= 1920 ? ViewSize.desktop : ViewSize.tablet),
  layoutMode: size.width < 600 ? LayoutMode.single : LayoutMode.dual,
  inputDevice: input,
  platform: TargetPlatform.android,
  isDesktop: false,
  posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
  controller: const {},
  sideBarWidth: 0,
  topBarHeight: 0,
  statusBarHeight: 0,
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// [child] in the app's dark theme in [look], with [input] in hand.
Future<void> _pump(
  WidgetTester tester,
  ButtonLook look, {
  required Widget child,
  List<Override> overrides = const [],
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
  await loadLookCaptureFonts(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: AdaptiveLayout(
        data: _layout(size, input),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
  await _settle(tester);
  await lookCaptureAfter(tester, 'combine');
}

/// Opens what [open] opens over an empty page in [look].
Future<void> _open(
  WidgetTester tester,
  ButtonLook look,
  void Function(BuildContext context) open, {
  List<Override> overrides = const [],
  Size size = tvSize,
}) async {
  late BuildContext pageContext;
  await _pump(
    tester,
    look,
    overrides: overrides,
    size: size,
    child: Consumer(
      builder: (context, ref, _) {
        pageContext = context;
        return const SizedBox.expand();
      },
    ),
  );
  open(pageContext);
  await _settle(tester);
  await _settle(tester);
  await lookCaptureAfter(tester, 'combine');
}

/// Lets the "joined"/"left" notes time out, so no timer is left behind.
Future<void> _letNotesGo(WidgetTester tester) async {
  for (var i = 0; i < 7; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

/// A television that is up and playing, for the picker's connected state.
class _ConnectedCast extends CastNotifier {
  _ConnectedCast(super.ref) {
    state = const CastState(
      status: CastConnectionStatus.connected,
      connectedDeviceName: 'TV Living Room',
      connectedDeviceId: 'tv',
      canLeavePlaying: true,
    );
  }

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}
}

const _links = [
  ExternalLink(site: ExternalSite.imdb, name: 'IMDb', url: 'https://www.imdb.com/title/tt0000001'),
  ExternalLink(site: ExternalSite.tmdb, name: 'TMDB', url: 'https://www.themoviedb.org/movie/1'),
];

void main() {
  for (final look in ButtonLook.values) {
    group(look.name, () {
      for (final playerOpen in [false, true]) {
        final where = playerOpen ? 'in the player' : 'in the app';

        testWidgets('SyncPlay sheet $where, in a group: one header, every button the look\'s', (tester) async {
          final syncPlay = FixedSyncPlay(inGroup(groupState: SyncPlayGroupState.paused));
          await _open(
            tester,
            look,
            showSyncPlaySheet,
            overrides: await syncPlayOverrides(syncPlay: syncPlay, playerOpen: playerOpen),
          );
          final sheet = find.byType(SyncPlayGroupSheet);
          // The header once - the panel's or the sheet's - and no second
          // title row inside the content.
          expect(find.byType(SyncPlaySheetHeader), findsOneWidget);
          expect(find.text('SyncPlay'), findsOneWidget);
          // Every button in the content is the look's.
          for (final type in [TextButton, FilledButton, ElevatedButton, OutlinedButton]) {
            expect(
              find.descendant(of: sheet, matching: find.byType(type)),
              findsNothing,
              reason: '$type',
            );
          }
          expect(find.text('Resume group playback'), playerOpen ? findsNothing : findsOneWidget);
          if (!playerOpen) {
            final resume = find.ancestor(of: find.text('Resume group playback'), matching: find.byType(LookButton));
            expect(tester.widget<LookButton>(resume).role, LookRole.primary);
          }
          final walk = await walkDpad(tester);
          walk.expectStartsInside(sheet);
          walk.expectAllReachable(within: sheet);

          await tester.tap(find.text('Leave'), warnIfMissed: false);
          await tester.pump();
          expect(syncPlay.left, 1);
          await _letNotesGo(tester);
          expect(sheet, findsNothing);
        });

        testWidgets('SyncPlay sheet $where, outside a group: the groups and create', (tester) async {
          final syncPlay = FixedSyncPlay(SyncPlayState(isConnected: true));
          await _open(
            tester,
            look,
            showSyncPlaySheet,
            overrides: await syncPlayOverrides(syncPlay: syncPlay, groups: [movieNight], playerOpen: playerOpen),
          );
          final sheet = find.byType(SyncPlayGroupSheet);
          expect(find.byType(SyncPlaySheetHeader), findsOneWidget);
          final walk = await walkDpad(tester);
          walk.expectStartsInside(sheet);
          walk.expectAllReachable(within: sheet);
          // Into the group with select, from where the remote started.
          focusNodeIn(find.ancestor(of: find.text('Movie night'), matching: find.byType(LookButton))).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(syncPlay.joined, ['g1']);
          await _letNotesGo(tester);
        });

        testWidgets('cast picker $where: the same sheet, its own header', (tester) async {
          await _open(
            tester,
            look,
            (context) => showCastPicker(context, context as WidgetRef),
            overrides: [
              ...await syncPlayOverrides(syncPlay: FixedSyncPlay(SyncPlayState()), playerOpen: playerOpen),
              castProvider.overrideWith((ref) => _ConnectedCast(ref)),
            ],
          );
          expect(find.text('Play to a device'), findsOneWidget);
          expect(find.text('TV Living Room'), findsOneWidget);
          final root = playerOpen ? find.byType(Dialog).hitTestable() : find.byType(BottomSheet);
          final panel = playerOpen
              ? find.ancestor(of: find.text('Play to a device'), matching: find.byType(Align)).first
              : root;
          final walk = await walkDpad(tester);
          walk.expectStartsInside(panel);
          walk.expectAllReachable(within: panel);
        });
      }

      for (final background in [true, false]) {
        testWidgets('chrome pair ${background ? 'on the app bar' : 'bare'}: the look\'s buttons, '
            'the same size side by side', (tester) async {
          await _pump(
            tester,
            look,
            overrides: [
              ...await syncPlayOverrides(syncPlay: FixedSyncPlay(inGroup()), playerOpen: false),
              castProvider.overrideWith((ref) => _ConnectedCast(ref)),
            ],
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: PlaybackChromeActions(background: background),
              ),
            ),
          );
          final buttons = find.byType(ChromeIconButton);
          expect(buttons, findsNWidgets(2));
          final expected = background ? ChromeIconButton.backgroundSize : ChromeIconButton.bareSize;
          for (final element in buttons.evaluate()) {
            expect(element.size, Size.square(expected));
          }
          expect(find.descendant(of: find.byType(SyncPlayButton), matching: find.byType(SyncPlayDot)), findsOneWidget);
          // The remote lands on one and reaches the other.
          focusNodeIn(find.byType(SyncPlayButton)).requestFocus();
          await tester.pump();
          await lookCaptureAfter(tester, 'combine');
          final walk = await walkDpad(tester);
          walk.expectAllReachable(within: find.byType(PlaybackChromeActions));
          // Select opens the group sheet.
          focusNodeIn(find.byType(SyncPlayButton)).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await _settle(tester);
          expect(find.byType(SyncPlayGroupSheet), findsOneWidget);
        });
      }

      testWidgets('links button: select opens the sites, select on one opens it and closes', (tester) async {
        await _pump(
          tester,
          look,
          child: const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 24,
              children: [
                LinksMenuButton(links: _links),
                RatingsRow(communityRating: 7.4, criticRating: 81, links: _links),
              ],
            ),
          ),
        );
        final buttons = find.byType(LinksMenuButton);
        expect(buttons, findsNWidgets(2));
        // Beside a favourite it is the action row's square; at the end of
        // the scores it is a quiet icon the height of the line.
        expect(tester.getSize(find.byType(LookMenuButton).first), const Size.square(44));
        expect(tester.getSize(find.byType(LookMenuButton).last), const Size.square(LinksMenuButton.compactSize));
        final walk = await walkDpad(tester);
        walk.expectAllReachable(within: find.byType(Scaffold));

        for (final which in [buttons.first, buttons.last]) {
          focusNodeIn(which).requestFocus();
          await tester.pump();
          await lookCaptureAfter(tester, 'combine');
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await _settle(tester);
          await lookCaptureAfter(tester, 'combine');
          expect(find.text('Open in IMDb'), findsOneWidget);
          expect(find.text('Open in TMDB'), findsOneWidget);
          final sheet = find.byType(BottomSheet);
          final sheetWalk = await walkDpad(tester);
          sheetWalk.expectStartsInside(sheet);
          sheetWalk.expectAllReachable(within: sheet);
          focusNodeIn(find.ancestor(of: find.text('Open in TMDB'), matching: find.byType(LookButton))).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await _settle(tester);
          expect(find.text('Open in TMDB'), findsNothing, reason: 'the sheet closes once a site is picked');
        }
      });

      for (final input in [InputDevice.dPad, InputDevice.pointer]) {
        testWidgets('menu button by ${input.name}: opens its entries, picks one', (tester) async {
          final picked = <String>[];
          await _pump(
            tester,
            look,
            input: input,
            child: Center(
              child: LookMenuButton(
                items: (context) => [
                  // As the app's menus are: an icon on every entry, the
                  // destructive one in the danger colour.
                  ItemActionButton(
                    label: const Text('Rename'),
                    icon: const Icon(Icons.edit_outlined),
                    action: () => picked.add('rename'),
                  ),
                  ItemActionButton(
                    label: const Text('Remove'),
                    icon: const Icon(Icons.delete_outline),
                    danger: true,
                    action: () => picked.add('remove'),
                  ),
                ],
              ),
            ),
          );
          final button = find.byType(LookMenuButton);
          expect(tester.getSize(button), const Size.square(44));
          expect(find.byTooltip('More options'), findsOneWidget);
          final walk = await walkDpad(tester);
          walk.expectAllReachable(within: button);
          if (input == InputDevice.dPad) {
            focusNodeIn(button).requestFocus();
            await tester.pump();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            await tester.tap(button);
          }
          await _settle(tester);
          await lookCaptureAfter(tester, 'combine');
          expect(find.text('Rename'), findsOneWidget);
          if (input == InputDevice.dPad) {
            final sheet = find.byType(BottomSheet);
            final sheetWalk = await walkDpad(tester);
            sheetWalk.expectStartsInside(sheet);
            sheetWalk.expectAllReachable(within: sheet);
            focusNodeIn(find.ancestor(of: find.text('Remove'), matching: find.byType(LookButton))).requestFocus();
            await tester.pump();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          } else {
            expect(find.byWidgetPredicate((widget) => widget is PopupMenuItem), findsWidgets);
            await tester.tap(find.text('Remove'));
          }
          await _settle(tester);
          expect(picked, ['remove']);
          expect(find.text('Rename'), findsNothing);
        });
      }
    });
  }
}
