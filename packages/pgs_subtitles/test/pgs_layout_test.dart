import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pgs_subtitles/pgs_subtitles.dart';

import 'support/sup_writer.dart';

void main() {
  const canvas = Size(1920, 1080);

  group('pgsCanvasRect', () {
    test('a canvas the shape of the video is the video', () {
      const video = Rect.fromLTWH(0, 0, 1280, 720);
      expect(pgsCanvasRect(canvas, video), video);
    });

    test('a cropped video sits in the middle of the canvas it was cut from', () {
      // 1920x800 shown at 1600 wide, letterboxed in a 1600x900 box.
      const video = Rect.fromLTWH(0, 116.66666666666667, 1600, 666.6666666666666);
      final area = pgsCanvasRect(canvas, video);
      expect(area.width, closeTo(1600, 1e-9));
      expect(area.height, closeTo(900, 1e-9));
      expect(area.center.dy, closeTo(video.center.dy, 1e-9));
    });

    test('a video cropped at the sides', () {
      const video = Rect.fromLTWH(100, 0, 800, 600); // 4:3
      final area = pgsCanvasRect(canvas, video);
      expect(area.height, 600);
      expect(area.width, closeTo(1066.67, 0.01));
      expect(area.center, offsetMoreOrLessEquals(video.center));
    });
  });

  group('pgsPlaceObjects', () {
    test('a line in the bottom bar of a cropped film lands below the picture', () {
      const box = Rect.fromLTWH(0, 0, 1600, 900);
      const video = Rect.fromLTWH(0, 116.66666666666667, 1600, 666.6666666666666);
      final placed = pgsPlaceObjects(
        canvas: canvas,
        videoRect: video,
        objects: const [Rect.fromLTWH(660, 960, 600, 60)],
        bounds: box,
      ).single;
      expect(placed.left, closeTo(550, 1e-9));
      expect(placed.top, closeTo(800, 1e-9));
      expect(placed.height, closeTo(50, 1e-9));
      expect(placed.top, greaterThan(video.bottom));
    });

    test('kept on screen when the canvas reaches past it', () {
      // The same film filling a 21:9 screen: the bar is off the screen.
      const box = Rect.fromLTWH(0, 0, 2400, 1000);
      const video = Rect.fromLTWH(0, 0, 2400, 1000);
      final placed = pgsPlaceObjects(
        canvas: canvas,
        videoRect: video,
        objects: const [Rect.fromLTWH(660, 960, 600, 60)],
        bounds: box,
      ).single;
      expect(placed.bottom, closeTo(1000, 1e-9));
    });

    test('lifted for the controls only as far as they reach', () {
      const box = Rect.fromLTWH(0, 0, 1920, 1080);
      const objects = [Rect.fromLTWH(0, 1000, 100, 40), Rect.fromLTWH(0, 300, 100, 40)];
      final clear = pgsPlaceObjects(canvas: canvas, videoRect: box, objects: objects, bounds: box, keepClearBottom: 20);
      expect(clear[0].top, 1000);
      final lifted = pgsPlaceObjects(
        canvas: canvas,
        videoRect: box,
        objects: objects,
        bounds: box,
        keepClearBottom: 200,
      );
      expect(lifted[0].bottom, 880);
      // Lines keep their places relative to each other.
      expect(lifted[1].top, 300 - 160);
    });

    test('the top edge wins over the bottom one', () {
      const box = Rect.fromLTWH(0, 0, 1920, 1080);
      final placed = pgsPlaceObjects(
        canvas: canvas,
        videoRect: box,
        objects: const [Rect.fromLTWH(0, 10, 100, 40), Rect.fromLTWH(0, 1000, 100, 40)],
        bounds: box,
        keepClearBottom: 300,
      );
      expect(placed[0].top, 0);
    });

    test('lift moves them up', () {
      const box = Rect.fromLTWH(0, 0, 1920, 1080);
      final placed = pgsPlaceObjects(
        canvas: canvas,
        videoRect: box,
        objects: const [Rect.fromLTWH(0, 900, 10, 10)],
        bounds: box,
        lift: 50,
      );
      expect(placed.single.top, 850);
    });
  });

  testWidgets('the view draws the set on screen where the layout puts it, and lets go of it after', (tester) async {
    final sup = SupWriter()
      ..simpleSet(1, x: 660, y: 960, width: 600, height: 60)
      ..clear(2)
      ..simpleSet(3, x: 0, y: 0, width: 10, height: 10)
      ..clear(4);
    final timeline = PgsParser.parse(sup.bytes());
    final position = ValueNotifier(Duration.zero);
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PgsSubtitleView(
          timeline: timeline,
          position: position,
          decodeInBackground: false,
          videoRect: (_) => const Rect.fromLTWH(0, 116.66666666666667, 1600, 666.6666666666666),
        ),
      ),
    );
    final render = tester.renderObject<RenderPgsSubtitles>(find.byType(PgsSubtitleView));
    expect(render.placedRects(), isEmpty);

    // Decoding makes real images, which needs real time.
    await tester.runAsync(() async {
      position.value = const Duration(milliseconds: 1500);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    final rect = render.placedRects().single;
    expect(rect.left, closeTo(550, 1e-6));
    expect(rect.top, closeTo(800, 1e-6));
    expect(render.images.single.image.width, 600);

    final shown = render.images.single.image;
    await tester.runAsync(() async {
      position.value = const Duration(milliseconds: 2500);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(render.placedRects(), isEmpty);
    expect(shown.debugDisposed, isTrue);

    // The next set was decoded ahead of time: it shows on the first frame.
    position.value = const Duration(seconds: 3);
    await tester.pump();
    expect(render.placedRects().single.topLeft, const Offset(0, 0));
  });
}
