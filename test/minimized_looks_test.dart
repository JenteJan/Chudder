// The minimized players, the music player and the live TV controls in each
// button look: Classic, Glass and Spotlight. Each lays out without
// overflowing, its controls are drawn by the look's own button, and a remote
// reaches every one of them.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/look_capture.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/audio_lyrics_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/audio_player_full_screen.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/tv_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'dpad/dpad_fakes.dart';
import 'dpad/dpad_walk.dart';

EpisodeModel _episode(int episode) => EpisodeModel(
  seriesName: 'Show',
  season: 1,
  episode: episode,
  episodeEnd: null,
  name: 'Episode $episode',
  id: 'show-1-$episode',
  overview: const OverviewModel(),
  parentId: 'show',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: null,
  canDelete: null,
);

AudioModel _track(int number) => AudioModel(
  name: 'Track $number',
  id: 'track-$number',
  album: 'Album',
  albumId: 'album',
  overview: const OverviewModel(),
  parentId: 'album',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: const UserData(),
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
);

/// Lyrics that never load: no server here.
class _NoLyrics extends AudioLyricsNotifier {
  _NoLyrics(super.ref);

  @override
  Future<void> loadForTrack(String? itemId) async {}
}

/// No downloads: the item menu asks whether the track is on the device.
class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The music player listens to the router's back button.
class _Host extends RouterDelegate<Object> with ChangeNotifier {
  _Host(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) => child;

  @override
  Future<bool> popRoute() async => false;

  @override
  Future<void> setNewRoutePath(Object configuration) async {}
}

AdaptiveLayoutModel _layout(Size size, InputDevice input) =>
    AdaptiveLayoutModel(
      viewSize: size.width < 600 ? ViewSize.phone : ViewSize.desktop,
      layoutMode: size.width < 600 ? LayoutMode.single : LayoutMode.dual,
      inputDevice: input,
      platform: TargetPlatform.windows,
      isDesktop: size.width >= 600,
      posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
      controller: const {},
      sideBarWidth: 0,
      topBarHeight: 0,
      statusBarHeight: 0,
    );

Future<void> _pump(
  WidgetTester tester, {
  required ButtonLook look,
  required Widget child,
  required List<Override> overrides,
  Size size = const Size(1280, 800),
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
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
  await lookCaptureAfter(tester, 'minimized');
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// Every icon control of [within] is the look's button: no Material icon
/// button left over that draws its own way.
void _expectLookButtons(Finder within, {required String reason}) {
  expect(
    find.descendant(of: within, matching: find.byType(LookButton)),
    findsWidgets,
    reason: reason,
  );
}

/// Every icon control of [within] in one colour - the ⋯ as well, which used
/// to be brighter than the rest: the glyphs inside the look's buttons, less
/// play (its own dark glyph) and those given a colour that means something
/// (the red heart, next lit for the credits).
void _expectOneColour(Finder within, {required String reason}) {
  final colours = <Color?>{};
  final icons = find.descendant(
    of: within,
    matching: find.descendant(of: find.byType(LookButton), matching: find.byType(Icon)),
  );
  for (final element in icons.evaluate()) {
    final icon = element.widget as Icon;
    if (icon.color != null) continue;
    final inPlay = find
        .ancestor(of: find.byElementPredicate((e) => e == element), matching: find.byType(PlayerPlayButton))
        .evaluate()
        .isNotEmpty;
    if (inPlay) continue;
    colours.add(IconTheme.of(element).color);
  }
  expect(colours, hasLength(1), reason: '$reason: $colours');
}

/// The remote starts on play, as it does when the controls come up.
Future<void> _focusFirst(WidgetTester tester) async {
  for (final from in [
    ...find.byType(PlayerPlayButton).evaluate(),
    ...find.byType(LookButton).evaluate(),
  ]) {
    final focus = find.descendant(
      of: find.byElementPredicate((e) => e == from),
      matching: find.byType(Focus),
    );
    for (final element in focus.evaluate()) {
      final node = (element.widget as Focus).focusNode;
      if (node != null && node.canRequestFocus) {
        node.requestFocus();
        await tester.pump();
        return;
      }
    }
  }
}

void main() {
  late SharedPreferences preferences;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  List<Override> video() => [
    ...playerFakes,
    sharedPreferencesProvider.overrideWithValue(preferences),
    playBackModel.overrideWith(
      (ref) => DirectPlaybackModel(
        item: episodes[1],
        media: const Media(url: 'episode'),
        queue: episodes,
      ),
    ),
    mediaPlaybackProvider.overrideWith(
      (ref) => MediaPlaybackModel(
        state: VideoPlayerState.minimized,
        playing: true,
        position: const Duration(minutes: 3),
        duration: const Duration(minutes: 22),
      ),
    ),
  ];

  final tracks = [for (var i = 1; i <= 5; i++) _track(i)];
  List<Override> music({VideoPlayerState state = VideoPlayerState.minimized}) =>
      [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        playBackModel.overrideWith(
          (ref) => DirectPlaybackModel(
            item: tracks.first,
            media: const Media(url: 'track'),
            queue: tracks,
            playbackQueue: PlaybackQueueState.fromQueue(
              tracks,
              initialItemId: tracks.first.id,
            ).addToNextUp([_track(9)]),
          ),
        ),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: state,
            playing: true,
            position: const Duration(minutes: 1),
            duration: const Duration(minutes: 4),
          ),
        ),
        audioLyricsProvider.overrideWith((ref) => _NoLyrics(ref)),
        syncProvider.overrideWith((ref) => _NoSync()),
      ];

  for (final look in ButtonLook.values) {
    group(look.name, () {
      for (final width in [1280.0, 700.0]) {
        testWidgets(
          'the video bar at $width: no overflow, every control by remote',
          (tester) async {
            await _pump(
              tester,
              look: look,
              size: Size(width, 600),
              overrides: video(),
              child: const Align(
                alignment: Alignment.bottomCenter,
                child: FloatingPlayerBar(),
              ),
            );
            expect(tester.takeException(), isNull);
            _expectLookButtons(
              find.byType(FloatingPlayerBar),
              reason: 'the bar\'s icon controls',
            );
            expect(
              find.descendant(of: find.byType(FloatingPlayerBar), matching: find.byType(IconButton)),
              findsNothing,
              reason: 'cast and volume are the player\'s controls, not Material icon buttons',
            );
            _expectOneColour(find.byType(FloatingPlayerBar), reason: 'the bar\'s icons, the ⋯ included');
            // A video plays in it: nothing in the bar blurs, or the blur ran
            // again with every frame of the video.
            expect(
              find.descendant(of: find.byType(FloatingPlayerBar), matching: find.byType(BackdropFilter)),
              findsNothing,
            );
            await _focusFirst(tester);
            final walk = await walkDpad(tester);
            walk.expectAllReachable(within: find.byType(FloatingPlayerBar));
          },
        );
      }

      testWidgets(
        'the music bar: no overflow, every control by remote, the Iconsax ⋯',
        (tester) async {
          await _pump(
            tester,
            look: look,
            overrides: music(),
            child: const Align(
              alignment: Alignment.bottomCenter,
              child: FloatingPlayerBar(),
            ),
          );
          expect(tester.takeException(), isNull);
          expect(
            find.byType(PopupMenuButton),
            findsNothing,
            reason: 'the Material three dots are gone',
          );
          _expectLookButtons(
            find.byType(FloatingPlayerBar),
            reason: 'previous, next, shuffle, repeat, the actions',
          );
          expect(
            find.descendant(of: find.byType(FloatingPlayerBar), matching: find.byType(IconButton)),
            findsNothing,
          );
          _expectOneColour(find.byType(FloatingPlayerBar), reason: 'the music bar\'s icons, the ⋯ included');
          // No video in it: glass frosts the page under it.
          expect(
            find.descendant(of: find.byType(FloatingPlayerBar), matching: find.byType(BackdropFilter)),
            look == ButtonLook.glass ? findsWidgets : findsNothing,
          );
          await _focusFirst(tester);
          final walk = await walkDpad(tester);
          walk.expectAllReachable(within: find.byType(FloatingPlayerBar));
        },
      );

      testWidgets(
        'the full-screen music player: no overflow, every control by remote',
        (tester) async {
          await _pump(
            tester,
            look: look,
            size: const Size(1920, 1700),
            overrides: music(state: VideoPlayerState.fullScreen),
            child: Router(
              routerDelegate: _Host(const AudioPlayerFullScreen()),
              backButtonDispatcher: RootBackButtonDispatcher(),
            ),
          );
          expect(tester.takeException(), isNull);
          expect(find.byType(PlayerPlayButton), findsOneWidget);
          for (final label in [
            'Shuffle',
            'Previous',
            'Next',
            'Minimize',
            'Options',
            'Stop',
            'Queue',
          ]) {
            expect(
              find
                      .ancestor(
                        of: find.byTooltip(label).first,
                        matching: find.byType(LookButton),
                      )
                      .evaluate()
                      .isNotEmpty ||
                  find
                      .descendant(
                        of: find.byTooltip(label).first,
                        matching: find.byType(LookButton),
                      )
                      .evaluate()
                      .isNotEmpty,
              isTrue,
              reason: '$label is the look\'s button',
            );
          }
          await _focusFirst(tester);
          final walk = await walkDpad(tester);
          walk.expectAllReachable(within: find.byType(AudioPlayerFullScreen));
        },
      );

      // A phone, a laptop and a big screen: the page lays out at each, the
      // title starting where the art does.
      for (final screen in [const Size(400, 860), const Size(1280, 800), const Size(2560, 1440)]) {
        testWidgets(
          'the full-screen music player at ${screen.width.round()}x${screen.height.round()}: no overflow',
          (tester) async {
            await _pump(
              tester,
              look: look,
              size: screen,
              input: InputDevice.pointer,
              overrides: music(state: VideoPlayerState.fullScreen),
              child: Router(
                routerDelegate: _Host(const AudioPlayerFullScreen()),
                backButtonDispatcher: RootBackButtonDispatcher(),
              ),
            );
            await lookCaptureAfter(tester, 'music');
            expect(tester.takeException(), isNull);
            // The art: the card round the album's placeholder.
            final art = tester.getTopLeft(
              find
                  .ancestor(of: find.byIcon(FladderItemType.audio.selectedicon), matching: find.byType(FocusButton))
                  .first,
            );
            final title = tester.getTopLeft(find.text('Track 1').first);
            expect(title.dx, moreOrLessEquals(art.dx, epsilon: 1), reason: 'the title starts where the art does');
            expect(find.byType(PlayerPlayButton), findsOneWidget);
          },
        );
      }

      // A large window, and one small enough that its rows shed into the ⋯.
      for (final screen in [const Size(1800, 1000), const Size(640, 1000)]) {
      testWidgets(
        'the floating window at ${screen.width}: no overflow, its controls the look\'s',
        (tester) async {
          await _pump(
            tester,
            look: look,
            size: screen,
            input: InputDevice.pointer,
            overrides: video(),
            child: const FloatingVideoWindow(),
          );
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.addPointer(location: Offset.zero);
          final window = find.descendant(
            of: find.byType(FloatingVideoWindow),
            matching: find.byType(MouseRegion),
          );
          await mouse.moveTo(tester.getCenter(window.first));
          await tester.pump(const Duration(milliseconds: 200));
          await lookCaptureAfter(tester, 'window');
          expect(tester.takeException(), isNull);
          for (final label in [
            'Dock to the bottom bar',
            'Stop',
            'Expand player',
          ]) {
            expect(
              find.ancestor(
                of: find.byTooltip(label),
                matching: find.byType(LookButton),
              ),
              findsOneWidget,
              reason: label,
            );
          }
          // A small window lays glass's corner buttons bare (its capsules
          // collided there), so the skips stay in it in every look.
          expect(find.byType(MinimizedSeekButton), findsNWidgets(2));
          // The transport: the skips and play in one group - one capsule in
          // glass. (Previous and next are the full player's.)
          expect(find.byType(MinimizedStepButton), findsNothing);
          for (final piece in [MinimizedSeekButton, PlayerPlayButton]) {
            expect(
              find.descendant(of: find.byType(PlayerControlGroup), matching: find.byType(piece)),
              findsWidgets,
              reason: '$piece in the transport group',
            );
          }
          final controls = find.descendant(
            of: find.byType(FloatingVideoWindow),
            matching: find.byType(PlayerControlsTheme),
          );
          expect(controls, findsOneWidget);
          expect(
            find.descendant(of: controls, matching: find.byType(IconButton)),
            findsNothing,
            reason: 'every control the look\'s: no Material icon button left',
          );
          _expectOneColour(controls, reason: 'the window\'s icons, the ⋯ included');
        },
      );
      }

      testWidgets(
        'the live TV controls: no overflow, every control by remote',
        (tester) async {
          final shown = ValueNotifier(true);
          addTearDown(shown.dispose);
          await _pump(
            tester,
            look: look,
            size: const Size(1920, 1080),
            overrides: video(),
            child: ValueListenableBuilder(
              valueListenable: shown,
              builder: (context, value, _) => value
                  ? TvPlayerControls(showGuide: (_) {})
                  : const SizedBox.shrink(),
            ),
          );
          expect(tester.takeException(), isNull);
          expect(
            find.byType(PlayerPlayButton),
            findsWidgets,
            reason: 'the player\'s round play, not a tonal square',
          );
          _expectLookButtons(
            find.byType(TvPlayerControls),
            reason: 'options, guide, stop',
          );
          await _focusFirst(tester);
          final walk = await walkDpad(tester);
          // The look's own controls here, every one: the player keeps some
          // arrows for itself (seeking), and the pieces it shares with the
          // full player (SyncPlay, volume, full screen) are walked there.
          final lookButtons = find.descendant(
            of: find.byType(TvPlayerControls),
            matching: find.byType(LookButton),
          );
          for (final element in lookButtons.evaluate()) {
            if ((element.widget as LookButton).onTap == null) continue;
            final nodes = find
                .descendant(
                  of: find.byElementPredicate((e) => e == element),
                  matching: find.byType(Focus),
                )
                .evaluate()
                .map((e) => (e.widget as Focus).focusNode);
            expect(
              nodes.any(walk.reached.contains),
              isTrue,
              reason: '${(element.widget as LookButton).tooltip} by remote',
            );
          }
          // Taken down inside the provider scope, as leaving the player
          // does: what the controls tidy up on the way out still has its
          // providers.
          // The seek indicator's own timers run out first: it sets its
          // state from them even once it is gone.
          await tester.pump(const Duration(seconds: 10));
          shown.value = false;
          await tester.pump();
          await tester.pump(const Duration(seconds: 10));
        },
      );
    });
  }
}
