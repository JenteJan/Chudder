// The full player on a desktop steered with the keyboard: the arrow keys make
// the input a pad, but the desk stays a desk. Esc floats the film instead of
// stopping it, and the arrows reach the buttons along the bottom.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_progress_bar.dart';
import 'package:chudder/screens/video_player/tv_player_controls.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/input_detector.dart';
import 'package:chudder/util/poster_defaults.dart';

import '../dpad/dpad_fakes.dart';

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

/// The player's notifier, counting seeks.
class _CountingPlayer extends VideoPlayerNotifier {
  _CountingPlayer(super.ref);

  static final seeks = <Duration>[];

  @override
  Future<void> userSeek(Duration position, {bool scrub = false}) async {
    seeks.add(position);
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(position: position));
  }
}

/// The player on a Windows desk, the input decided the way the app decides it:
/// by [InputDetector], starting from the mouse.
Future<ProviderContainer> _pumpDesk(WidgetTester tester, {bool television = false, bool live = false}) async {
  tester.view.physicalSize = const Size(1600, 900);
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
  final navigator = GlobalKey<NavigatorState>();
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
            position: const Duration(minutes: 3),
            duration: const Duration(minutes: 22),
          ),
        ),
      ],
      child: InputDetector(
        isDesktop: true,
        htpcMode: television,
        child: (input, _) => AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.dual,
            inputDevice: input,
            television: television,
            platform: TargetPlatform.windows,
            isDesktop: true,
            posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
            controller: const {},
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
            navigatorKey: navigator,
            home: const Scaffold(body: SizedBox.expand()),
          ),
        ),
      ),
    ),
  );
  // Opened over a page, as the app opens it: leaving pops back to that page.
  navigator.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        body: PlayerControlsTheme(child: live ? TvPlayerControls(showGuide: (_) {}) : const DesktopControls()),
      ),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  return ProviderScope.containerOf(tester.element(find.byType(live ? TvPlayerControls : DesktopControls)));
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  for (var i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

/// The control holding the selection, by the widget type it sits in.
bool _focusInside(WidgetTester tester, Finder finder) {
  final primary = FocusManager.instance.primaryFocus;
  if (primary == null || primary.context == null) return false;
  final rect = primary.rect;
  return finder.evaluate().any((element) {
    final box = element.renderObject as RenderBox?;
    if (box == null || !box.attached) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(rect.center);
  });
}

void main() {
  setUp(() {
    _CountingPlayer.seeks.clear();
  });

  testWidgets('desk: Esc after an arrow key floats the film, it does not stop it', (tester) async {
    final container = await _pumpDesk(tester);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(seconds: 1));

    await _press(tester, LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      container.read(mediaPlaybackProvider).state,
      VideoPlayerState.minimized,
      reason: 'Esc did not minimise the player',
    );
    await _unmount(tester);
  });

  testWidgets('television: Esc stops the film', (tester) async {
    final container = await _pumpDesk(tester, television: true);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(seconds: 1));
    await _press(tester, LogicalKeyboardKey.escape);
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      container.read(mediaPlaybackProvider).state,
      VideoPlayerState.disposed,
      reason: 'leaving the player on a television did not stop the film',
    );
    await _unmount(tester);
  });

  testWidgets('desk: the arrow keys reach the subtitle, audio and speed buttons', (tester) async {
    await _pumpDesk(tester);
    // The mouse resting over the picture, as it is at a desk.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(800, 300));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(810, 300));
    await tester.pump(const Duration(milliseconds: 100));
    final reached = <String>{};
    for (var i = 0; i < 12; i++) {
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      for (final button in tester.widgetList<PlayerValueButton>(find.byType(PlayerValueButton))) {
        final finder = find.byWidget(button);
        if (_focusInside(tester, finder)) reached.add(button.label);
      }
    }
    expect(reached, isNotEmpty, reason: 'left never reached a playing choice on the left of the bar');
    await tester.pump(const Duration(seconds: 1));
    // The first press, with the mouse still the input and nothing selected,
    // seeks as it always did; from then on the arrows walk the buttons.
    expect(_CountingPlayer.seeks.length, lessThanOrEqualTo(1), reason: 'walking the buttons seeked the film');
    await _unmount(tester);
  });

  testWidgets('desk: with the controls down the arrows seek; on the bar they walk it', (tester) async {
    await _pumpDesk(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    // Left alone, the controls time out.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(VideoProgressBar), findsNothing, reason: 'the controls did not time out');
    final before = _CountingPlayer.seeks.length;
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(_CountingPlayer.seeks.length, before + 1, reason: 'left with the controls down did not seek');

    // Up brings the controls; up again reaches the bar, where right walks it.
    await _press(tester, LogicalKeyboardKey.arrowUp);
    for (var i = 0; i < 4 && !_focusInside(tester, find.byType(VideoProgressBar)); i++) {
      await _press(tester, LogicalKeyboardKey.arrowUp);
    }
    expect(_focusInside(tester, find.byType(VideoProgressBar)), isTrue, reason: 'up never reached the bar');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(
      tester.widget<VideoProgressBar>(find.byType(VideoProgressBar)).scrubbing,
      isTrue,
      reason: 'right on the bar did not walk it',
    );
    await _unmount(tester);
  });

  testWidgets('desk, live TV: with the controls up, the arrow keys walk them rather than turn the volume', (
    tester,
  ) async {
    final container = await _pumpDesk(tester, live: true);
    // The first press is still the mouse's: it turns the volume, and makes
    // the input a pad.
    await _press(tester, LogicalKeyboardKey.arrowUp);
    final volume = container.read(videoPlayerSettingsProvider).volume;
    for (var i = 0; i < 3; i++) {
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(
      container.read(videoPlayerSettingsProvider).volume,
      volume,
      reason: 'up and down kept turning the volume with the controls up',
    );
    await _unmount(tester);
  });
}
