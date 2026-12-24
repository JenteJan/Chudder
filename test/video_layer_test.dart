// The picture in its own layer under the app: when it is used, how mpv is put
// on its surface once and never again as the picture moves, the holes that
// show it wherever it is and which of them the layer goes to, and where the
// setting is offered.

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/screens/video_player/components/flying_video.dart';
import 'package:chudder/screens/video_player/components/minimized_video_surfaces.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/wrappers/players/video_surface.dart';
import 'package:chudder/wrappers/players/mpv_layer_output.dart';
import 'package:chudder/wrappers/players/video_hole.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';

import 'dpad/dpad_fakes.dart';
import 'dpad/dpad_walk.dart';

const _channel = MethodChannel('uk.jentejan.chudder/video_surface');

/// The Android side of the layer: every call answered, and kept.
List<MethodCall> _fakeSurfaceHost(WidgetTester tester, {bool enabled = false, bool followsMoves = true}) {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
    calls.add(call);
    return switch (call.method) {
      'enabled' || 'active' => enabled,
      'followsMoves' || 'attach' => followsMoves,
      _ => true,
    };
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));
  return calls;
}

/// A call from the Android side, as VideoSurfaceHost makes it.
Future<void> _fromAndroid(WidgetTester tester, String method, [Object? arguments]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
    (_) {},
  );
}

/// mpv in the layer, its properties kept as they are set: the surface made,
/// as the first film opens.
Future<(MpvLayerOutput, List<String>)> _mpvInLayer(WidgetTester tester) async {
  final set = <String>[];
  final output = MpvLayerOutput(
    setProperty: (name, value) async => set.add('$name=$value'),
    vo: 'gpu',
    onRestarted: () async => set.add('seek'),
  );
  await VideoSurface.followsMoves();
  await output.attach();
  await _fromAndroid(tester, 'surfaceCreated', [7, 2400, 1350]);
  addTearDown(output.detach);
  return (output, set);
}

RenderVideoHole _hole(WidgetTester tester, Key key) => tester.renderObject<RenderVideoHole>(find.byKey(key));

/// The rect and buffer of the last layout (its pixel ratio left out).
List<int> _lastLayout(List<MethodCall> calls) =>
    (calls.lastWhere((call) => call.method == 'layout').arguments as List).take(6).cast<int>().toList();

Rect _physical(Rect rect, double ratio) => Rect.fromLTRB(
  (rect.left * ratio).roundToDouble(),
  (rect.top * ratio).roundToDouble(),
  (rect.right * ratio).roundToDouble(),
  (rect.bottom * ratio).roundToDouble(),
);

List<int> _layoutFor(Rect rect, Size buffer) => [
  rect.left.round(),
  rect.top.round(),
  rect.width.round(),
  rect.height.round(),
  buffer.width.round(),
  buffer.height.round(),
];

Widget _framed(Widget child, {Size size = const Size(400, 300)}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(
    child: SizedBox.fromSize(size: size, child: child),
  ),
);

final _hd = ValueNotifier<Size?>(const Size(1920, 1080));

void main() {
  setUp(() {
    VideoSurface.debugReset();
    VideoHoles.debugReset();
    MinimizedVideoSurfaces.clear();
  });

  testWidgets('a layer mpv could not draw into is not asked for again', (tester) async {
    _fakeSurfaceHost(tester, enabled: true);
    expect(await VideoSurface.active(), isTrue);
    VideoSurface.giveUp();
    expect(await VideoSurface.active(), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  group('the plan', () {
    test('a phone or a tablet with the layer on has the picture there for the whole session', () {
      for (final hardwareAccel in [true, false]) {
        final plan = VideoOutputPlan.of(
          android: true,
          television: false,
          hardwareAccel: hardwareAccel,
          layerActive: true,
        );
        expect(plan.layer, isTrue);
        expect(plan.layerVo, 'gpu', reason: 'mpv keeps drawing subtitles and dithering in the layer');
        expect(plan.usesTexture, isFalse, reason: 'one picture, in the layer, wherever it is shown');
        expect(plan.vo, 'gpu');
      }
    });

    test('a phone whose layer cannot follow a moving picture keeps the texture', () {
      final plan = VideoOutputPlan.of(
        android: true,
        television: false,
        hardwareAccel: true,
        layerActive: true,
        layerFollowsMoves: false,
      );
      expect(plan.layer, isFalse);
      expect(plan.usesTexture, isTrue);
    });

    test('a television has its layer either way: its picture never moves', () {
      final plan = VideoOutputPlan.of(
        android: true,
        television: true,
        hardwareAccel: true,
        layerActive: true,
        layerFollowsMoves: false,
      );
      expect(plan.layer, isTrue);
      expect(plan.vo, 'mediacodec_embed');
    });

    test('the layer off, or not see-through yet, is no layer', () {
      expect(
        VideoOutputPlan.of(android: true, television: false, hardwareAccel: true, layerActive: false).layer,
        isFalse,
      );
    });

    test('mpv draws at the picture\'s shape, as large as the screen on its side', () {
      expect(layerBufferSize(const Size(1920, 1080), const Size(1080, 2400)), const Size(1920, 1080));
      expect(layerBufferSize(const Size(1920, 800), const Size(2400, 1080)), const Size(2400, 1000));
      expect(layerBufferSize(const Size(720, 960), const Size(2400, 1080)), const Size(810, 1080));
      expect(layerBufferSize(null, const Size(1080, 2400)), const Size(2400, 1080));
    });

    test('no screen size known: the layer keeps its own, never 2 by 2 pixels', () {
      expect(layerBufferSize(const Size(1920, 1038), const Size(-1, -1)), Size.zero);
      expect(layerBufferSize(const Size(1920, 1038), Size.zero), Size.zero);
    });
  });

  group('mpv in the layer', () {
    testWidgets('goes onto the surface once it is made, in media_kit\'s order', (tester) async {
      _fakeSurfaceHost(tester);
      final (output, set) = await _mpvInLayer(tester);
      expect(set, ['vo=null', 'android-surface-size=2400x1350', 'wid=7', 'vo=gpu', 'vid=auto', 'seek']);
      expect(output.restarts, 1);
      expect(VideoSurface.drawing.value, isTrue);
    });

    testWidgets('a layer that carries its own size: its options before the output, no size property', (tester) async {
      _fakeSurfaceHost(tester);
      final set = <String>[];
      final output = MpvLayerOutput(
        setProperty: (name, value) async => set.add('$name=$value'),
        vo: 'gpu-next',
        options: VideoOutputPlan.macosLayerOptions,
        sizeProperty: null,
        // The player's HDR switch, off: it has the last word on the hint.
        beforeOutput: () async => set.add('target-colorspace-hint=no'),
        onRestarted: () async => set.add('seek'),
      );
      await VideoSurface.followsMoves();
      await output.attach();
      addTearDown(output.detach);
      await _fromAndroid(tester, 'surfaceCreated', [7, 3456, 1944]);
      expect(set, [
        'vo=null',
        'gpu-api=vulkan',
        'gpu-context=moltenvk',
        'target-colorspace-hint=yes',
        'target-colorspace-hint=no',
        'wid=7',
        'vo=gpu-next',
        'vid=auto',
        'seek',
      ]);
      set.clear();
      await _fromAndroid(tester, 'surfaceChanged', [7, 3456, 1440]);
      expect(set, isEmpty, reason: 'the host sizes the layer itself');
    });

    testWidgets('a new size for the picture is a resize, not a new output', (tester) async {
      _fakeSurfaceHost(tester);
      final (output, set) = await _mpvInLayer(tester);
      set.clear();
      await _fromAndroid(tester, 'surfaceChanged', [7, 2400, 1000]);
      expect(set, ['android-surface-size=2400x1000']);
      expect(output.restarts, 1);
    });

    testWidgets('off the surface before it goes, the picture switched off first', (tester) async {
      _fakeSurfaceHost(tester);
      final (output, set) = await _mpvInLayer(tester);
      set.clear();
      await _fromAndroid(tester, 'surfaceDestroyed');
      // The track first: off the output first, mpv decoded in software for
      // the moment in between.
      expect(set, ['vid=no', 'vo=null', 'wid=0']);
      expect(VideoSurface.drawing.value, isFalse);
      expect(output.hasSurface, isFalse);

      // Back from the background: a new surface, the picture as it was asked for.
      output.videoWanted = false;
      await _fromAndroid(tester, 'surfaceCreated', [8, 2400, 1350]);
      expect(set, containsAllInOrder(['wid=8', 'vid=no']));
      expect(output.restarts, 2);
    });
  });

  group('a hole', () {
    testWidgets('before mpv knows the film\'s size the layer is made for the size the server gave', (tester) async {
      // Made at the screen's shape and changed once mpv knew the film's, the
      // swapchain was made twice before the first picture on macOS.
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      VideoSurface.expectedVideoSize = const Size(1920, 800);
      final size = ValueNotifier<Size?>(null);
      await tester.pumpWidget(_framed(VideoHole(key: const Key('hole'), videoSize: size, fit: BoxFit.contain)));
      await tester.pump();
      final display = tester.view.display.size;
      final expected = layerBufferSize(const Size(1920, 800), display);
      expect(_lastLayout(calls).skip(4), [expected.width.round(), expected.height.round()]);
      expect(expected, isNot(layerBufferSize(null, display)));

      size.value = const Size(1920, 1080);
      await tester.pump();
      await tester.pump();
      final own = layerBufferSize(const Size(1920, 1080), display);
      expect(_lastLayout(calls).skip(4), [own.width.round(), own.height.round()], reason: 'mpv\'s own size wins');
    });

    testWidgets('nothing at all until mpv has a picture in the layer', (tester) async {
      _fakeSurfaceHost(tester);
      await VideoSurface.followsMoves();
      await tester.pumpWidget(_framed(VideoHole(key: const Key('hole'), videoSize: _hd, fit: BoxFit.contain)));
      final hole = _hole(tester, const Key('hole'));
      expect(hole.open, isFalse, reason: 'what the player shows while it opens - artwork, spinner - shows');
      expect(hole, isNot(paints..rect()));
    });

    testWidgets('clears the picture\'s part of the box, and moves the layer there', (tester) async {
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      await tester.pumpWidget(_framed(VideoHole(key: const Key('hole'), videoSize: _hd, fit: BoxFit.contain)));
      await tester.pump();
      final hole = _hole(tester, const Key('hole'));
      expect(hole.open, isTrue);
      expect(hole.covered, isFalse, reason: 'no wait: the layer moves with the frame');
      // A 16:9 picture contained in 400 x 300, centred in the 800 x 600 test
      // screen at its ratio of 3: 2400 x 1800 physical pixels.
      expect(hole, paints..rect(rect: const Rect.fromLTWH(0, 37.5, 400, 225)));
      final buffer = layerBufferSize(const Size(1920, 1080), tester.view.display.size);
      expect(_lastLayout(calls), [600, 563, 1200, 675, buffer.width.round(), buffer.height.round()]);
    });

    testWidgets('a display with no size - an engine made without an activity - draws at the window\'s', (
      tester,
    ) async {
      // A Pixel 8 held upright, as audio_service's engine has it until the
      // screen first turns: the display at -1 by -1. The layer was drawn at
      // 2 by 2 and stretched over the band, a few soft blobs of the film.
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      tester.view.display.size = const Size(-1, -1);
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.reset);
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      final film = ValueNotifier<Size?>(const Size(1920, 1038));
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 1080 / 2.625,
              height: 1080 / 2.625 * 9 / 16,
              child: VideoHole(key: const Key('hole'), videoSize: film, fit: BoxFit.contain),
            ),
          ),
        ),
      );
      await tester.pump();
      final hole = _hole(tester, const Key('hole'));
      final placed = _physical(
        MatrixUtils.transformRect(hole.getTransformTo(null), hole.pictureRect()),
        2.625,
      );
      expect(placed.width, 1080, reason: 'the band\'s width, in physical pixels');
      expect(_lastLayout(calls), _layoutFor(placed, const Size(1998, 1080)));
      expect(screenSize(tester.view), const Size(1080, 2400));

      // The display's own size, once known, is the one used.
      tester.view.display.size = const Size(1080, 2400);
      await tester.pump();
      await tester.pump();
      expect(screenSize(tester.view), const Size(1080, 2400));
      expect(_lastLayout(calls), _layoutFor(placed, const Size(1998, 1080)));
    });

    testWidgets('on a Mac mpv draws at the window\'s size, not the screen\'s', (tester) async {
      tester.view.display.size = const Size(3024, 1964);
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.reset);
      expect(screenSize(tester.view), const Size(1600, 900));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the layer\'s place carries the pixel ratio it was measured at', (tester) async {
      // A window moved to a screen of another scale: the host divides by the
      // ratio sent along, never by a scale of its own that can differ.
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery.fromView(
          view: tester.view,
          child: _framed(VideoHole(key: const Key('hole'), videoSize: _hd, fit: BoxFit.contain)),
        ),
      );
      await tester.pump();
      Rect logical() {
        final layout = calls.lastWhere((call) => call.method == 'layout').arguments as List;
        final ratio = layout[6] as double;
        return Rect.fromLTWH(
          (layout[0] as int) / ratio,
          (layout[1] as int) / ratio,
          (layout[2] as int) / ratio,
          (layout[3] as int) / ratio,
        );
      }

      expect((calls.lastWhere((call) => call.method == 'layout').arguments as List)[6], 2.0);
      // 400 x 225 contained in 400 x 300, centred in the 800 x 600 window.
      expect(logical(), const Rect.fromLTWH(200, 187.5, 400, 225));

      // The same window on a screen at 1x: half the pixels, the same place.
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      await tester.pump();
      await tester.pump();
      expect((calls.lastWhere((call) => call.method == 'layout').arguments as List)[6], 1.0);
      expect(_lastLayout(calls).take(4), [200, 188, 400, 225]);
      expect(logical().size, const Size(400, 225));
      expect(logical().left, 200);
    });

    testWidgets('a scaled MediaQuery (lean-back) does not change the ratio sent', (tester) async {
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view).copyWith(devicePixelRatio: 2 * 1.3),
          child: _framed(VideoHole(key: const Key('hole'), videoSize: _hd, fit: BoxFit.contain)),
        ),
      );
      await tester.pump();
      final layout = calls.lastWhere((call) => call.method == 'layout').arguments as List;
      expect(layout[6], 2.0);
      // 400 x 225 at (200, 187.5) logical, in the view's own pixels.
      expect(layout.take(4), [400, 375, 800, 450]);
    });

    testWidgets('a new ratio alone is sent again', (tester) async {
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      const rect = Rect.fromLTWH(0, 0, 800, 450);
      const buffer = Size(1920, 1080);
      VideoSurface.place(rect, buffer, ratio: 2);
      VideoSurface.place(rect, buffer, ratio: 2);
      VideoSurface.place(rect, buffer, ratio: 1);
      final layouts = calls.where((call) => call.method == 'layout').map((call) => (call.arguments as List)[6]);
      expect(layouts, [2.0, 1.0]);
    });

    testWidgets('round corners: the clip cuts the hole, the window around it stays', (tester) async {
      _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      tester.view.physicalSize = const Size(200, 120);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const shot = Key('shot');
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: shot,
            child: ColoredBox(
              // The page under the window.
              color: const Color(0xFFFF0000),
              child: Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: SizedBox(
                    width: 160,
                    height: 90,
                    // The window's own black, cleared where the picture is.
                    child: ColoredBox(
                      color: const Color(0xFF000000),
                      child: VideoHole(videoSize: _hd, fit: BoxFit.cover),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(shot));
      final pixels = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!;
      }))!;
      int alphaAt(int x, int y) => pixels.getUint8((y * 200 + x) * 4 + 3);
      int redAt(int x, int y) => pixels.getUint8((y * 200 + x) * 4);
      // The window is at (20, 15) - (180, 105).
      expect(alphaAt(100, 60), 0, reason: 'the middle shows the layer');
      expect(alphaAt(60, 16), 0, reason: 'along a straight edge too');
      for (final (x, y) in [(20, 15), (179, 15), (20, 104), (179, 104), (21, 16)]) {
        expect(alphaAt(x, y), 255, reason: 'the corner at ($x, $y) keeps the page over the layer');
        expect(redAt(x, y), 255);
      }
    });

    testWidgets('a fade handed down clears that much, a true crossfade', (tester) async {
      _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      await tester.pumpWidget(
        _framed(
          PictureOpacity(
            opacity: 0.25,
            inLayer: true,
            child: VideoHole(key: const Key('hole'), videoSize: _hd, fit: BoxFit.contain),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(Opacity), findsNothing);
      final hole = _hole(tester, const Key('hole'));
      expect(hole.covered, isFalse);
      expect(hole, paints..rect(color: const Color.fromRGBO(0, 0, 0, 0.25)));
    });

    testWidgets('a texture gets a plain opacity', (tester) async {
      await tester.pumpWidget(_framed(const PictureOpacity(opacity: 0.25, inLayer: false, child: SizedBox.expand())));
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0.25);
    });

    testWidgets('under an opacity it cannot reach through, black that fades with it', (tester) async {
      _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      await tester.pumpWidget(
        _framed(
          Opacity(
            opacity: 0.5,
            child: VideoHole(key: const Key('hole'), videoSize: _hd, fit: BoxFit.contain),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(_hole(tester, const Key('hole')).covered, isTrue);
    });

    testWidgets('covered when the screen turns, until the layer has caught up', (tester) async {
      _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: VideoHole(key: const Key('hole'), videoSize: _hd, fit: BoxFit.contain),
        ),
      );
      await tester.pump();
      expect(_hole(tester, const Key('hole')).covered, isFalse);

      tester.view.physicalSize = const Size(2400, 1080);
      await tester.pump();
      expect(_hole(tester, const Key('hole')).covered, isTrue);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_hole(tester, const Key('hole')).covered, isFalse);
    });

    testWidgets('where the layer cannot follow a move, covered while the route flies', (tester) async {
      _fakeSurfaceHost(tester, followsMoves: false);
      await _mpvInLayer(tester);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: navigator, home: const SizedBox()));
      navigator.currentState!.push(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 300),
          pageBuilder: (_, _, _) => VideoHole(key: const Key('hole'), videoSize: _hd, fit: BoxFit.contain),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(_hole(tester, const Key('hole')).covered, isTrue);
      await tester.pumpAndSettle();
      expect(_hole(tester, const Key('hole')).covered, isFalse);
    });
  });

  group('which hole has the layer', () {
    Widget two({bool topShown = true, bool topOffstage = false}) => Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            width: 320,
            height: 180,
            child: VideoHole(key: const Key('under'), videoSize: _hd, fit: BoxFit.cover),
          ),
          Positioned(
            left: 400,
            top: 300,
            width: 160,
            height: 90,
            child: Offstage(
              offstage: topOffstage,
              child: Visibility(
                visible: topShown,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: VideoHole(key: const Key('over'), videoSize: _hd, fit: BoxFit.cover),
              ),
            ),
          ),
        ],
      ),
    );

    testWidgets('the one on top', (tester) async {
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      await tester.pumpWidget(two());
      await tester.pump();
      expect(VideoHoles.owner, same(_hole(tester, const Key('over'))));
      expect(_lastLayout(calls).take(4), [1200, 900, 480, 270]);
    });

    testWidgets('a hidden one has nothing on screen to show it in', (tester) async {
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      await tester.pumpWidget(two(topShown: false));
      await tester.pump();
      expect(VideoHoles.owner, same(_hole(tester, const Key('under'))));
      expect(_lastLayout(calls).take(4), [0, 0, 960, 540]);

      await tester.pumpWidget(two(topShown: true, topOffstage: true));
      await tester.pump();
      expect(VideoHoles.owner, same(_hole(tester, const Key('under'))));

      // Shown again: the layer goes back to it, the same frame it is painted.
      await tester.pumpWidget(two());
      expect(VideoHoles.owner, same(_hole(tester, const Key('over'))));
    });

    testWidgets('none left: the layer out of sight', (tester) async {
      final calls = _fakeSurfaceHost(tester);
      await _mpvInLayer(tester);
      await tester.pumpWidget(two());
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(VideoHoles.owner, isNull);
      expect(calls.last.method, 'hide');
    });
  });

  group('between the window and full screen', () {
    const window = Rect.fromLTWH(700, 400, 160, 90);
    const windowHole = Key('window-hole');
    const playerHole = Key('player-hole');

    /// The floating window's shape: a rounded box over the page, its picture
    /// hidden while the full-screen picture flies to or from it.
    Widget home(GlobalKey surface) => Stack(
      children: [
        const ColoredBox(
          color: Colors.white,
          child: SizedBox.expand(child: Text('home')),
        ),
        Positioned.fromRect(
          rect: window,
          child: ClipRRect(
            key: surface,
            borderRadius: BorderRadius.circular(16),
            child: ColoredBox(
              color: Colors.black,
              child: Consumer(
                builder: (context, ref, _) => Visibility(
                  visible: !ref.watch(videoPictureInFlightProvider),
                  maintainState: true,
                  maintainAnimation: true,
                  maintainSize: true,
                  child: VideoHole(key: windowHole, videoSize: _hd, fit: BoxFit.cover),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    Widget player() => FlyingVideo(
      videoSize: const Size(1920, 1080),
      fitIn: (_) => BoxFit.contain,
      padding: EdgeInsets.zero,
      inLayer: true,
      child: VideoHole(key: playerHole, videoSize: _hd, fit: BoxFit.cover),
    );

    testWidgets('the layer follows the picture every frame of both flights, mpv never starts again', (tester) async {
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final calls = _fakeSurfaceHost(tester);
      final (output, set) = await _mpvInLayer(tester);
      final surface = GlobalKey();
      MinimizedVideoSurfaces.register(surface, radius: 16);
      await tester.pumpWidget(ProviderScope(child: MaterialApp(home: home(surface))));
      await tester.pump();
      expect(VideoHoles.owner, same(_hole(tester, windowHole)));
      final buffer = layerBufferSize(const Size(1920, 1080), tester.view.display.size);
      expect(_lastLayout(calls), _layoutFor(window, buffer));

      /// After each frame: the layer is under the hole on top, exactly, and
      /// that hole shows it - never black.
      void expectFollowed(Key key) {
        final hole = _hole(tester, key);
        expect(VideoHoles.owner, same(hole));
        expect(hole.covered, isFalse, reason: 'no black frame');
        final rect = MatrixUtils.transformRect(hole.getTransformTo(null), hole.pictureRect());
        expect(_lastLayout(calls), _layoutFor(_physical(rect, 1), buffer));
      }

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        VideoPlayerRoute(
          from: const VideoSurfaceFrame(rect: window, radius: 16),
          builder: (_) => player(),
        ),
      );
      // The route's first frame is offstage: the window still has the layer.
      await tester.pump();
      expect(VideoHoles.owner, same(_hole(tester, windowHole)));
      final rects = <Rect>{};
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        // Until the flight is on screen the window keeps the layer.
        if (!_hole(tester, playerHole).attached) {
          expectFollowed(windowHole);
          continue;
        }
        expectFollowed(playerHole);
        rects.add(
          Rect.fromLTWH(
            _lastLayout(calls)[0].toDouble(),
            _lastLayout(calls)[1].toDouble(),
            _lastLayout(calls)[2].toDouble(),
            _lastLayout(calls)[3].toDouble(),
          ),
        );
      }
      await tester.pumpAndSettle();
      expectFollowed(playerHole);
      expect(rects.length, greaterThan(10), reason: 'moved with the flight, frame by frame');

      // And back down into the window.
      final container = ProviderScope.containerOf(tester.element(find.text('home', skipOffstage: false)));
      container.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(state: VideoPlayerState.minimized);
      navigator.pop();
      // Every frame, the last one of the flight and the first without it
      // included: one of the two holes has the layer, and the layer is never
      // put out of sight on the way.
      var landed = false;
      for (var i = 0; i < 40 && !landed; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        landed = find.byKey(playerHole).evaluate().isEmpty;
        expectFollowed(landed ? windowHole : playerHole);
      }
      expect(landed, isTrue);
      await tester.pumpAndSettle();
      expectFollowed(windowHole);
      expect(calls.where((call) => call.method == 'hide'), isEmpty, reason: 'the picture was on screen throughout');

      expect(output.restarts, 1, reason: 'mpv was put on its surface once, when the film opened');
      expect(set.where((value) => value.startsWith('wid=')), ['wid=7']);
      expect(calls.where((call) => call.method == 'attach'), hasLength(1));
      expect(calls.where((call) => call.method == 'detach'), isEmpty);
    });
  });

  // The layer is how video is shown on Android now, not a choice: the
  // setting that switched it is gone everywhere.
  group('no setting', () {
    Future<void> open(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpDpad(
        tester,
        overrides: [...playerFakes, sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance())],
        child: const PlayerSettingsPage(),
      );
      final container = ProviderScope.containerOf(tester.element(find.byType(PlayerSettingsPage)));
      container.read(videoPlayerSettingsProvider.notifier).state = container
          .read(videoPlayerSettingsProvider)
          .copyWith(playerOptions: PlayerOptions.libMPV);
      await tester.pumpAndSettle();
    }

    tearDown(() => leanBackMode = false);

    for (final tv in [false, true]) {
      testWidgets('${tv ? 'a television' : 'a phone or a tablet'}: not offered, the page still walks', (tester) async {
        leanBackMode = tv;
        _fakeSurfaceHost(tester);
        await open(tester);
        expect(find.textContaining('own layer'), findsNothing);
        final walk = await walkDpad(tester, maxStops: 400);
        walk.expectAllReachable(within: find.byType(PlayerSettingsPage));
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    test('nowhere but Android and macOS', () {
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        expect(
          VideoSurface.available,
          platform == TargetPlatform.android || platform == TargetPlatform.macOS,
          reason: '$platform',
        );
      }
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
