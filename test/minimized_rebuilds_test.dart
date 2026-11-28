// What the minimized surfaces rebuild while playback runs and the window
// moves: the queue panel nothing on a position tick, the floating window's
// controls nothing while it is dragged (only its place changes).

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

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
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/video_player_queue.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';

import 'dpad/dpad_fakes.dart';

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

/// Counts the builds of widgets whose type is called [typeName] while
/// [body] runs.
Future<int> _countBuilds(String typeName, Future<void> Function() body) async {
  var builds = 0;
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, builtOnce) {
    if (element.widget.runtimeType.toString() == typeName) builds++;
  };
  try {
    await body();
  } finally {
    debugOnRebuildDirtyWidget = previous;
  }
  return builds;
}

void main() {
  late SharedPreferences preferences;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  final episodes = [for (var e = 1; e <= 4; e++) _episode(e)];
  List<Override> overrides() => [
    ...playerFakes,
    sharedPreferencesProvider.overrideWithValue(preferences),
    playBackModel.overrideWith(
      (ref) => DirectPlaybackModel(
        item: episodes.first,
        media: const Media(url: 'episode'),
        queue: episodes,
        playbackQueue: PlaybackQueueState.fromQueue(episodes, initialItemId: episodes.first.id),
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

  Future<ProviderContainer> pump(WidgetTester tester, Widget child, {InputDevice input = InputDevice.pointer}) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: AdaptiveLayout(
          data: AdaptiveLayoutModel(
            viewSize: ViewSize.desktop,
            layoutMode: LayoutMode.dual,
            inputDevice: input,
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
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: child),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    return ProviderScope.containerOf(tester.element(find.byType(Scaffold)));
  }

  testWidgets('the queue panel does not rebuild on a position tick', (tester) async {
    final container = await pump(tester, VideoPlayerQueue(items: episodes, currentItem: episodes.first));
    final builds = await _countBuilds('VideoPlayerQueue', () async {
      for (var i = 1; i <= 30; i++) {
        container
            .read(mediaPlaybackProvider.notifier)
            .update((state) => state.copyWith(position: Duration(minutes: 3, milliseconds: 500 * i)));
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
    expect(builds, 0);
  });

  testWidgets("dragging the floating window does not rebuild its controls", (tester) async {
    await pump(tester, const FloatingVideoWindow());
    final window = find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(MouseRegion)).first;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    // The controls up, as they are under the pointer that drags.
    final grab = tester.getTopLeft(window) + const Offset(60, 120);
    await mouse.moveTo(grab);
    await tester.pump(const Duration(milliseconds: 200));

    final drag = await tester.startGesture(grab, kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await tester.pump(const Duration(milliseconds: 16));
    final builds = await _countBuilds('_FloatingVideoWindowControls', () async {
      for (var i = 1; i <= 30; i++) {
        await drag.moveBy(const Offset(-6, -3));
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
    await drag.up();
    await tester.pump(const Duration(seconds: 1));
    expect(builds, 0, reason: 'the window moved; nothing on it changed');
    expect(tester.getTopLeft(window).dx, lessThan(grab.dx - 60 - 100), reason: 'the drag did move the window');
  });
}
