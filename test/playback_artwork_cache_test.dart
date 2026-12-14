import 'package:chudder/util/custom_cache_manager.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('playback limits cached artwork and restores the desktop limit', () {
    final cache = PaintingBinding.instance.imageCache;
    final original = cache.maximumSizeBytes;
    addTearDown(() {
      CustomCacheManager.limitArtwork(false);
      cache.maximumSizeBytes = original;
    });

    CustomCacheManager.limitArtwork(true);
    expect(cache.maximumSizeBytes, 64 << 20);
    CustomCacheManager.limitArtwork(false);
    expect(cache.maximumSizeBytes, ArtworkDevice.current.memoryBytes(ImageCacheSize.forDevice));
  });
}
