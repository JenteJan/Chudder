import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/images_models.dart';

/// The picture that stands in for the video while it plays elsewhere: a still
/// from the episode itself, before the show's artwork, so it looks like the
/// thing on the TV. A film's wide backdrop comes before its poster, which is
/// tall and does not sit in a 16:9 frame.
///
/// Every cast type shows this one - Chromecast, DLNA, AirPlay, desktop and
/// web - so the casting screen is the same whatever it plays on.
ImageData? castStill(ItemBaseModel? item) {
  if (item == null) return null;
  final images = item.images;
  if (item is EpisodeModel) {
    return images?.primary ??
        images?.thumb ??
        images?.backDrop?.firstOrNull ??
        item.parentImages?.backDrop?.firstOrNull ??
        item.parentImages?.primary;
  }
  return images?.backDrop?.firstOrNull ?? images?.thumb ?? images?.primary ?? images?.logo;
}
