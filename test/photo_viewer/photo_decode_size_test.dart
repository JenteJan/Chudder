// The size photos are decoded at, per device, and which are decoded ahead.

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/screens/photo_viewer/photo_decode_size.dart';
import 'package:chudder/util/custom_cache_manager.dart';

void main() {
  Size box(Size screen, ArtworkDevice device, {bool zoomedIn = false}) =>
      photoDecodeBox(screen, device: device, zoomedIn: zoomedIn);

  test('a television decodes for its screen, a phone for twice its own', () {
    expect(box(const Size(1920, 1080), ArtworkDevice.television), const Size(1920, 1080));
    expect(box(const Size(1080, 1600), ArtworkDevice.phone), const Size(2160, 3200));
  });

  test('both sides are held to the limit, on a desktop and on a large phone', () {
    expect(box(const Size(2560, 1440), ArtworkDevice.desktop), const Size(3840, 3840));
    expect(box(const Size(1440, 3120), ArtworkDevice.phone), const Size(2880, 3840));
  });

  test('zoomed in, or with no screen to go by, every device gets the largest', () {
    for (final device in ArtworkDevice.values) {
      expect(box(const Size(1080, 1920), device, zoomedIn: true), const Size(3840, 3840));
      expect(box(Size.zero, device), const Size(3840, 3840));
    }
  });

  test('the next photo is decoded first, then the ones around, five at most', () {
    expect(photosToWarm(5, count: 20, reach: 3, cacheBytes: 512 << 20), [6, 4, 7, 3, 8]);
    expect(photosToWarm(0, count: 3, reach: 3, cacheBytes: 512 << 20), [1, 2]);
    expect(photosToWarm(0, count: 0, reach: 3, cacheBytes: 512 << 20), isEmpty);
  });

  test('with little room for pictures only the next one is', () {
    expect(photosToWarm(5, count: 20, reach: 3, cacheBytes: 64 << 20), [6]);
    expect(photosToWarm(19, count: 20, reach: 3, cacheBytes: 64 << 20), [18]);
  });
}
