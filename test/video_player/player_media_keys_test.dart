// The media keys in the full player on Android: a remote's, or the play a
// television sends over HDMI-CEC when it pleases. Play plays and pause pauses,
// neither toggles, and each is taken by the player so it is acted on once and
// never goes on to the media session. A play in the middle of a film once
// closed the player.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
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
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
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

/// The player's notifier, counting the plays and pauses asked of it.
class _CountingPlayer extends VideoPlayerNotifier {
  _CountingPlayer(super.ref);

  static int pauses = 0;
  static int plays = 0;

  @override
  Future<void> userPlay() async {
    plays++;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: true));
  }

  @override
  Future<void> userPause() async {
    pauses++;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: false));
  }
}

/// The full player on a television, pushed over a page as it is in the app.
Future<ProviderContainer> _pumpPlayer(WidgetTester tester, {required bool playing}) async {
  _CountingPlayer.plays = 0;
  _CountingPlayer.pauses = 0;
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  final PlaybackModel model = DirectPlaybackModel(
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
        playBackModel.overrideWith((ref) => model),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.fullScreen,
            playing: playing,
            position: const Duration(minutes: 29),
            duration: const Duration(minutes: 54),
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
          navigatorKey: navigator,
          theme: theme,
          darkTheme: theme,
          themeMode: ThemeMode.dark,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: Text('details')),
        ),
      ),
    ),
  );
  navigator.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => const Scaffold(
        backgroundColor: Colors.black,
        body: PlayerControlsTheme(child: DesktopControls()),
      ),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  return ProviderScope.containerOf(tester.element(find.byType(DesktopControls)), listen: false);
}

Future<void> _done(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

void main() {
  final logged = <String>[];
  setUp(() {
    logged.clear();
    final listening = Logger.root.onRecord.listen((record) {
      if (record.loggerName == 'Playback') logged.add(record.message);
    });
    addTearDown(listening.cancel);
  });

  Future<bool> press(WidgetTester tester, LogicalKeyboardKey key) async {
    final handled = await tester.sendKeyEvent(key);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    return handled;
  }

  testWidgets('play while playing: taken, the film plays on and the player stays', (tester) async {
    final container = await _pumpPlayer(tester, playing: true);

    expect(
      await press(tester, LogicalKeyboardKey.mediaPlay),
      isTrue,
      reason: 'the key went on to Android, and from there to the media session',
    );
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(DesktopControls), findsOneWidget, reason: 'play closed the player');
    expect(container.read(mediaPlaybackProvider).playing, isTrue);
    expect(_CountingPlayer.pauses, 0, reason: 'play toggled the film to a pause');
    expect(_CountingPlayer.plays, 0);
    expect(logged, contains('Media key: play (source: key event) → ignored, already playing'));
    await _done(tester);
  });

  testWidgets('play while paused resumes, once', (tester) async {
    final container = await _pumpPlayer(tester, playing: false);

    expect(await press(tester, LogicalKeyboardKey.mediaPlay), isTrue);
    expect(_CountingPlayer.plays, 1);
    expect(container.read(mediaPlaybackProvider).playing, isTrue);
    expect(find.byType(DesktopControls), findsOneWidget);
    expect(logged, contains('Media key: play (source: key event) → resuming'));
    await _done(tester);
  });

  testWidgets('pause pauses, and a second pause does nothing', (tester) async {
    await _pumpPlayer(tester, playing: true);

    expect(await press(tester, LogicalKeyboardKey.mediaPause), isTrue);
    expect(await press(tester, LogicalKeyboardKey.mediaPause), isTrue);
    expect(_CountingPlayer.pauses, 1);
    expect(_CountingPlayer.plays, 0);
    expect(find.byType(DesktopControls), findsOneWidget);
    await _done(tester);
  });

  testWidgets('play/pause toggles', (tester) async {
    final container = await _pumpPlayer(tester, playing: true);

    expect(await press(tester, LogicalKeyboardKey.mediaPlayPause), isTrue);
    expect(_CountingPlayer.pauses, 1);
    expect(container.read(mediaPlaybackProvider).playing, isFalse);
    expect(find.byType(DesktopControls), findsOneWidget);
    await _done(tester);
  });

  testWidgets('a play held down by a television that never lets go is one play', (tester) async {
    await _pumpPlayer(tester, playing: false);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.mediaPlay);
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.mediaPlay);
    }
    expect(await tester.sendKeyUpEvent(LogicalKeyboardKey.mediaPlay), isTrue, reason: 'the release went on');
    await tester.pump(const Duration(milliseconds: 50));
    expect(_CountingPlayer.plays, 1);
    expect(_CountingPlayer.pauses, 0);
    await _done(tester);
  });
}
