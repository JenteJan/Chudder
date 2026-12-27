// The next-up card over the full player, by remote: when it comes up at the
// end of a film the selection must land somewhere on it, and the pad must go
// on working - not die with the controls stepping out of the focus order
// behind it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/shared/progress_floating_button.dart';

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

const _duration = Duration(minutes: 22);

/// The full player on a television with the next-up wrapper round it, a
/// minute from the end; [queued] items after the one playing.
Future<ProviderContainer> _pumpPlayer(WidgetTester tester, {required bool queued}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = queued ? [for (var e = 1; e <= 3; e++) _episode(e)] : [_episode(2)];
  final PlaybackModel playing = DirectPlaybackModel(
    item: episodes[queued ? 1 : 0],
    media: const Media(url: 'episode'),
    queue: episodes,
  );
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...playerFakes,
        argumentsStateProvider.overrideWith((ref) => ArgumentsModel(htpcMode: true, leanBackMode: true)),
        sharedPreferencesProvider.overrideWithValue(preferences),
        pipStateProvider.overrideWith((ref) => Stream.value(false)),
        playBackModel.overrideWith((ref) => playing),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.fullScreen,
            playing: true,
            position: _duration - const Duration(minutes: 1),
            duration: _duration,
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
            body: PlayerControlsTheme(
              child: VideoPlayerNextWrapper(
                video: SizedBox.expand(),
                controls: DesktopControls(),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  final container = ProviderScope.containerOf(tester.element(find.byType(VideoPlayerNextWrapper)));
  // No recommendation fetched from a server that is not there.
  container.read(videoPlayerSettingsProvider.notifier).state =
      container.read(videoPlayerSettingsProvider).copyWith(recommendNextItem: false);
  return container;
}

Future<void> _reachEnd(WidgetTester tester, ProviderContainer container) async {
  // The controls on screen and a control selected, as when a film is watched
  // with the remote in hand.
  await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
  await tester.pump(const Duration(milliseconds: 50));
  container.read(mediaPlaybackProvider.notifier).update(
        (state) => state.copyWith(position: _duration - const Duration(seconds: 20)),
      );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('next-up comes up: the selection lands on the card, and the pad can leave it', (tester) async {
    final container = await _pumpPlayer(tester, queued: true);
    await _reachEnd(tester, container);

    final card = find.byType(NextUpCard);
    expect(card, findsOneWidget, reason: 'the card did not come up');
    final primary = FocusManager.instance.primaryFocus;
    expect(primary?.context, isNotNull, reason: 'nothing has the selection once the card is up');
    expect(
      find.ancestor(of: find.byElementPredicate((e) => e == primary!.context), matching: card),
      findsOneWidget,
      reason: 'the selection is not on the card: ${primary?.debugLabel}',
    );

    // On the button that says it plays the next one, not on the countdown's.
    expect(
      find.descendant(
        of: find.ancestor(of: find.byElementPredicate((e) => e == primary!.context), matching: find.byType(LookButton)),
        matching: find.text('Play next video'),
      ),
      findsOneWidget,
    );

    // The pad must be able to leave it for the row
    // under the shrunken player. Inside a focus scope of its own it could not.
    final before = primary!.rect;
    for (final key in [LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowDown]) {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(FocusManager.instance.primaryFocus?.rect, isNot(before), reason: 'the pad could not leave the card');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  group('the countdown', () {
    Future<(ProviderContainer, RestartableTimerController)> countingDown(WidgetTester tester) async {
      final container = await _pumpPlayer(tester, queued: true);
      await _reachEnd(tester, container);
      final controller = tester
          .widgetList<ProgressFloatingButton>(find.byType(ProgressFloatingButton))
          .map((button) => button.controller)
          .nonNulls
          .first;
      expect(controller.timerIsActive, isTrue);
      return (container, controller);
    }

    void now(ProviderContainer container, {required bool playing, bool completed = false}) => container
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(playing: playing, completed: completed));

    Future<void> leave(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    }

    testWidgets('waits while the film is paused, and goes on with it', (tester) async {
      final (container, controller) = await countingDown(tester);
      now(container, playing: false);
      await tester.pump();
      expect(controller.timerIsActive, isFalse);
      now(container, playing: true);
      await tester.pump();
      expect(controller.timerIsActive, isTrue);
      await leave(tester);
    });

    testWidgets('stopped by its own button, it stays so', (tester) async {
      final (container, controller) = await countingDown(tester);
      controller.playPause();
      now(container, playing: false);
      now(container, playing: true);
      await tester.pump();
      expect(controller.timerIsActive, isFalse);
      await leave(tester);
    });

    testWidgets('goes on at the end of the film, which plays no more', (tester) async {
      // The position shown still stands short of it.
      final (container, controller) = await countingDown(tester);
      now(container, playing: false);
      now(container, playing: false, completed: true);
      await tester.pump();
      expect(controller.timerIsActive, isTrue);
      await leave(tester);
    });
  });

  testWidgets('nothing to play next: no card, and the controls keep the pad', (tester) async {
    final container = await _pumpPlayer(tester, queued: false);
    await _reachEnd(tester, container);

    expect(find.byType(NextUpCard), findsNothing);
    final before = FocusManager.instance.primaryFocus?.rect;
    expect(before, isNotNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 50));
    expect(FocusManager.instance.primaryFocus?.rect, isNot(before), reason: 'the pad is dead at the end of a film');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the next film starts by itself: the card goes, and the remote still works', (tester) async {
    final container = await _pumpPlayer(tester, queued: true);
    await _reachEnd(tester, container);
    expect(find.byType(NextUpCard), findsOneWidget);

    // Autoplay: the next episode is the one playing, from its start.
    final next = _episode(3);
    container.read(playBackModel.notifier).state = DirectPlaybackModel(
      item: next,
      media: const Media(url: 'episode-3'),
      queue: [for (var e = 1; e <= 3; e++) _episode(e)],
    );
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: Duration.zero));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(NextUpCard), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final primary = FocusManager.instance.primaryFocus;
    expect(find.byType(PlayerPlayButton), findsOneWidget, reason: 'the press brought no controls: ${primary?.debugLabel}');
    expect(primary is FocusScopeNode, isFalse, reason: 'nothing on the controls has the selection: ${primary?.debugLabel}');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });
}
