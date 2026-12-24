import 'dart:math' as math;
import 'dart:ui';

import 'package:chudder/util/custom_cache_manager.dart';

/// The longest side a photo is ever decoded at: twice a desktop screen or
/// more, and past what a phone or a television has the memory for.
const photoDecodeLimit = 3840.0;

/// How far a photo is zoomed in when the larger copy is asked for: before the
/// first one, decoded at twice a phone's screen, runs out of pixels.
const photoZoomedInFrom = 1.5;

/// The box, in pixels, a full-size photo is decoded to fit in on a [device]
/// with a screen of [screen] pixels.
///
/// These are originals: a photo from a camera is twenty-odd megapixels, a
/// hundred megabytes decoded. A television shows it fitted to its screen and
/// needs no more than that; a phone gets twice its screen, so a photo is
/// still sharp as a pinch starts, and [zoomedIn] the largest size there is.
/// Both sides count: held to a width alone, a portrait photo was not made
/// any smaller.
Size photoDecodeBox(Size screen, {required ArtworkDevice device, required bool zoomedIn}) {
  const limit = Size.square(photoDecodeLimit);
  if (zoomedIn || screen.isEmpty) return limit;
  final perPixel = switch (device) {
    ArtworkDevice.desktop => null,
    ArtworkDevice.phone => 2.0,
    ArtworkDevice.television => 1.0,
  };
  if (perPixel == null) return limit;
  return Size(
    math.min(screen.width * perPixel, photoDecodeLimit).ceilToDouble(),
    math.min(screen.height * perPixel, photoDecodeLimit).ceilToDouble(),
  );
}

/// Which photos to have decoded before they are turned to, the likeliest
/// first: the next, the one before, and so on up to [reach] away. Five at
/// most, and no more than fit in [cacheBytes], the room the picture cache has now - with
/// a game in front that is one, and the rest were decoded only to push each
/// other out. The next one is always among them.
List<int> photosToWarm(int index, {required int count, required int reach, required int cacheBytes}) {
  // A 3:2 photo at the limit, four bytes a pixel.
  const photoBytes = 3840 * 2560 * 4;
  final room = (cacheBytes ~/ photoBytes).clamp(1, 5);
  return [
    for (var away = 1; away <= reach; away++) ...[index + away, index - away],
  ].where((other) => other >= 0 && other < count).take(room).toList();
}
