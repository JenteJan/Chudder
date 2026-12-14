import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/video_texture_size.dart';

void main() {
  const film = Size(3840, 2160);
  const window = Size(1920, 1080);

  test('only media_kit native controllers take a texture size', () {
    expect(TargetPlatform.values.where(videoTextureSizable).toSet(), {
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    });
  });

  test('physical output covers the window without upscaling the source', () {
    expect(videoTextureTarget(film, window), window);
    expect(videoTextureTarget(window, film), isNull);
    expect(videoTextureTarget(film, const Size(3600, 2000)), isNull);
    expect(videoTextureTarget(film, Size.zero), isNull);
    expect(videoTextureTarget(const Size(3840, 1600), window), const Size(2592, 1080));
    expect(videoTextureTarget(const Size(2160, 3840), const Size(1080, 1920)), const Size(1080, 1920));
    expect(videoTextureTarget(film, const Size(400, 200)), const Size(1280, 720));
  });

  testWidgets('resize settles once, restores native output and cancels pending work on disposal', (tester) async {
    tester.view.physicalSize = window;
    addTearDown(tester.view.resetPhysicalSize);
    final calls = <Size?>[];
    final output = VideoTextureSize((size) async => calls.add(size));
    output.setSource(film);
    output.setSource(film);
    expect(calls, [window]);
    tester.view.physicalSize = const Size(2304, 1296);
    await tester.pump(const Duration(milliseconds: 200));
    tester.view.physicalSize = film;
    await tester.pump(const Duration(milliseconds: 310));
    expect(calls, [window, null]);
    tester.view.physicalSize = window;
    await tester.pump(const Duration(milliseconds: 310));
    output.setSource(null);
    expect(calls, [window, null, window, null]);
    output.setSource(film);
    tester.view.physicalSize = film;
    output.dispose();
    await tester.pump(const Duration(seconds: 1));
    expect(calls.last, window);
  });

  testWidgets('a texture media_kit put back to the film size is sized again', (tester) async {
    tester.view.physicalSize = window;
    addTearDown(tester.view.resetPhysicalSize);
    final reported = ValueNotifier<Rect?>(null);
    addTearDown(reported.dispose);
    final calls = <Size?>[];
    final output = VideoTextureSize((size) async => calls.add(size), output: reported);
    output.setSource(film);
    expect(calls, [window]);
    // The asked-for size arriving, then media_kit's own size for the film.
    reported.value = Offset.zero & window;
    reported.value = Offset.zero & film;
    expect(calls, [window, window]);
    reported.value = Rect.zero;
    expect(calls, [window, window]);
    // Back to the film's own size: whatever media_kit reports is right then.
    output.setSource(null);
    reported.value = Offset.zero & const Size(1280, 720);
    expect(calls, [window, window, null]);
    output.setSource(film);
    output.dispose();
    reported.value = Offset.zero & film;
    expect(calls, [window, window, null, window]);
  });
}
