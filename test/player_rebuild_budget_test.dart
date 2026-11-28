// What the full player builds while a film plays: with the controls away,
// nothing of them is left in the tree and nothing ticks; with them up, a
// position tick rebuilds the bar and its clock and nothing else; and a panel
// opened over the picture leaves nothing behind once it is closed.

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';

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
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:chudder/screens/video_player/components/video_progress_bar.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/navigation_scaffold/components/video_player_bar_content.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/progress_floating_button.dart';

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

/// The controls over a stand-in picture, inside the next-up wrapper as the
/// player has them, ten minutes into a 47 minute episode with two more after.
Future<ProviderContainer> _pumpPlayer(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  final PlaybackModel playing = DirectPlaybackModel(
    item: episodes[0],
    media: const Media(url: 'episode'),
    queue: episodes,
  );
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(preferences),
        pipStateProvider.overrideWith((ref) => Stream.value(false)),
        playBackModel.overrideWith((ref) => playing),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.fullScreen,
            playing: true,
            position: const Duration(minutes: 10),
            duration: const Duration(minutes: 47),
            buffer: const Duration(minutes: 12),
          ),
        ),
      ],
      child: AdaptiveLayout(
        data: const AdaptiveLayoutModel(
          viewSize: ViewSize.desktop,
          layoutMode: LayoutMode.dual,
          inputDevice: InputDevice.pointer,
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
            body: VideoPlayerNextWrapper(
              video: ColoredBox(color: Colors.black, child: SizedBox.expand()),
              controls: PlayerControlsTheme(child: DesktopControls()),
            ),
          ),
        ),
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
  return ProviderScope.containerOf(tester.element(find.byType(DesktopControls)), listen: false);
}

/// Moves the position on as a playing film does, four times a second.
Future<void> _play(WidgetTester tester, ProviderContainer container, Duration length) async {
  final ticks = length.inMilliseconds ~/ 250;
  for (var i = 0; i < ticks; i++) {
    container
        .read(mediaPlaybackProvider.notifier)
        .update((state) => state.copyWith(position: state.position + const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Riverpod's own scope, which rebuilds as the container passes a change on:
/// that is the framework delivering the tick, not the player building.
bool _isScope(Element element) => element.widget.runtimeType.toString().contains('UncontrolledProviderScope');

/// Every element rebuilt while [body] runs, Riverpod's scope aside.
Future<List<Element>> _rebuilt(Future<void> Function() body) async {
  final rebuilt = <Element>[];
  final previous = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, builtOnce) {
    if (!_isScope(element)) rebuilt.add(element);
  };
  try {
    await body();
  } finally {
    debugOnRebuildDirtyWidget = previous;
  }
  return rebuilt;
}

/// Takes the player down and lets what is left of its timers run out.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

final _controls = find.byWidgetPredicate(
  (widget) =>
      widget is PlayerIconButton ||
      widget is PlayerValueButton ||
      widget is PlayerPlayButton ||
      widget is VideoProgressBar,
);

/// A minimized surface - the bar or the floating window - over a page, the
/// film playing three minutes into 22.
Future<ProviderContainer> _pumpMinimized(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  final List<Override> overrides = [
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
        buffer: const Duration(minutes: 4),
      ),
    ),
  ];
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: AdaptiveLayout(
        data: const AdaptiveLayoutModel(
          viewSize: ViewSize.desktop,
          layoutMode: LayoutMode.dual,
          inputDevice: InputDevice.pointer,
          platform: TargetPlatform.windows,
          isDesktop: true,
          posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
          controller: {},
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
  return ProviderScope.containerOf(tester.element(find.byType(Scaffold)), listen: false);
}

Map<String, int> _countByType(List<Element> elements) {
  final counts = <String, int>{};
  for (final element in elements) {
    final name = element.widget.runtimeType.toString();
    counts[name] = (counts[name] ?? 0) + 1;
  }
  return counts;
}

void main() {
  testWidgets('controls away: none of them in the tree, nothing rebuilt or ticking as it plays', (tester) async {
    final container = await _pumpPlayer(tester);
    expect(_controls, findsWidgets, reason: 'the controls open up');

    // Playing, untouched: they time out after four seconds and fade.
    await _play(tester, container, const Duration(seconds: 5));
    expect(_controls, findsNothing, reason: 'faded-out controls were left in the tree');
    expect(find.byType(NextUpCard), findsNothing, reason: 'the next-up card was built ten minutes in');
    expect(find.byType(ProgressFloatingButton), findsNothing);

    final rebuilt = await _rebuilt(() => _play(tester, container, const Duration(seconds: 20)));
    final types = {for (final element in rebuilt) element.widget.runtimeType};
    expect(types, isEmpty, reason: 'twenty seconds of playback with the controls away rebuilt $types');
    expect(tester.binding.transientCallbackCount, 0, reason: 'something still animates with the controls away');
    await _unmount(tester);
  });

  testWidgets('controls up: a position tick rebuilds the bar and its clock, on their own layer, nothing else', (
    tester,
  ) async {
    final container = await _pumpPlayer(tester);
    final controls = tester.element(find.byType(DesktopControls));
    final rebuilt = await _rebuilt(() => _play(tester, container, const Duration(seconds: 3)));
    expect(rebuilt, isNotEmpty, reason: 'the bar did not follow the position');
    expect(find.byType(VideoProgressBar), findsOneWidget);

    // Each one rebuilt sits under a RepaintBoundary that is itself inside
    // the controls: the bar's own layer, which the tick repaints alone.
    for (final element in rebuilt) {
      var onItsOwnLayer = false;
      element.visitAncestorElements((ancestor) {
        if (ancestor.widget is RepaintBoundary) {
          var inControls = false;
          ancestor.visitAncestorElements((above) {
            if (above == controls) inControls = true;
            return !inControls;
          });
          onItsOwnLayer = inControls;
          return false;
        }
        return ancestor != controls;
      });
      expect(
        onItsOwnLayer,
        isTrue,
        reason: '${element.widget.runtimeType} rebuilt with the clock outside the bar\'s own layer',
      );
    }
    // And the bar's layer is its own: a boundary, so the buttons beside it
    // are not repainted with it.
    final bar = tester.renderObject(find.byType(VideoProgressBar));
    RenderObject? above = bar.parent;
    while (above != null && !above.isRepaintBoundary) {
      above = above.parent;
    }
    expect(above, isNotNull);
    RenderObject? fromPlay = tester.renderObject(find.byType(PlayerPlayButton).first);
    while (fromPlay != null && fromPlay != above) {
      fromPlay = fromPlay.parent;
    }
    expect(fromPlay, isNull, reason: 'play shares the bar\'s layer, and repaints with every tick');
    await _unmount(tester);
  });

  testWidgets('a panel opened over the picture and closed leaves nothing of it behind', (tester) async {
    await _pumpPlayer(tester);
    final label = tester.element(find.byType(DesktopControls)).localized.episode(2);
    await tester.tap(find.byTooltip(label));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PlayerSidePanel), findsOneWidget, reason: 'the episodes panel did not open');

    // The barrier closes it.
    await tester.tapAt(const Offset(40, 450));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PlayerSidePanel), findsNothing, reason: 'the closed panel is still in the tree');
    await _unmount(tester);
  });

  testWidgets('the seek preview is built while it shows, and gone once it has faded', (tester) async {
    await _pumpPlayer(tester);
    final card = find.byWidgetPredicate((widget) => widget is ConstrainedBox && widget.constraints.maxHeight == 350);
    expect(card, findsNothing, reason: 'the preview was built before anyone pointed at the bar');

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(find.byType(VideoProgressBar)));
    await mouse.moveBy(const Offset(10, 0));
    await tester.pump(const Duration(milliseconds: 50));
    expect(card, findsOneWidget, reason: 'hovering the bar shows the preview');

    await mouse.moveTo(const Offset(800, 300));
    // The frame the fade starts on, the fade, and the frame after it.
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 16));
    expect(card, findsNothing, reason: 'the faded-out preview is still in the tree');
    await _unmount(tester);
  });

  testWidgets('the mini bar: the line and the clock follow the film, the clock by the second, nothing else', (
    tester,
  ) async {
    final container = await _pumpMinimized(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          width: 1200,
          height: 72,
          child: LayoutBuilder(
            builder: (context, constraints) => VideoFloatingPlayerBarContent(
              constraints: constraints,
              item: _episode(2),
              itemActions: [
                ItemActionButton(label: const Text('Stop'), icon: const Icon(Icons.close_rounded), action: () {}),
              ],
              showExpandButton: false,
              onShowExpandButton: (_) {},
              openFullScreenPlayer: () {},
            ),
          ),
        ),
      ),
    );
    final rebuilt = await _rebuilt(() => _play(tester, container, const Duration(seconds: 10)));
    final counts = _countByType(rebuilt);
    expect(
      counts.keys.where((type) => type.contains('Button') || type == 'VideoFloatingPlayerBarContent'),
      isEmpty,
      reason: "the bar's buttons rebuilt with the clock: $counts",
    );
    // Forty ticks in ten seconds; the clock shows whole seconds.
    final clock = rebuilt.where((element) => element.widget is Text && (element.widget as Text).data!.contains(' / '));
    expect(clock.length, lessThanOrEqualTo(11), reason: 'the clock rebuilt for ticks it cannot show');
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.binding.transientCallbackCount, 0, reason: 'something animates on an idle bar');
    await _unmount(tester);
  });

  testWidgets('the floating window at rest: its controls out of the tree, only the progress line ticking', (
    tester,
  ) async {
    final container = await _pumpMinimized(tester, const FloatingVideoWindow());
    final controls = find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_FloatingVideoWindowControls',
    );
    expect(controls, findsNothing, reason: 'no pointer over the window, and its controls are built');
    final rebuilt = await _rebuilt(() => _play(tester, container, const Duration(seconds: 10)));
    final counts = _countByType(rebuilt);
    expect(
      counts.keys.toSet().difference({'_FloatingVideoWindowProgress', 'MinimizedProgressLine'}),
      isEmpty,
      reason: 'more than the progress line rebuilt with the clock: $counts',
    );
    expect(tester.binding.transientCallbackCount, 0, reason: 'something animates on the idle window');
    await _unmount(tester);
  });
}
