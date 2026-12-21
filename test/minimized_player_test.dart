// The mini bar and the floating window are the full player slimmed down: its
// play button, seek and step glyphs, collapsed volume button and progress
// colours, shedding what does not fit into a ⋯ menu.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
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
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/navigation_scaffold/components/phone_bottom_bars.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/navigation_scaffold/components/video_player_bar_content.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/minimized_segment_skip.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';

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

MediaStreamsModel _withPicture() => MediaStreamsModel(
  versionStreamIndex: 0,
  versionStreams: [
    VersionStreamModel(
      name: 'file',
      index: 0,
      defaultAudioStreamIndex: null,
      defaultSubStreamIndex: null,
      videoStreams: [
        VideoStreamModel(
          name: 'video',
          codec: 'h264',
          isDefault: true,
          isExternal: false,
          index: 0,
          videoDoViTitle: null,
          videoRangeType: null,
          bitRate: null,
          width: 1920,
          height: 1080,
          frameRate: 24,
        ),
      ],
      audioStreams: const [],
      subStreams: const [],
    ),
  ],
);

AdaptiveLayoutModel _layout(Size size, {required ViewSize viewSize, InputDevice input = InputDevice.pointer}) =>
    AdaptiveLayoutModel(
      viewSize: viewSize,
      layoutMode: viewSize == ViewSize.phone ? LayoutMode.single : LayoutMode.dual,
      inputDevice: input,
      platform: TargetPlatform.windows,
      isDesktop: viewSize != ViewSize.phone,
      posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
      controller: const {},
      sideBarWidth: 0,
      topBarHeight: 0,
      statusBarHeight: 0,
    );

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required ViewSize viewSize,
  required Widget child,
  List<Override> overrides = const [],
  MediaSegmentsModel? segments,
  Duration position = const Duration(minutes: 3),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
  final PlaybackModel playing = DirectPlaybackModel(
    item: episodes[1],
    media: const Media(url: 'episode'),
    queue: episodes,
    mediaStreams: _withPicture(),
    mediaSegments: segments,
  );
  final theme = FladderTheme.theme(FladderTheme.defaultScheme(Brightness.dark), DynamicSchemeVariant.tonalSpot);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...playerFakes.where((override) => !identical(_overrideTarget(override), videoPlayerProvider)),
        videoPlayerProvider.overrideWith(_SeekRecorder.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        playBackModel.overrideWith((ref) => playing),
        mediaPlaybackProvider.overrideWith(
          (ref) => MediaPlaybackModel(
            state: VideoPlayerState.minimized,
            playing: true,
            position: position,
            duration: const Duration(minutes: 22),
            buffer: position + const Duration(seconds: 40),
          ),
        ),
        ...overrides,
      ],
      child: AdaptiveLayout(
        data: _layout(size, viewSize: viewSize),
        child: MaterialApp(
          theme: theme,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 200));
}

Widget _bar(double width, double height) => Align(
  alignment: Alignment.bottomCenter,
  child: SizedBox(
    width: width,
    height: height,
    child: LayoutBuilder(
      builder: (context, constraints) => VideoFloatingPlayerBarContent(
        constraints: constraints,
        item: _episode(2),
        itemActions: [
          ItemActionButton(label: const Text('Favourite'), icon: const Icon(Icons.favorite_border), action: () {}),
          ItemActionButton(label: const Text('Stop'), icon: const Icon(Icons.close_rounded), action: () {}),
        ],
        showExpandButton: false,
        onShowExpandButton: (_) {},
        openFullScreenPlayer: () {},
      ),
    ),
  ),
);

/// The Material glyphs the minimized surfaces used to draw play and pause with.
final _materialPlayPause = find.byWidgetPredicate(
  (w) => w is Icon && (w.icon == Icons.play_arrow_rounded || w.icon == Icons.pause_rounded),
);

/// The player, keeping where it was last asked to seek.
class _SeekRecorder extends VideoPlayerNotifier {
  _SeekRecorder(super.ref);

  Duration? lastSeek;

  @override
  Future<void> userSeek(Duration position, {bool scrub = false}) async => lastSeek = position;
}

Object? _overrideTarget(Object override) {
  // ignore: avoid_dynamic_calls
  try { return (override as dynamic).origin; } catch (_) { return null; }
}

Duration? seekedTo(ProviderContainer container) => (container.read(videoPlayerProvider.notifier) as _SeekRecorder).lastSeek;

void main() {
  // The bar's heart reads the item it is handed. Made a favourite, the item
  // playing is a new copy of the same episode - and copies compare by id, so
  // a bar picking the item out of the playback model never heard of it.
  testWidgets('the bar\'s heart fills when what plays is made a favourite', (tester) async {
    await _pump(tester, size: const Size(1800, 900), viewSize: ViewSize.desktop, child: const FloatingPlayerBar());
    bool heartFilled() =>
        tester.widget<VideoFloatingPlayerBarContent>(find.byType(VideoFloatingPlayerBarContent)).item!.userData.isFavourite;
    expect(heartFilled(), isFalse);

    final container = ProviderScope.containerOf(tester.element(find.byType(FloatingPlayerBar)));
    container.read(playBackModel.notifier).update((state) => state?.updateUserData(const UserData(isFavourite: true)));
    await tester.pump();
    expect(heartFilled(), isTrue);
  });

  group('mini bar', () {
    testWidgets('wide: the full player\'s pieces, every control in view', (tester) async {
      await _pump(tester, size: const Size(1800, 900), viewSize: ViewSize.desktop, child: _bar(1800, 95));

      expect(find.byType(PlayerPlayButton), findsOneWidget);
      expect(_materialPlayPause, findsNothing);
      expect(find.byType(MinimizedSeekButton), findsNWidgets(2));
      expect(find.byType(MinimizedStepButton), findsNWidgets(2));
      final volume = tester.widget<VideoVolumeSlider>(find.byType(VideoVolumeSlider));
      expect(volume.collapsed, isTrue);
      expect(find.byType(MinimizedProgressLine), findsOneWidget);
      // Room for everything: nothing to fold away.
      expect(find.byType(MinimizedOverflowButton), findsNothing);
      expect(find.byTooltip('Stop'), findsOneWidget);
    });

    testWidgets('narrow: play stays, the rest is in the ⋯ in shedding order', (tester) async {
      await _pump(tester, size: const Size(360, 800), viewSize: ViewSize.phone, child: _bar(360, 75));

      expect(find.byType(PlayerPlayButton), findsOneWidget);
      expect(find.byType(MinimizedOverflowButton), findsOneWidget);
      // Previous/next go before -10/+30, the time before everything.
      expect(find.byType(MinimizedStepButton), findsNothing);
      expect(find.textContaining(' / '), findsNothing);

      await tester.tap(find.byType(MinimizedOverflowButton));
      await tester.pumpAndSettle();
      for (final entry in ['Previous Video', 'Next Video', 'Volume', 'Favourite', 'SyncPlay']) {
        expect(find.text(entry), findsOneWidget, reason: entry);
      }
    });

    testWidgets('skip intro in the full player\'s style, and it is never shed', (tester) async {
      await _pump(
        tester,
        size: const Size(360, 800),
        viewSize: ViewSize.phone,
        child: _bar(360, 75),
        position: const Duration(seconds: 5),
        segments: MediaSegmentsModel(
          segments: [
            MediaSegment(type: MediaSegmentType.intro, start: Duration.zero, end: const Duration(seconds: 60)),
          ],
        ),
      );
      expect(find.byType(MinimizedSkipButton), findsOneWidget);
      expect(tester.widget<MinimizedSkipButton>(find.byType(MinimizedSkipButton)).compact, isTrue);
      expect(find.byType(PlayerPlayButton), findsOneWidget);
    });

    testWidgets('inside an intro the skip button builds once a second, not every tick', (tester) async {
      await _pump(
        tester,
        size: const Size(360, 800),
        viewSize: ViewSize.phone,
        child: _bar(360, 75),
        position: const Duration(seconds: 5),
        segments: MediaSegmentsModel(
          segments: [
            MediaSegment(type: MediaSegmentType.intro, start: Duration.zero, end: const Duration(seconds: 60)),
          ],
        ),
      );
      final container = ProviderScope.containerOf(tester.element(find.byType(MinimizedSkipButton)));
      var builds = 0;
      final element = tester.element(find.byType(MinimizedSegmentSkip));
      // Ten ticks of a quarter second: two and a half seconds of the intro.
      for (var tick = 1; tick <= 10; tick++) {
        container
            .read(mediaPlaybackProvider.notifier)
            .update((state) => state.copyWith(position: Duration(milliseconds: 5000 + tick * 250)));
        final before = (element as StatefulElement).dirty;
        await tester.pump();
        if (before) builds++;
      }
      expect(builds, lessThanOrEqualTo(3), reason: 'rebuilt $builds times in two and a half seconds');
    });

    testWidgets('every width lays out without overflowing', (tester) async {
      for (final width in [320.0, 420.0, 560.0, 720.0, 900.0, 1200.0]) {
        await _pump(
          tester,
          size: Size(width, 800),
          viewSize: width < 600 ? ViewSize.phone : ViewSize.desktop,
          child: _bar(width, width < 600 ? 75 : 95),
        );
        expect(tester.takeException(), isNull, reason: '$width');
        expect(find.byType(PlayerPlayButton), findsOneWidget, reason: '$width');
      }
    });
  });

  group('floating window', () {
    Future<void> hover(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      // Over the window itself, not just the full-screen stack it sits in.
      final window = find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(MouseRegion));
      await mouse.moveTo(tester.getCenter(window.first));
      await tester.pump(const Duration(milliseconds: 200));
    }

    testWidgets('a large window: the full player\'s three bands', (tester) async {
      await _pump(tester, size: const Size(1800, 1000), viewSize: ViewSize.desktop, child: const FloatingVideoWindow());
      await hover(tester);

      expect(find.byType(PlayerPlayButton), findsOneWidget);
      expect(_materialPlayPause, findsNothing);
      expect(find.byType(MinimizedSeekButton), findsNWidgets(2));
      // Going through a series is the full player's: no previous or next.
      expect(find.byType(MinimizedStepButton), findsNothing);
      expect(tester.widget<VideoVolumeSlider>(find.byType(VideoVolumeSlider)).collapsed, isTrue);
      expect(find.byTooltip('Expand player'), findsOneWidget);
      expect(find.byTooltip('Dock to the bottom bar'), findsOneWidget);
      expect(find.byTooltip('Stop'), findsOneWidget);
      expect(find.byType(MinimizedOverflowButton), findsNothing);
      final line = tester.widget<MinimizedProgressLine>(find.byType(MinimizedProgressLine));
      expect(line.knob, isTrue, reason: 'the knob shows with the controls up');
    });

    testWidgets('the smallest window keeps the one layout', (tester) async {
      await _pump(
        tester,
        size: const Size(360, 800),
        viewSize: ViewSize.phone,
        child: const FloatingVideoWindow(),
        overrides: [floatingVideoWindowScaleProvider.overrideWith((ref) => 0.6)],
      );
      await hover(tester);

      expect(find.byType(PlayerPlayButton), findsOneWidget);
      expect(find.byTooltip('Expand player'), findsOneWidget);
      expect(find.byTooltip('Dock to the bottom bar'), findsOneWidget);
      expect(find.byTooltip('Stop'), findsOneWidget);

      // The one layout, at the smallest size too: minimize top left, the ⋯
      // just left of close top right, play in the middle, full screen
      // bottom right - never the old single row.
      final window = tester.getRect(
        find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(Material)).first,
      );
      final dock = tester.getRect(find.byTooltip('Dock to the bottom bar'));
      final stop = tester.getRect(find.byTooltip('Stop'));
      final play = tester.getRect(find.byType(PlayerPlayButton));
      final expand = tester.getRect(find.byTooltip('Expand player'));
      expect(dock.center.dx, lessThan(window.center.dx));
      expect(dock.center.dy, lessThan(play.top));
      expect(stop.center.dx, greaterThan(window.center.dx));
      expect(stop.center.dy, closeTo(dock.center.dy, 1));
      // A ⋯, when something is folded into it, sits just left of stop.
      final moreFinder = find.byType(MinimizedOverflowButton);
      if (moreFinder.evaluate().isNotEmpty) {
        final more = tester.getRect(moreFinder);
        expect(more.right, closeTo(stop.left, 1));
        expect(more.center.dy, closeTo(stop.center.dy, 1));
      }
      expect(play.center.dx, closeTo(window.center.dx, 2));
      // Full screen in the bottom right: in the lower half and clear of
      // play, which may dip into the rows' empty middles at this size.
      expect(expand.center.dy, greaterThan(window.center.dy));
      expect(expand.overlaps(play), isFalse);
      expect(expand.top, greaterThanOrEqualTo(stop.bottom), reason: 'the bottom row is under the top one');
      expect(expand.right, greaterThan(window.right - 60));

      // No previous or next, as a button or in the ⋯: the full player's.
      expect(find.byType(MinimizedStepButton), findsNothing);
      if (moreFinder.evaluate().isNotEmpty) {
        await tester.tap(moreFinder);
        await tester.pumpAndSettle();
        expect(find.text('Previous Video'), findsNothing);
        expect(find.text('Next Video'), findsNothing);
      }
    });
  });

  group('floating window, what it leaves to the full player', () {
    Future<void> showControls(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      final window = find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(MouseRegion));
      await mouse.moveTo(tester.getCenter(window.first));
      await tester.pump(const Duration(milliseconds: 200));
    }

    // Whether shown or folded into the ⋯: neither is there.
    Future<void> expectNoSyncPlayOrCast(WidgetTester tester) async {
      expect(find.byType(SyncPlayButton), findsNothing);
      expect(find.byType(CastButton), findsNothing);
      final overflow = find.byType(MinimizedOverflowButton);
      if (overflow.evaluate().isEmpty) return;
      await tester.tap(overflow);
      await tester.pumpAndSettle();
      expect(find.text('SyncPlay'), findsNothing);
      expect(find.textContaining('Cast'), findsNothing);
    }

    testWidgets('a desk: the skips stay, SyncPlay and cast are gone', (tester) async {
      await _pump(tester, size: const Size(1800, 1000), viewSize: ViewSize.desktop, child: const FloatingVideoWindow());
      await showControls(tester);
      expect(find.byType(MinimizedSeekButton), findsNWidgets(2));
      await expectNoSyncPlayOrCast(tester);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('a phone at ${scale}x: play without the skips, no SyncPlay or cast', (tester) async {
        await _pump(
          tester,
          size: const Size(400, 860),
          viewSize: ViewSize.phone,
          child: const FloatingVideoWindow(),
          overrides: [floatingVideoWindowScaleProvider.overrideWith((ref) => scale)],
        );
        await showControls(tester);
        expect(find.byType(PlayerPlayButton), findsOneWidget);
        expect(find.byType(MinimizedSeekButton), findsNothing);
        await expectNoSyncPlayOrCast(tester);
        // Not folded into the ⋯ either: they are gone on a phone.
        expect(find.text('Seek Forward'), findsNothing);
      });
    }

    testWidgets('the line runs the full width, and a click or a drag on it seeks', (tester) async {
      await _pump(tester, size: const Size(1800, 1000), viewSize: ViewSize.desktop, child: const FloatingVideoWindow());
      await showControls(tester);
      final line = tester.getRect(find.byType(MinimizedProgressLine));
      final picture = tester.getRect(
        find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(Material)).first,
      );
      expect(line.left, closeTo(picture.left, 0.5));
      expect(line.right, closeTo(picture.right, 0.5));
      expect(line.bottom, closeTo(picture.bottom, 0.5));

      final container = ProviderScope.containerOf(tester.element(find.byType(FloatingVideoWindow)));
      final duration = container.read(mediaPlaybackProvider).duration;
      final y = line.center.dy;
      await tester.tapAt(Offset(line.left + line.width * 0.25, y));
      await tester.pump();
      expect(seekedTo(container)?.inSeconds, closeTo((duration * 0.25).inSeconds, 2));

      final before = tester.getRect(find.byType(FloatingVideoWindow).first);
      await tester.dragFrom(Offset(line.left + line.width * 0.25, y), Offset(line.width * 0.5, 0));
      await tester.pump();
      expect(seekedTo(container)?.inSeconds, closeTo((duration * 0.75).inSeconds, 2));
      expect(tester.getRect(find.byType(FloatingVideoWindow).first), before, reason: 'the drag scrubs, the window stays');
    });

    testWidgets('the bottom row ends in the right corner', (tester) async {
      await _pump(tester, size: const Size(1800, 1000), viewSize: ViewSize.desktop, child: const FloatingVideoWindow());
      await showControls(tester);
      final picture = tester.getRect(
        find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(Material)).first,
      );
      final expand = tester.getRect(find.byTooltip('Expand player'));
      final stop = tester.getRect(find.byTooltip('Stop'));
      // Full screen as far right as stop is, above it.
      expect(expand.right, closeTo(stop.right, 1));
      expect(picture.right - expand.right, lessThan(20));
    });
  });

  group('floating window place', () {
    Rect picture(WidgetTester tester) =>
        tester.getRect(find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(Material)).first);

    testWidgets('starts in the bottom-right corner', (tester) async {
      await _pump(tester, size: const Size(1800, 1000), viewSize: ViewSize.desktop, child: const FloatingVideoWindow());
      final rect = picture(tester);
      expect(rect.right, closeTo(1800 - 12, 0.5));
      expect(rect.bottom, closeTo(1000 - 12, 0.5));
    });

    testWidgets('on a phone it starts above the bottom bar', (tester) async {
      await _pump(tester, size: const Size(400, 860), viewSize: ViewSize.phone, child: const FloatingVideoWindow());
      final rect = picture(tester);
      expect(rect.right, closeTo(400 - 12, 0.5));
      expect(rect.bottom, closeTo(860 - 12 - phoneBarHeight, 0.5));
    });

    testWidgets('never over the side bar', (tester) async {
      await _pump(
        tester,
        size: const Size(1800, 1000),
        viewSize: ViewSize.desktop,
        child: const FloatingVideoWindow(sideBarWidth: 220),
        overrides: [
          floatingVideoWindowAnchorProvider.overrideWith(
            (ref) => const FloatingWindowAnchor(corner: Alignment.topLeft),
          ),
        ],
      );
      expect(picture(tester).left, closeTo(220 + 12, 0.5));

      // Dragged at it, it bounces back off it.
      await tester.dragFrom(picture(tester).center, const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(picture(tester).left, greaterThanOrEqualTo(220 + 12 - 0.5));
    });

    testWidgets('a drop anchors it to the nearest corner, which a resize carries along', (tester) async {
      await _pump(tester, size: const Size(1800, 1000), viewSize: ViewSize.desktop, child: const FloatingVideoWindow());
      final start = picture(tester);
      // Up and to the left, still on the right half: top right, 100 in.
      await tester.timedDragFrom(start.center, Offset(-100, -(start.top - 12)), const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(FloatingVideoWindow)));
      final anchor = container.read(floatingVideoWindowAnchorProvider);
      final dropped = picture(tester);
      expect(anchor.corner, Alignment.topRight);
      expect(anchor.inset.dx, closeTo(1800 - 12 - dropped.right, 0.5));
      expect(anchor.inset.dx, greaterThan(50));

      // The app window narrows and shortens: the window keeps its place
      // from the top-right corner instead of staying put in pixels.
      tester.view.physicalSize = const Size(1300, 800);
      await tester.pumpAndSettle(const Duration(seconds: 1));
      final after = picture(tester);
      expect(1300 - after.right, closeTo(1800 - dropped.right, 2));
      expect(after.top, closeTo(dropped.top, 2));
      expect(after.right, lessThanOrEqualTo(1300 - 12 + 0.5));
    });

    test('nearest picks the closer side on each axis', () {
      const bounds = Rect.fromLTRB(10, 10, 410, 310);
      final a = FloatingWindowAnchor.nearest(const Offset(30, 290), bounds);
      expect(a.corner, Alignment.bottomLeft);
      expect(a.inset, const Offset(20, 20));
      expect(a.resolve(bounds), const Offset(30, 290));
      // A smaller area keeps the same distance to that corner.
      expect(a.resolve(const Rect.fromLTRB(10, 10, 210, 110)), const Offset(30, 90));
      // An inset bigger than the area is held inside it.
      expect(a.resolve(const Rect.fromLTRB(10, 10, 15, 15)), const Offset(15, 10));
    });
  });

  test('shedControls keeps the row order and drops pairs together', () {
    final controls = [
      const ShedControl(width: 40, priority: 5, group: #seek, child: Text('back')),
      const ShedControl(width: 50, priority: 0, child: Text('play')),
      const ShedControl(width: 40, priority: 5, group: #seek, child: Text('forward')),
      ShedControl(
        width: 60,
        priority: 9,
        child: const Text('volume'),
        menuEntry: ItemActionButton(label: const Text('v')),
      ),
    ];
    String names(List<Widget> kept) => kept.map((w) => (w as Text).data).join(',');

    expect(names(shedControls(controls, 400).kept), 'back,play,forward,volume');
    final tight = shedControls(controls, 175, overflowWidth: 40);
    expect(names(tight.kept), 'back,play,forward');
    expect(tight.menu, hasLength(1));
    // Not room for both of the pair: neither stays.
    expect(names(shedControls(controls, 120, overflowWidth: 40).kept), 'play');
  });

  // One loading for every play button (playbackLoadingProvider): the bar and
  // the floating window show the same wait the full player does.
  group('loading', () {
    Finder spinnerInPlay() => find.descendant(of: find.byType(PlayerPlayButton), matching: find.byType(LookSpinner));

    testWidgets('mini bar: a stall that lasts turns play and the line to loading, a blip does not', (tester) async {
      await _pump(tester, size: const Size(1800, 900), viewSize: ViewSize.desktop, child: _bar(1800, 95));
      final container = ProviderScope.containerOf(tester.element(find.byType(PlayerPlayButton)));
      bool lineLoading() => tester.widget<MinimizedProgressLine>(find.byType(MinimizedProgressLine)).buffering;
      expect(spinnerInPlay(), findsNothing);

      container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: true));
      await tester.pump(PlaybackLoading.stallHoldOff ~/ 2);
      expect(spinnerInPlay(), findsNothing, reason: 'a blip flashed the spinner');
      expect(lineLoading(), isFalse, reason: 'a blip flashed the line');
      await tester.pump(PlaybackLoading.stallHoldOff);
      expect(spinnerInPlay(), findsOneWidget, reason: 'a stall that lasted did not show on play');
      expect(lineLoading(), isTrue, reason: 'the line did not show the same wait');

      container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(buffering: false));
      await tester.pump();
      expect(spinnerInPlay(), findsNothing);
      expect(lineLoading(), isFalse);
    });

    testWidgets('floating window: the next episode being set up shows loading, not play', (tester) async {
      await _pump(tester, size: const Size(1800, 1000), viewSize: ViewSize.desktop, child: const FloatingVideoWindow());
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      final window = find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(MouseRegion));
      await mouse.moveTo(tester.getCenter(window.first));
      await tester.pump(const Duration(milliseconds: 200));
      final container = ProviderScope.containerOf(tester.element(find.byType(FloatingVideoWindow)));
      expect(spinnerInPlay(), findsNothing);

      // Paused while the next is asked for, as loadNewVideo does.
      container
          .read(mediaPlaybackProvider.notifier)
          .update((state) => state.copyWith(playing: false, buffering: true, preparing: true));
      await tester.pump();
      expect(spinnerInPlay(), findsOneWidget, reason: 'setting up the next showed play');
      expect(tester.widget<MinimizedProgressLine>(find.byType(MinimizedProgressLine)).buffering, isTrue);

      // Handed to the opening: still the one wait.
      container
          .read(mediaPlaybackProvider.notifier)
          .update((state) => state.copyWith(preparing: false, awaitingFirstFrame: true));
      await tester.pump();
      expect(spinnerInPlay(), findsOneWidget);

      container
          .read(mediaPlaybackProvider.notifier)
          .update((state) => state.copyWith(awaitingFirstFrame: false, buffering: false, playing: true));
      await tester.pump();
      expect(spinnerInPlay(), findsNothing);
    });
  });
}
