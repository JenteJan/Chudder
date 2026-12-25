// The full player's controls on a remote, now that they leave the tree once
// they have faded out: a press brings them back with the selection on the
// control it was on when they went, not back on play.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/models/subtitles/subtitle_cues.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_progress_bar.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

import 'dpad_fakes.dart';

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

/// The player's notifier, counting the pauses asked of it.
class _CountingPlayer extends VideoPlayerNotifier {
  _CountingPlayer(super.ref);

  static int pauses = 0;
  static int plays = 0;
  static final seeks = <Duration>[];

  @override
  Future<void> userSeek(Duration position, {bool scrub = false}) async {
    seeks.add(position);
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: position));
  }

  @override
  Future<void> userPlay() async {
    plays++;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: true));
  }

  @override
  Future<void> userPlayOrPause() async =>
      ref.read(mediaPlaybackProvider).playing ? userPause() : userPlay();

  @override
  Future<void> userPause() async {
    pauses++;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: false));
  }
}

/// The full player on a television, playing the middle of three episodes.
Future<void> _pumpPlayer(WidgetTester tester, {Override? player, bool opening = false}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  final PlaybackModel playing = DirectPlaybackModel(
    item: episodes[1],
    media: const Media(url: 'episode'),
    queue: episodes,
  );
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...(player == null ? playerFakes : [userProvider.overrideWith(AdminUser.new), player]),
        sharedPreferencesProvider.overrideWithValue(preferences),
        pipStateProvider.overrideWith((ref) => Stream.value(false)),
        playBackModel.overrideWith((ref) => playing),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.fullScreen,
            playing: true,
            position: const Duration(minutes: 3),
            duration: const Duration(minutes: 22),
            awaitingFirstFrame: opening,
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

void main() {
  testWidgets('back during a walk on the scrubber: the walk is undone, the player stays', (tester) async {
    await _pumpPlayer(tester);

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
    }

    bool walking() => tester.widget<VideoProgressBar>(find.byType(VideoProgressBar)).scrubbing;

    // Onto the controls, up to the scrubber, and a few steps along it.
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowRight);
    expect(walking(), isTrue, reason: 'right on the scrubber did not start a walk');

    // Android sends its back button as a system back, not as a key.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(DesktopControls), findsOneWidget, reason: 'back during a walk left the player');
    expect(walking(), isFalse, reason: 'the walk was not undone');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('an arrow held on the scrubber: the bar follows, the buttons are not built again', (tester) async {
    await _pumpPlayer(tester);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
    }

    VideoProgressBar bar() => tester.widget<VideoProgressBar>(find.byType(VideoProgressBar));
    bool ringed() => tester
        .widget<FocusRing>(find.ancestor(of: find.byType(VideoProgressBar), matching: find.byType(FocusRing)).first)
        .visible;

    await press(LogicalKeyboardKey.arrowDown);
    expect(ringed(), isFalse);

    final built = <String>[];
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) => built.add(element.widget.runtimeType.toString());
    try {
      await press(LogicalKeyboardKey.arrowUp);
      expect(ringed(), isTrue, reason: 'nothing shows that the bar is selected');
      expect(built, isNot(contains('DesktopControls')), reason: 'moving onto the bar built all the controls again');

      built.clear();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 50));
      var last = bar().position;
      expect(last, greaterThan(const Duration(minutes: 3)));
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 50));
        expect(bar().position, greaterThan(last), reason: 'the bar stood still at repeat $i');
        last = bar().position;
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      expect(bar().scrubbing, isTrue);
      expect(bar().origin, const Duration(minutes: 3));
      expect(built.where((name) => name == 'DesktopControls' || name.startsWith('Player')), isEmpty,
          reason: 'the walk built the controls round the bar again');
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }

    // Off the bar: the walk is withdrawn and the ring goes.
    await press(LogicalKeyboardKey.arrowDown);
    expect(bar().scrubbing, isFalse);
    expect(ringed(), isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('controls timed out, OK: the film pauses and the controls come, on play', (tester) async {
    _CountingPlayer.pauses = 0;
    await _pumpPlayer(tester, player: videoPlayerProvider.overrideWith(_CountingPlayer.new));

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the controls did not time out');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(_CountingPlayer.pauses, 1, reason: 'one OK did not pause the film');
    expect(find.byType(PlayerPlayButton), findsOneWidget, reason: 'one OK did not bring the controls');
    final play = tester.getRect(find.byType(PlayerPlayButton));
    expect(play.contains(FocusManager.instance.primaryFocus!.rect.center), isTrue,
        reason: 'the selection is not on play, where the next OK carries on');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('selection left on another control, timed out, OK: still one pause, and on play', (tester) async {
    _CountingPlayer.pauses = 0;
    _CountingPlayer.plays = 0;
    await _pumpPlayer(tester, player: videoPlayerProvider.overrideWith(_CountingPlayer.new));
    // Walk off play/pause, the way watching with the remote leaves it.
    for (final key in [LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight]) {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 50));
    }
    final play = tester.getRect(find.byType(PlayerPlayButton));
    expect(play.contains(FocusManager.instance.primaryFocus!.rect.center), isFalse, reason: 'still on play');
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the controls did not time out');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_CountingPlayer.pauses, 1, reason: 'OK did not pause');
    expect(_CountingPlayer.plays, 0, reason: 'OK paused and then played again');
    final now = tester.getRect(find.byType(PlayerPlayButton));
    expect(now.contains(FocusManager.instance.primaryFocus!.rect.center), isTrue,
        reason: 'the selection went back to where it was, not to play');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the selection lost altogether, as after the next film started: a press brings it back', (tester) async {
    await _pumpPlayer(tester);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(PlayerPlayButton), findsOneWidget, reason: 'the remote is dead: no controls');
    final primary = FocusManager.instance.primaryFocus;
    expect(primary, isNot(isA<FocusScopeNode>()), reason: 'nothing on the controls has the selection');
    expect(primary?.context, isNotNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a digit jump, then Back: back where it was, and the film stays open', (tester) async {
    _CountingPlayer.seeks.clear();
    await _pumpPlayer(tester, player: videoPlayerProvider.overrideWith(_CountingPlayer.new));
    final before = tester.element(find.byType(PlayerPlayButton));
    final container = ProviderScope.containerOf(before);
    final from = container.read(mediaPlaybackProvider).position;

    await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
    await tester.pump(const Duration(milliseconds: 32));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 32));
    expect(_CountingPlayer.seeks, hasLength(1), reason: 'OK on the scrubber did not jump');
    expect(_CountingPlayer.seeks.single, isNot(from));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 32));
    expect(_CountingPlayer.seeks.last, from, reason: 'Back did not undo the jump');
    expect(find.byType(PlayerPlayButton), findsOneWidget, reason: 'Back closed the film instead');

    // Later, Back is Back again.
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('controls timed out, a digit: the jump waits on the scrubber, where OK makes it', (tester) async {
    await _pumpPlayer(tester);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(VideoProgressBar), findsNothing, reason: 'the controls did not time out');

    await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.widget<VideoProgressBar>(find.byType(VideoProgressBar)).scrubbing, isTrue,
        reason: 'the digit did not park the scrubber');
    final bar = tester.getRect(find.byType(VideoProgressBar));
    expect(bar.contains(FocusManager.instance.primaryFocus!.rect.center), isTrue,
        reason: 'the selection is not on the scrubber, so OK would not make the jump');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('controls timed out and back: the selection is where it was', (tester) async {
    await _pumpPlayer(tester);

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
    }

    // Onto the controls, and one along from play.
    await press(LogicalKeyboardKey.arrowDown);
    final play = tester.getRect(find.byType(PlayerPlayButton));
    expect(
      play.contains(FocusManager.instance.primaryFocus!.rect.center),
      isTrue,
      reason: 'the first press lands on play',
    );
    await press(LogicalKeyboardKey.arrowRight);
    final chosen = FocusManager.instance.primaryFocus!.rect;
    expect(chosen.contains(play.center), isFalse, reason: 'right moved off play');

    // Left alone, they time out and fade - and leave the tree.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the faded-out controls stayed in the tree');

    // A press brings them back, on the control that was chosen.
    await press(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PlayerPlayButton), findsOneWidget);
    final back = FocusManager.instance.primaryFocus!.rect;
    expect(back.center, chosen.center, reason: 'the selection came back somewhere else');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the remote resting on the volume: the controls still time out, the volume panel with them', (tester) async {
    await _pumpPlayer(tester);
    // Onto the controls, then the remote set down on the volume.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 50));
    final volume = find.byType(VideoVolumeSlider);
    expect(volume, findsOneWidget);
    // The volume is one stop on a television: the node round the slider.
    final stop = find.ancestor(
      of: volume,
      matching: find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'volume'),
    );
    tester.widget<Focus>(stop.first).focusNode!.requestFocus();
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsNothing, reason: 'held up for good by the focus on the volume');
    // As the other test leaves: the player's timers run out with it gone.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  // The subtitles stood at their usual place for a moment each time the
  // controls came back, then jumped up over them.
  testWidgets('controls coming back: the subtitle is above them from the first frame', (tester) async {
    await _pumpPlayer(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    final timing = container.read(subtitleTimingProvider.notifier);
    // ignore: invalid_use_of_protected_member
    timing.state = timing.state.copyWith(
      cues: () => SubtitleCueList(const [SubtitleCue(Duration.zero, Duration(hours: 1), 'A line of dialogue')]),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    double bottom() => tester.getRect(find.text('A line of dialogue').first).bottom;
    final up = bottom();

    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the controls did not time out');
    final down = bottom();
    expect(down, greaterThan(up), reason: 'the subtitle did not come down with the controls away');

    for (var round = 0; round < 3; round++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      final first = bottom();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(first, bottom(), reason: 'round $round: the subtitle moved after the controls came: $first then ${bottom()}');
      expect(first, up, reason: 'round $round: not where it stood above the controls before');
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  // Measured while no line was showing, the controls' height came out as
  // nothing, and each new line under the controls showed low for a frame and
  // then jumped up.
  testWidgets('a new line with the controls up: above them from its first frame', (tester) async {
    await _pumpPlayer(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    final timing = container.read(subtitleTimingProvider.notifier);
    void cues(List<SubtitleCue> list) {
      // ignore: invalid_use_of_protected_member
      timing.state = timing.state.copyWith(cues: () => SubtitleCueList(list));
    }

    double bottom() => tester.getRect(find.text('A line of dialogue').first).bottom;
    cues(const [SubtitleCue(Duration.zero, Duration(hours: 1), 'A line of dialogue')]);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final up = bottom();

    for (var round = 0; round < 3; round++) {
      // A pause between lines, then the next one.
      cues(const [SubtitleCue(Duration(hours: 5), Duration(hours: 6), 'later')]);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('A line of dialogue'), findsNothing);
      cues(const [SubtitleCue(Duration.zero, Duration(hours: 1), 'A line of dialogue')]);
      // The frame the line is first drawn in.
      await tester.pump(const Duration(milliseconds: 16));
      expect(bottom(), up, reason: 'round $round: the new line came in low, under the controls');
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  // The owner's ask: while a film opens the controls stay, or nothing says it
  // is loading. They go as usual once it plays.
  testWidgets('opening: the controls outlast their time-out, a remote still walks them, and they go once it plays',
      (tester) async {
    await _pumpPlayer(tester, opening: true);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsOneWidget, reason: 'the controls timed out while it was opening');
    // Loading, not playing: the play button turns a spinner, never pause.
    final playButton = find.byType(PlayerPlayButton);
    expect(find.descendant(of: playButton, matching: find.byType(LookSpinner)), findsOneWidget);
    expect(find.descendant(of: playButton, matching: find.byIcon(IconsaxPlusBold.pause)), findsNothing);
    // Also before the player says it plays: loading, not play.
    final container0 = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    container0.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: false));
    await tester.pump();
    expect(find.descendant(of: playButton, matching: find.byType(LookSpinner)), findsOneWidget);
    container0.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: true));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 50));
    final primary = FocusManager.instance.primaryFocus;
    expect(primary, isNot(isA<FocusScopeNode>()), reason: 'the remote did not reach the controls');
    expect(primary?.context, isNotNull);

    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(awaitingFirstFrame: false));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the controls stayed once it played');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('controls down when the next film starts opening: they come up and stay', (tester) async {
    await _pumpPlayer(tester);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsNothing, reason: 'the controls did not time out');

    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(awaitingFirstFrame: true));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(PlayerPlayButton), findsOneWidget, reason: 'the controls did not come up for the opening');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  // The one loading (playbackLoadingProvider) on the full controls: OK on
  // the spinner still plays or pauses, and a stall mid film shows the same
  // spinner once it outlasts the hold-off.
  testWidgets('loading: OK on play still toggles, and a lasting stall shows the same spinner', (tester) async {
    _CountingPlayer.pauses = 0;
    _CountingPlayer.plays = 0;
    await _pumpPlayer(tester, player: videoPlayerProvider.overrideWith(_CountingPlayer.new), opening: true);
    final play = find.byType(PlayerPlayButton);
    final spinner = find.descendant(of: play, matching: find.byType(LookSpinner));
    expect(spinner, findsOneWidget);

    // The selection on play: the button's own node, the nearest above its glyph.
    Focus.of(tester.element(spinner)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 50));
    expect(_CountingPlayer.pauses, 1, reason: 'OK on the loading play did not pause');
    expect(spinner, findsOneWidget, reason: 'opening, paused: still loading');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 50));
    expect(_CountingPlayer.plays, 1, reason: 'OK on the loading play did not play');

    // Opened; then a stall while it plays.
    final container = ProviderScope.containerOf(tester.element(find.byType(DesktopControls)));
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(awaitingFirstFrame: false));
    await tester.pump();
    expect(spinner, findsNothing);
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: true));
    await tester.pump(PlaybackLoading.stallHoldOff ~/ 2);
    expect(spinner, findsNothing, reason: 'a blip flashed the spinner');
    await tester.pump(PlaybackLoading.stallHoldOff);
    expect(spinner, findsOneWidget, reason: 'a lasting stall did not show');
    expect(tester.widget<VideoProgressBar>(find.byType(VideoProgressBar)).buffering, isTrue,
        reason: 'the bar did not show the same wait');
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: false));
    await tester.pump();
    expect(spinner, findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });
}
