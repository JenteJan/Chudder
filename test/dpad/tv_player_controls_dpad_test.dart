// The Live TV player on a remote: its controls leave the tree once they have
// faded out, and nothing a remote sent brought them back - the guide, stop
// and the options were out of reach for the rest of the channel.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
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
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/tv_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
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

/// The Live TV player on a television, a remote in hand.
Future<void> _pumpTvPlayer(WidgetTester tester, {List<Override> player = const []}) async {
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
        ...(player.isEmpty ? playerFakes : [userProvider.overrideWith(AdminUser.new), ...player]),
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
          home: Scaffold(
            backgroundColor: Colors.black,
            body: PlayerControlsTheme(child: TvPlayerControls(showGuide: (_) {})),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// The player, counting the plays and pauses asked of it.
class _TogglingPlayer extends VideoPlayerNotifier {
  _TogglingPlayer(super.ref);

  static int toggles = 0;

  @override
  Future<void> userPlayOrPause() async {
    toggles++;
    ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(playing: !state.playing));
  }
}

void main() {
  testWidgets('faded out, the first arrow brings the controls back - the guide, stop and options with them', (
    tester,
  ) async {
    await _pumpTvPlayer(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 400));
    final shown = find.byType(Tooltip).evaluate().length;
    expect(shown, greaterThan(0), reason: 'the controls are up to begin with');

    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.byType(Tooltip), findsNothing, reason: 'faded out, and out of the tree');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Tooltip).evaluate().length, shown, reason: 'back, every control');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  // The one loading (playbackLoadingProvider) on the television's controls:
  // a stall that lasts turns play to a spinner, and OK on it still plays or
  // pauses.
  testWidgets('a lasting stall: play is a spinner, and OK on it still toggles', (tester) async {
    _TogglingPlayer.toggles = 0;
    await _pumpTvPlayer(tester, player: [videoPlayerProvider.overrideWith(_TogglingPlayer.new)]);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 400));
    final play = find.byType(PlayerPlayButton);
    final spinner = find.descendant(of: play, matching: find.byType(LookSpinner));
    expect(play, findsOneWidget);
    expect(spinner, findsNothing);

    final container = ProviderScope.containerOf(tester.element(find.byType(TvPlayerControls)));
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: true));
    await tester.pump(PlaybackLoading.stallHoldOff + const Duration(milliseconds: 50));
    expect(spinner, findsOneWidget, reason: 'a lasting stall did not show on play');

    // The selection on play: the button's own node, the nearest above its glyph.
    Focus.of(tester.element(spinner)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 50));
    expect(_TogglingPlayer.toggles, 1, reason: 'OK on the loading play did nothing');

    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: false));
    await tester.pump();
    expect(spinner, findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });
}
