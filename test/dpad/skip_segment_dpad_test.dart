// The skip button (intro, recap, preview, credits, commercial) on a remote.
// It stood outside the controls' focus scope, so the arrows never reached it,
// and with the controls down OK paused the film and brought the controls
// instead of skipping: the button on screen could not be pressed at all.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_controls_extras.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/navigation_scaffold/components/video_player_bar_content.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/minimized_segment_skip.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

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

/// The player's notifier, keeping count of what was asked of it.
class _CountingPlayer extends VideoPlayerNotifier {
  _CountingPlayer(super.ref);

  static int pauses = 0;
  static final seeks = <Duration>[];

  @override
  Future<void> userSeek(Duration position, {bool scrub = false}) async {
    seeks.add(position);
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: position));
  }

  @override
  Future<void> userPlayOrPause() async => ref.read(mediaPlaybackProvider).playing ? userPause() : userPlay();

  @override
  Future<void> userPlay() async =>
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: true));

  @override
  Future<void> userPause() async {
    pauses++;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: false));
  }
}

const _segmentStart = Duration(minutes: 2, seconds: 55);
const _segmentEnd = Duration(minutes: 4);

/// The full player on a television, [into] a segment of [type] - five
/// seconds, where its skip button is at full strength - or with no segments at
/// all when there is no [type].
Future<void> _pumpPlayer(
  WidgetTester tester,
  MediaSegmentType? type, {
  Duration into = const Duration(seconds: 5),
}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // A remote has been pressed: the selection wears its mark.
  FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
  _CountingPlayer.pauses = 0;
  _CountingPlayer.seeks.clear();
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  final PlaybackModel playing = DirectPlaybackModel(
    item: episodes[1],
    media: const Media(url: 'episode'),
    queue: episodes,
    mediaSegments: MediaSegmentsModel(
      segments: [if (type != null) MediaSegment(type: type, start: _segmentStart, end: _segmentEnd)],
    ),
  );
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        userProvider.overrideWith(AdminUser.new),
        videoPlayerProvider.overrideWith(_CountingPlayer.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        pipStateProvider.overrideWith((ref) => Stream.value(false)),
        playBackModel.overrideWith((ref) => playing),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.fullScreen,
            playing: true,
            position: _segmentStart + into,
            duration: const Duration(minutes: 22),
          ),
        ),
      ],
      child: AdaptiveLayout(
        data: const AdaptiveLayoutModel(
          viewSize: ViewSize.television,
          layoutMode: LayoutMode.dual,
          inputDevice: InputDevice.dPad,
          television: true,
          platform: TargetPlatform.android,
          isDesktop: false,
          posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
          controller: {},
          sideBarWidth: 0,
          topBarHeight: 0,
          statusBarHeight: 0,
        ),
        child: MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            backgroundColor: Colors.black,
            body: PlayerControlsTheme(child: DesktopControls()),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _timeOut(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

final _skip = find.descendant(of: find.byType(SkipSegmentButton), matching: find.byType(LookButton));

bool _onSkip(WidgetTester tester) {
  final primary = FocusManager.instance.primaryFocus;
  if (primary == null || primary.context == null || _skip.evaluate().isEmpty) return false;
  return tester.getRect(_skip).contains(primary.rect.center);
}

/// Whether the skip button wears the look's focus mark: lit, or a ring or
/// glow painted round it.
bool _skipMarked(WidgetTester tester) {
  final look = ButtonLookData.of(tester.element(_skip));
  if (look.focusMark == FocusMark.light) {
    final box = tester.widget<AnimatedContainer>(
      find.descendant(of: _skip, matching: find.byType(AnimatedContainer)).first,
    );
    return (box.decoration! as BoxDecoration).color == look.focusFill;
  }
  return find
      .descendant(of: _skip, matching: find.byType(CustomPaint))
      .evaluate()
      .any((element) => (element.widget as CustomPaint).foregroundPainter is LookFocusMarkPainter);
}

Duration _position(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(DesktopControls))).read(mediaPlaybackProvider).position;

void main() {
  for (final type in [
    MediaSegmentType.intro,
    MediaSegmentType.recap,
    MediaSegmentType.preview,
    MediaSegmentType.outro,
    MediaSegmentType.commercial,
  ]) {
    testWidgets('${type.name}: controls down, only Skip on screen - it has the selection, marked, and OK skips', (
      tester,
    ) async {
      await _pumpPlayer(tester, type);
      await _timeOut(tester);
      expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the controls did not time out');
      expect(_skip, findsOneWidget, reason: 'no skip button on screen');
      expect(_onSkip(tester), isTrue, reason: 'the selection is not on the skip button');
      expect(_skipMarked(tester), isTrue, reason: 'the skip button shows no focus mark');

      await _press(tester, LogicalKeyboardKey.select);
      expect(_CountingPlayer.pauses, 0, reason: 'OK paused the film instead of skipping');
      expect(_CountingPlayer.seeks, [_segmentEnd], reason: 'OK did not skip to the end of the segment');
      expect(_position(tester), _segmentEnd);
      expect(find.byType(PlayerPlayButton), findsNothing, reason: 'OK brought the controls instead');

      // Past the segment the button is gone, and OK is pause and the controls
      // again.
      await tester.pump(const Duration(seconds: 1));
      await _press(tester, LogicalKeyboardKey.select);
      expect(_CountingPlayer.pauses, 1, reason: 'with no skip on offer OK no longer pauses');
      expect(find.byType(PlayerPlayButton), findsOneWidget);

      await _close(tester);
    });
  }

  testWidgets('controls down with Skip showing: up opens the controls onto Skip, left and right still seek', (
    tester,
  ) async {
    await _pumpPlayer(tester, MediaSegmentType.intro);
    await _timeOut(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.byType(PlayerPlayButton), findsNothing, reason: 'left brought the controls');
    expect(_CountingPlayer.pauses, 0);
    expect(_onSkip(tester), isTrue, reason: 'left took the selection off the skip button');

    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(find.byType(PlayerPlayButton), findsOneWidget, reason: 'up did not bring the controls');
    expect(_onSkip(tester), isTrue, reason: 'the controls did not open onto the skip button');
    expect(_skipMarked(tester), isTrue);
    expect(container.read(mediaPlaybackProvider).playing, isTrue, reason: 'up paused the film');

    await _close(tester);
  });

  testWidgets('controls up: Skip is reached from the controls by the arrows, and the controls from it', (tester) async {
    await _pumpPlayer(tester, MediaSegmentType.intro);
    // The first press lands the selection - on Skip, the one thing on offer.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_onSkip(tester), isTrue, reason: 'the controls did not open onto the skip button');

    // Down, off it onto the controls.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_onSkip(tester), isFalse, reason: 'down does not leave the skip button');
    final scope = FocusManager.instance.primaryFocus!;
    expect(scope, isNot(isA<FocusScopeNode>()), reason: 'nothing on the controls has the selection');

    // And back: from play/pause, the walk up and to the right gets there.
    final play = find.byType(PlayerPlayButton);
    var reached = false;
    for (final key in [LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp]) {
      await _press(tester, key);
      if (_onSkip(tester)) {
        reached = true;
        break;
      }
    }
    expect(reached, isTrue, reason: 'up from the controls never reaches the skip button');
    expect(play, findsOneWidget);
    expect(_skipMarked(tester), isTrue);

    // OK on it with the controls up skips too.
    await _press(tester, LogicalKeyboardKey.select);
    expect(_CountingPlayer.seeks, [_segmentEnd]);
    expect(_CountingPlayer.pauses, 0);

    await _close(tester);
  });

  // The mini bar - what a remote gets on a desk instead of the floating
  // window - carries its own skip, the same press as the full player's.
  testWidgets('the mini bar: its skip button is reached by the arrows, and OK on it skips', (tester) async {
    _CountingPlayer.seeks.clear();
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
    final PlaybackModel playing = DirectPlaybackModel(
      item: episodes[1],
      media: const Media(url: 'episode'),
      queue: episodes,
      mediaSegments: MediaSegmentsModel(
        segments: [MediaSegment(type: MediaSegmentType.intro, start: _segmentStart, end: _segmentEnd)],
      ),
    );
    await pumpDpad(
      tester,
      size: const Size(1920, 600),
      overrides: [
        userProvider.overrideWith(AdminUser.new),
        videoPlayerProvider.overrideWith(_CountingPlayer.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        playBackModel.overrideWith((ref) => playing),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.minimized,
            playing: true,
            position: _segmentStart + const Duration(seconds: 5),
            duration: const Duration(minutes: 22),
          ),
        ),
      ],
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          height: 105,
          child: LayoutBuilder(
            builder: (context, constraints) => VideoFloatingPlayerBarContent(
              constraints: constraints,
              item: episodes[1],
              itemActions: const [],
              showExpandButton: false,
              onShowExpandButton: (_) {},
              openFullScreenPlayer: () {},
            ),
          ),
        ),
      ),
    );
    final skip = find.descendant(of: find.byType(MinimizedSkipButton), matching: find.byType(LookButton));
    expect(skip, findsOneWidget, reason: 'no skip button in the bar');
    focusNodeIn(find.byType(PlayerPlayButton)).requestFocus();
    await tester.pump();

    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(MinimizedSkipButton));

    focusNodeIn(skip).requestFocus();
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.select);
    expect(_CountingPlayer.seeks, [_segmentEnd], reason: 'OK on the skip in the bar did not skip');
  });

  // OK before the arrows - the controls down, nobody having walked onto them -
  // is what a television's own players make of the one button: the skip on
  // screen if there is one, else play/pause, at once. It used to wake the
  // controls onto play/pause instead whenever the selection was not resting
  // on a full-strength skip button: a dimmed one, or one the selection had
  // not come back to.
  group('OK before the arrows', () {
    ProviderContainer container(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));

    bool playing(WidgetTester tester) => container(tester).read(mediaPlaybackProvider).playing;

    bool onPlay(WidgetTester tester) {
      final primary = FocusManager.instance.primaryFocus;
      final play = find.byType(PlayerPlayButton);
      if (primary == null || primary.context == null || play.evaluate().isEmpty) return false;
      return tester.getRect(play).contains(primary.rect.center);
    }

    testWidgets('a dimmed skip button: OK skips, and the controls stay down', (tester) async {
      // Forty seconds into a 65-second intro the button has dimmed.
      await _pumpPlayer(tester, MediaSegmentType.intro, into: const Duration(seconds: 40));
      await _timeOut(tester);
      expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the controls did not time out');
      expect(_skip, findsOneWidget, reason: 'the dimmed skip button is not on screen');

      await _press(tester, LogicalKeyboardKey.select);
      expect(_CountingPlayer.seeks, [_segmentEnd], reason: 'OK did not skip the dimmed intro');
      expect(_CountingPlayer.pauses, 0, reason: 'OK paused the film instead of skipping');
      expect(find.byType(PlayerPlayButton), findsNothing, reason: 'OK brought the controls instead');

      await _close(tester);
    });

    testWidgets('a skip on offer with the selection elsewhere: the first OK skips', (tester) async {
      await _pumpPlayer(tester, MediaSegmentType.intro);
      await _timeOut(tester);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(_onSkip(tester), isFalse, reason: 'the selection is still on the skip button');

      await _press(tester, LogicalKeyboardKey.select);
      expect(_CountingPlayer.seeks, [_segmentEnd], reason: 'the first OK only put the selection on Skip');
      expect(_CountingPlayer.pauses, 0);
      expect(find.byType(PlayerPlayButton), findsNothing, reason: 'OK brought the controls instead');
      expect(onPlay(tester), isFalse, reason: 'OK put the selection on play/pause');

      await _close(tester);
    });

    for (final key in [LogicalKeyboardKey.select, LogicalKeyboardKey.enter, LogicalKeyboardKey.gameButtonA]) {
      testWidgets('nothing to skip, ${key.debugName}: the first press pauses, the next plays', (tester) async {
        await _pumpPlayer(tester, null);
        await _timeOut(tester);
        expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the controls did not time out');

        await _press(tester, key);
        expect(_CountingPlayer.pauses, 1, reason: 'the first OK did not pause');
        expect(playing(tester), isFalse);
        // The controls come up to show it, on play/pause.
        expect(find.byType(PlayerPlayButton), findsOneWidget);
        expect(onPlay(tester), isTrue, reason: 'the controls did not open onto play/pause');

        await _press(tester, key);
        expect(playing(tester), isTrue, reason: 'the second OK did not play');
        expect(_CountingPlayer.pauses, 1);

        await _close(tester);
      });
    }

    testWidgets('paused under hidden controls - a group member paused - the first OK plays', (tester) async {
      await _pumpPlayer(tester, null);
      await _timeOut(tester);
      container(tester).read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: false));
      await tester.pump();
      expect(find.byType(PlayerPlayButton), findsNothing);

      await _press(tester, LogicalKeyboardKey.select);
      expect(playing(tester), isTrue, reason: 'the first OK did not play');
      expect(_CountingPlayer.pauses, 0);

      await _close(tester);
    });

    testWidgets('controls opened with an arrow: OK presses the selected control, not the skip', (tester) async {
      await _pumpPlayer(tester, MediaSegmentType.intro);
      await _timeOut(tester);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(find.byType(PlayerPlayButton), findsOneWidget, reason: 'up did not bring the controls');
      // Walked over to play/pause.
      focusNodeIn(find.byType(PlayerPlayButton)).requestFocus();
      await tester.pump();
      expect(onPlay(tester), isTrue);

      await _press(tester, LogicalKeyboardKey.select);
      expect(_CountingPlayer.pauses, 1, reason: 'OK did not press play/pause');
      expect(_CountingPlayer.seeks, isEmpty, reason: 'OK skipped instead of pressing the selected control');

      await _close(tester);
    });

    testWidgets('a dialog over the player takes OK', (tester) async {
      await _pumpPlayer(tester, MediaSegmentType.intro);
      await _timeOut(tester);
      var answered = 0;
      showDialog<void>(
        context: tester.element(find.byType(DesktopControls)),
        builder: (context) => AlertDialog(
          content: const Text('Still watching?'),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () {
                answered++;
                Navigator.of(context).pop();
              },
              child: const Text('Yes'),
            ),
          ],
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      await _press(tester, LogicalKeyboardKey.select);
      expect(answered, 1, reason: 'the dialog did not get OK');
      expect(_CountingPlayer.seeks, isEmpty, reason: 'OK skipped under the dialog');
      expect(_CountingPlayer.pauses, 0, reason: 'OK paused under the dialog');

      await _close(tester);
    });

    testWidgets("the remote's play/pause key is as it was: the skip on offer, else pause, controls down", (
      tester,
    ) async {
      await _pumpPlayer(tester, MediaSegmentType.intro);
      await _timeOut(tester);

      await _press(tester, LogicalKeyboardKey.mediaPlayPause);
      await tester.pump(const Duration(milliseconds: 200));
      expect(_CountingPlayer.seeks, [_segmentEnd], reason: 'play/pause did not skip the intro');
      expect(_CountingPlayer.pauses, 0);

      await tester.pump(const Duration(seconds: 1));
      await _press(tester, LogicalKeyboardKey.mediaPlayPause);
      await tester.pump(const Duration(milliseconds: 200));
      expect(_CountingPlayer.pauses, 1, reason: 'play/pause did not pause');
      expect(_CountingPlayer.seeks, [_segmentEnd]);
      expect(find.byType(PlayerPlayButton), findsNothing, reason: 'play/pause brought the controls');

      await _close(tester);
    });
  });
}
