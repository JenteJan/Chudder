import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/util/fladder_image.dart';

void main() {
  testWidgets('a picture starts to show on the frame after it is decoded', (tester) async {
    final file = File('${Directory.systemTemp.createTempSync('fladder_image_test').path}/pixel.png');
    await tester.runAsync(() => file.writeAsBytes(_pixelPng));
    addTearDown(() => file.parent.deleteSync(recursive: true));

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: SizedBox(
            width: 100,
            height: 150,
            child: FladderImage(image: ImageData(path: file.path, key: 'pixel')),
          ),
        ),
      ),
    );

    // Loading a file and decoding it happen outside the fake clock.
    Image target() => tester
        .widgetList<Image>(find.byType(Image))
        .firstWhere((image) => image.image is FileImage || image.image is ResizeImage);
    for (var i = 0; i < 50 && !_loaded(tester); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(_loaded(tester), isTrue, reason: 'the picture never loaded');
    expect(target().opacity!.value, lessThan(1), reason: 'a picture that had to be fetched fades in');

    await tester.pump(const Duration(milliseconds: 40));
    expect(target().opacity!.value, greaterThan(0), reason: 'still invisible 40ms after it was decoded');
    await tester.pump(kImageFadeIn);
    expect(target().opacity!.value, 1.0);
  });

  testWidgets('a picture out of sight is let go, and is back at once when it is shown again', (tester) async {
    final file = File('${Directory.systemTemp.createTempSync('fladder_image_test').path}/pixel.png');
    await tester.runAsync(() => file.writeAsBytes(_pixelPng));
    addTearDown(() => file.parent.deleteSync(recursive: true));

    Widget app({required bool inSight}) => ProviderScope(
          child: MaterialApp(
            home: TickerMode(
              enabled: inSight,
              child: SizedBox(
                width: 100,
                height: 150,
                child: FladderImage(image: ImageData(path: file.path, key: 'pixel'), disableBlur: true),
              ),
            ),
          ),
        );

    await tester.pumpWidget(app(inSight: true));
    for (var i = 0; i < 50 && !_loaded(tester); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(_loaded(tester), isTrue, reason: 'the picture never loaded');
    await tester.pump(kImageFadeIn);
    final cache = PaintingBinding.instance.imageCache;
    expect(cache.liveImageCount, greaterThan(0));

    await tester.pumpWidget(app(inSight: false));
    expect(find.byType(RawImage), findsNothing);
    expect(cache.liveImageCount, 0, reason: 'a picture nobody can see is still held as in use');
    expect(cache.currentSize, greaterThan(0), reason: 'let go, it should wait in the cache');

    await tester.pumpWidget(app(inSight: true));
    final raw = tester.widget<RawImage>(find.byType(RawImage));
    expect(raw.image, isNotNull, reason: 'back from the cache on the first frame');
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.opacity!.value, 1.0, reason: 'a picture from the cache does not fade in again');
  });
}

/// The picture has a frame to draw, and has begun to fade in.
bool _loaded(WidgetTester tester) =>
    tester.widgetList<RawImage>(find.byType(RawImage)).any((raw) => raw.image != null) &&
    tester.binding.transientCallbackCount > 0;

/// A 1x1 transparent PNG.
const List<int> _pixelPng = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];
