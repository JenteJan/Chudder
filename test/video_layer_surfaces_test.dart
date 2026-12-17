// The minimized surfaces with the picture in the layer under the app: the
// floating window keeps its rounded corners and its controls round a hole,
// and the mini bar's thumbnail is walked by remote as it was. Under a sheet
// both stay, the picture dimmed through them rather than the page.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/flying_video.dart';
import 'package:chudder/screens/video_player/components/minimized_video_surfaces.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/navigation_scaffold/components/video_player_bar_content.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/android_video_surface.dart';
import 'package:chudder/wrappers/players/video_hole.dart';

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

final _shown = ValueNotifier<Size?>(const Size(1920, 1080));

const _screen = Size(1000, 700);

/// What the texture path paints for the picture here: a texture of its own
/// cannot be drawn in a test.
const _textureColour = Color(0xFFCC2200);

/// A player with a film open: its picture in the layer, where every surface
/// gets a hole, or in a texture, as with the layer off.
class _Playing extends MediaControlsWrapper {
  _Playing({required super.ref, required this.layered});

  final bool layered;

  @override
  bool get pictureInLayer => layered;

  @override
  ValueListenable<Size?>? get shownVideoSize => _shown;

  @override
  Widget? videoWidget(
    Key key,
    BoxFit fit, {
    FilterQuality filterQuality = FilterQuality.low,
  }) => layered
      ? VideoHole(key: key, videoSize: _shown, fit: fit)
      : ColoredBox(key: key, color: _textureColour);
}

class _PlayingPlayer extends VideoPlayerNotifier {
  _PlayingPlayer(super.ref, {required bool layered}) {
    state = _Playing(ref: ref, layered: layered);
  }
}

Object? _overrideTarget(Object override) {
  try {
    return (override as dynamic).origin;
  } catch (_) {
    return null;
  }
}

List<Override> _fakes({required bool layered}) => [
  ...playerFakes.where(
    (override) => !identical(_overrideTarget(override), videoPlayerProvider),
  ),
  videoPlayerProvider.overrideWith(
    (ref) => _PlayingPlayer(ref, layered: layered),
  ),
];

void main() {
  setUp(() async {
    AndroidVideoSurface.debugReset();
    VideoHoles.debugReset();
    MinimizedVideoSurfaces.clear();
    // Android 10 or later, mpv with a picture in the layer.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('uk.jentejan.chudder/video_surface'),
          (call) async => true,
        );
    await AndroidVideoSurface.followsMoves();
    AndroidVideoSurface.drawing.value = true;
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('uk.jentejan.chudder/video_surface'),
          null,
        ),
  );

  /// The floating window over a page, a film playing in it, in a screen of
  /// 1000 by 700; the page and the window under [shot]. Returns the window.
  Future<Rect> pumpWindow(WidgetTester tester, {required bool layered, required Key shot}) async {
    tester.view.physicalSize = _screen;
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
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakes(layered: layered),
          sharedPreferencesProvider.overrideWithValue(preferences),
          playBackModel.overrideWith((ref) => playing),
          mediaPlaybackProvider.overrideWith(
            (ref) => MediaPlaybackModel(
              state: VideoPlayerState.minimized,
              playing: true,
              position: const Duration(minutes: 3),
              duration: const Duration(minutes: 22),
            ),
          ),
        ],
        child: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.touch,
            platform: TargetPlatform.android,
            isDesktop: false,
            posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
            controller: {},
            sideBarWidth: 0,
            topBarHeight: 0,
            statusBarHeight: 0,
          ),
          child: MaterialApp(
            theme: FladderTheme.theme(
              FladderTheme.defaultScheme(Brightness.light),
              DynamicSchemeVariant.tonalSpot,
            ),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RepaintBoundary(
              key: shot,
              child: const Scaffold(body: FloatingVideoWindow()),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    return tester.getRect(
      find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(Visibility)).first,
    );
  }

  /// The pixels under [shot], read as RGBA.
  Future<ByteData> pixelsOf(WidgetTester tester, Key shot) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(shot));
    return (await tester.runAsync(() async {
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!;
    }))!;
  }

  int alphaAt(ByteData pixels, Offset point) =>
      pixels.getUint8((point.dy.floor() * _screen.width.round() + point.dx.floor()) * 4 + 3);

  testWidgets(
    'the floating window: a hole cut by its rounded corners, its controls over it as before',
    (tester) async {
      const shot = Key('shot');
      await pumpWindow(tester, layered: true, shot: shot);

      final hole = find.descendant(
        of: find.byType(FloatingVideoWindow),
        matching: find.byType(VideoHole),
      );
      expect(hole, findsOneWidget);
      final window = tester.getRect(hole);
      expect(tester.renderObject<RenderVideoHole>(hole).covered, isFalse);

      final pixels = await pixelsOf(tester, shot);
      expect(
        alphaAt(pixels, window.center),
        0,
        reason: 'the layer shows through the middle',
      );
      for (final corner in [
        window.topLeft,
        window.topRight - const Offset(1, 0),
        window.bottomLeft - const Offset(0, 1),
      ]) {
        expect(
          alphaAt(pixels, corner),
          255,
          reason: 'the page stays over the layer at the corner $corner',
        );
      }

      // A tap on the picture still reaches the window: the hole takes none.
      await tester.tapAt(window.center);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PlayerPlayButton), findsWidgets);
    },
  );

  testWidgets(
    'the floating window with the layer off: the texture painted, a tap brings the controls, a drag moves it',
    (tester) async {
      const shot = Key('shot');
      final window = await pumpWindow(tester, layered: false, shot: shot);
      expect(find.byType(VideoHole), findsNothing);
      expect(VideoHoles.owner, isNull);

      // The texture's own colour, nothing cleared through it.
      final pixels = await pixelsOf(tester, shot);
      final at = ((window.center.dy.floor() * _screen.width.round()) + window.center.dx.floor()) * 4;
      expect(
        [for (var i = 0; i < 4; i++) pixels.getUint8(at + i)],
        [0xCC, 0x22, 0x00, 0xFF],
        reason: 'the picture is painted by the app',
      );

      expect(find.byType(PlayerPlayButton), findsNothing);
      await tester.tapAt(window.center);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(PlayerPlayButton), findsWidgets, reason: 'a tap brings the controls up');

      // Held off the controls, by the window's top edge.
      final grab = window.topCenter + const Offset(0, 4);
      final gesture = await tester.startGesture(grab);
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(-20, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      final moved = tester.getRect(
        find.descendant(of: find.byType(FloatingVideoWindow), matching: find.byType(Visibility)).first,
      );
      expect(moved.left, lessThan(window.left - 50), reason: 'dragged to the left');
      expect(moved.top, lessThan(window.top - 25), reason: 'and up');
    },
  );

  testWidgets(
    'the floating window: full screen shrinks into it and grows out of it with the picture on screen every frame',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('uk.jentejan.chudder/video_surface'),
            (call) async {
              calls.add(call);
              return true;
            },
          );
      // mpv has the surface, as it does for the whole film.
      final mpv = Object();
      await AndroidVideoSurface.attach(
        owner: mpv,
        onCreated: (_, _, _) async {},
        onChanged: (_, _) async {},
        onDestroyed: () async {},
      );
      addTearDown(() => AndroidVideoSurface.detach(mpv));
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
      final PlaybackModel playing = DirectPlaybackModel(
        item: episodes[1],
        media: const Media(url: 'episode'),
        queue: episodes,
      );
      const playerHole = Key('player-hole');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ..._fakes(layered: true),
            sharedPreferencesProvider.overrideWithValue(preferences),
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
              viewSize: ViewSize.tablet,
              layoutMode: LayoutMode.dual,
              inputDevice: InputDevice.touch,
              platform: TargetPlatform.android,
              isDesktop: false,
              posterDefaults: PosterDefaults(size: 350, ratio: 0.55),
              controller: {},
              sideBarWidth: 0,
              topBarHeight: 0,
              statusBarHeight: 0,
            ),
            child: MaterialApp(
              theme: FladderTheme.theme(
                FladderTheme.defaultScheme(Brightness.light),
                DynamicSchemeVariant.tonalSpot,
              ),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              // Above the pages, and there only while minimized with the
              // player closed, as MinimizedPlayerOverlay puts it.
              builder: (context, child) => Stack(
                children: [
                  child!,
                  Consumer(
                    builder: (context, ref, _) {
                      final minimized = ref.watch(
                        mediaPlaybackProvider.select(
                          (value) => value.state == VideoPlayerState.minimized,
                        ),
                      );
                      if (!minimized || ref.watch(isVideoPlayerRouteOpenProvider)) {
                        return const SizedBox.shrink();
                      }
                      return const Material(
                        type: MaterialType.transparency,
                        child: FloatingVideoWindow(),
                      );
                    },
                  ),
                ],
              ),
              home: const Scaffold(body: Text('home')),
            ),
          ),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.text('home')),
      );
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator),
      );

      /// The player, as VideoPlayer lays its picture out.
      VideoPlayerRoute player({VideoSurfaceFrame? from}) => VideoPlayerRoute(
        from: from,
        builder: (_) => ColoredBox(
          color: Colors.black,
          child: FlyingVideo(
            videoSize: const Size(1920, 1080),
            fit: BoxFit.contain,
            padding: EdgeInsets.zero,
            inLayer: true,
            child: VideoHole(
              key: playerHole,
              videoSize: _shown,
              fit: BoxFit.cover,
            ),
          ),
        ),
      );

      /// As VideoPlayer does once its route is up, after the offstage frame.
      void playerUp() {
        container.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
        container
            .read(mediaPlaybackProvider.notifier)
            .update(
              (state) => state.copyWith(state: VideoPlayerState.fullScreen),
            );
      }

      /// After a frame: a hole on screen has the layer and shows it, not
      /// black, and the layer was last sent to where its picture is.
      void expectShown(String when) {
        final owner = VideoHoles.owner;
        expect(owner, isNotNull, reason: 'no picture on screen $when');
        expect(owner!.covered, isFalse, reason: 'black $when');
        final rect = MatrixUtils.transformRect(
          owner.getTransformTo(null),
          owner.pictureRect(),
        );
        final layout = (calls.lastWhere((call) => call.method == 'layout').arguments as List).cast<int>();
        // Edges rounded to whole pixels, as the hole sends them.
        expect(
          layout.take(4),
          [
            rect.left.round(),
            rect.top.round(),
            rect.right.round() - rect.left.round(),
            rect.bottom.round() - rect.top.round(),
          ],
          reason: 'the layer away from the picture $when',
        );
      }

      navigator.push(player());
      await tester.pump();
      playerUp();
      await tester.pumpAndSettle();
      expectShown('full screen');
      // Out of sight until then is right: in the player's offstage first
      // frame there was no picture anywhere yet.
      final afterOpening = calls.length;

      // Minimized as the player's back does it: the window put up in the
      // frame the picture starts shrinking into it.
      container.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
      container
          .read(mediaPlaybackProvider.notifier)
          .update(
            (state) => state.copyWith(state: VideoPlayerState.minimized),
          );
      navigator.pop();
      var frames = 0;
      while (find.byKey(playerHole).evaluate().isNotEmpty) {
        await tester.pump(const Duration(milliseconds: 16));
        expectShown('on frame ${++frames} of the way down');
        expect(frames, lessThan(60));
      }
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expectShown('after landing');
      }
      final windowHole = find.descendant(
        of: find.byType(FloatingVideoWindow),
        matching: find.byType(VideoHole),
      );
      expect(
        VideoHoles.owner,
        same(tester.renderObject<RenderVideoHole>(windowHole)),
      );

      // And back up out of the window, as its expand button does it.
      final from = MinimizedVideoSurfaces.top;
      expect(from, isNotNull);
      final route = player(from: from);
      navigator.push(route);
      await tester.pump();
      expectShown('in the player\'s offstage frame');
      playerUp();
      frames = 0;
      while (!route.animation!.isCompleted || frames < 3) {
        await tester.pump(const Duration(milliseconds: 16));
        expectShown('on frame ${++frames} of the way up');
        expect(frames, lessThan(60));
      }
      expect(
        VideoHoles.owner,
        same(tester.renderObject<RenderVideoHole>(find.byKey(playerHole))),
      );

      expect(
        calls.skip(afterOpening).where((call) => call.method == 'hide'),
        isEmpty,
        reason: 'the layer never went out of sight',
      );
    },
  );

  /// [surface] above a red page, dimmed as MinimizedPlayerOverlay dims it,
  /// and a sheet opened on the page's navigator with a barrier of [barrier].
  /// The page, the sheet and [surface] under [shot]. Returns the layer's
  /// calls from the moment the sheet was asked for.
  Future<List<MethodCall>> pumpUnderSheet(
    WidgetTester tester, {
    required Widget surface,
    required Key shot,
    bool coveredInside = true,
    Color barrier = const Color(0x8A000000),
  }) async {
    tester.view.physicalSize = _screen;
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
    final dim = ModalDim();
    addTearDown(dim.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ..._fakes(layered: true),
          sharedPreferencesProvider.overrideWithValue(preferences),
          playBackModel.overrideWith((ref) => playing),
          mediaPlaybackProvider.overrideWith(
            (ref) => MediaPlaybackModel(
              state: VideoPlayerState.minimized,
              playing: true,
              position: const Duration(minutes: 3),
              duration: const Duration(minutes: 22),
            ),
          ),
          modalDimProvider.overrideWithValue(dim),
        ],
        child: AdaptiveLayout(
          data: const AdaptiveLayoutModel(
            viewSize: ViewSize.tablet,
            layoutMode: LayoutMode.dual,
            inputDevice: InputDevice.touch,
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
            navigatorObservers: [dim.observer()],
            theme: FladderTheme.theme(
              FladderTheme.defaultScheme(Brightness.light),
              DynamicSchemeVariant.tonalSpot,
            ),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            // As in the app: the minimized player in an Overlay of its own
            // above the navigator, out of reach of a sheet's barrier.
            builder: (context, child) => RepaintBoundary(
              key: shot,
              child: Stack(
                children: [
                  child!,
                  Overlay(
                    initialEntries: [
                      OverlayEntry(
                        builder: (_) => ModalDimmed(
                          player: true,
                          coveredInside: coveredInside,
                          child: Material(type: MaterialType.transparency, child: surface),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            home: const ColoredBox(color: Color(0xFFFF0000), child: SizedBox.expand()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('uk.jentejan.chudder/video_surface'),
      (call) async {
        calls.add(call);
        return true;
      },
    );
    // The SyncPlay and cast sheets, the item menu: a sheet with a barrier.
    unawaited(
      showModalBottomSheet<void>(
        context: navigator.currentContext!,
        barrierColor: barrier,
        builder: (context) => const SizedBox(height: 120, child: Text('Sheet')),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(dim.forPlayer, closeTo(barrier.a, 0.01), reason: 'the sheet is all the way up');
    return calls;
  }

  List<int> rgbaAt(ByteData pixels, Offset point) {
    final at = (point.dy.floor() * _screen.width.round() + point.dx.floor()) * 4;
    return [for (var i = 0; i < 4; i++) pixels.getUint8(at + i)];
  }

  group('a sheet over the minimized player', () {
    testWidgets(
      'the floating window stays: the picture dimmed through it, never the page',
      (tester) async {
        const shot = Key('shot');
        final calls = await pumpUnderSheet(tester, surface: const FloatingVideoWindow(), shot: shot);
        final hole = find.descendant(
          of: find.byType(FloatingVideoWindow),
          matching: find.byType(VideoHole),
        );
        expect(hole, findsOneWidget);
        final window = tester.getRect(hole);
        expect(tester.renderObject<RenderVideoHole>(hole).covered, isFalse);

        final pixels = await pixelsOf(tester, shot);
        // Black at the barrier's strength over the layer: the film shows
        // through, as dark as the page under the barrier. Before, the dim was
        // a colour filter round the window, the hole cleared only its copy,
        // and the red page showed where the film was.
        expect(
          rgbaAt(pixels, window.center),
          [0, 0, 0, closeTo(0x8A, 2)],
          reason: 'the picture, dimmed, in the middle of the window',
        );
        expect(
          alphaAt(pixels, window.topLeft),
          255,
          reason: 'past the window\'s round corner the page stays over the layer',
        );
        expect(
          rgbaAt(pixels, const Offset(5, 5)),
          [closeTo(0x75, 2), 0, 0, 255],
          reason: 'the page under the barrier, as dark as the picture',
        );

        expect(VideoHoles.owner, same(tester.renderObject<RenderVideoHole>(hole)));
        expect(
          calls.where((call) => call.method == 'hide' || call.method == 'detach'),
          isEmpty,
          reason: 'the layer stays where the picture is',
        );
      },
    );

    testWidgets(
      'the mini bar\'s thumbnail too',
      (tester) async {
        const shot = Key('shot');
        await pumpUnderSheet(
          tester,
          surface: const Align(alignment: Alignment.bottomCenter, child: FloatingPlayerBar()),
          shot: shot,
        );
        final hole = find.descendant(
          of: find.byType(FloatingPlayerBar),
          matching: find.byType(VideoHole),
        );
        expect(hole, findsOneWidget);
        final thumbnail = tester.getRect(hole);
        expect(tester.renderObject<RenderVideoHole>(hole).covered, isFalse);
        final pixels = await pixelsOf(tester, shot);
        expect(rgbaAt(pixels, thumbnail.center), [0, 0, 0, closeTo(0x8A, 2)]);
      },
    );

    testWidgets(
      'a picture dimmed as a whole goes black rather than see-through',
      (tester) async {
        const shot = Key('shot');
        await pumpUnderSheet(
          tester,
          surface: const FloatingVideoWindow(),
          shot: shot,
          coveredInside: false,
        );
        await tester.pump();
        final hole = find.descendant(
          of: find.byType(FloatingVideoWindow),
          matching: find.byType(VideoHole),
        );
        expect(tester.renderObject<RenderVideoHole>(hole).covered, isTrue);
        final pixels = await pixelsOf(tester, shot);
        expect(rgbaAt(pixels, tester.getRect(hole).center), [0, 0, 0, 255]);
      },
    );
  });

  testWidgets(
    'the mini bar by remote: the same stops with the picture in the layer as in the texture',
    (tester) async {
      Future<Set<String>> walk({required bool layered}) async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final episodes = [for (var e = 1; e <= 3; e++) _episode(e)];
        final PlaybackModel playing = DirectPlaybackModel(
          item: episodes[1],
          media: const Media(url: 'episode'),
          queue: episodes,
        );
        await pumpDpad(
          tester,
          size: const Size(1920, 600),
          overrides: [
            ..._fakes(layered: layered),
            sharedPreferencesProvider.overrideWithValue(preferences),
            playBackModel.overrideWith((ref) => playing),
            mediaPlaybackProvider.overrideWith(
              (ref) => MediaPlaybackModel(
                state: VideoPlayerState.minimized,
                playing: true,
                position: const Duration(minutes: 3),
                duration: const Duration(minutes: 22),
              ),
            ),
          ],
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 105,
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    VideoFloatingPlayerBarContent(
                      key: ValueKey(layered),
                      constraints: constraints,
                      item: episodes[1],
                      itemActions: [
                        ItemActionButton(
                          label: const Text('Favourite'),
                          icon: const Icon(Icons.favorite),
                          action: () {},
                        ),
                        ItemActionButton(
                          label: const Text('Stop'),
                          icon: const Icon(Icons.close),
                          action: () {},
                        ),
                      ],
                      showExpandButton: false,
                      onShowExpandButton: (_) {},
                      openFullScreenPlayer: () {},
                    ),
              ),
            ),
          ),
        );
        expect(find.byType(VideoHole), layered ? findsOneWidget : findsNothing);
        final focus = find
            .descendant(
              of: find.byType(PlayerPlayButton),
              matching: find.byType(Focus),
            )
            .first;
        tester.widget<Focus>(focus).focusNode?.requestFocus();
        await tester.pump();
        final result = await walkDpad(tester);
        result.expectAllReachable(within: find.byType(VideoPlayerBarControls));
        return result.reachedLabels;
      }

      final texture = await walk(layered: false);
      // A new ProviderScope, not the old one with other overrides.
      await tester.pumpWidget(const SizedBox());
      final layer = await walk(layered: true);
      expect(layer, texture);
    },
  );
}
