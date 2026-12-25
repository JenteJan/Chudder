import 'package:chudder/util/custom_cache_manager.dart';
import 'package:flutter/foundation.dart';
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

  test("a phone's browser keeps no more pictures in memory than the phone's app", () {
    for (final phone in [TargetPlatform.android, TargetPlatform.iOS]) {
      expect(ArtworkDevice.inBrowser(phone).memoryBytes(ImageCacheSize.large), 256 << 20);
    }
    expect(ArtworkDevice.inBrowser(TargetPlatform.windows).memoryBytes(ImageCacheSize.large), 512 << 20);
  });
}
