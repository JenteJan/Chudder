import 'package:flutter/material.dart';

import 'package:chudder/screens/video_player/components/video_picture_area.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

/// The film's picture outside the full-screen player - picture-in-picture,
/// the floating window - with the subtitles the app draws over it.
///
/// The app draws some subtitles itself rather than leaving them to the
/// player (Blu-ray pictures, text with the app's own look), and those come
/// only where something puts the subtitle layer over the picture. The
/// floating window showed only the picture, and lost them. The picture is
/// marked as such, so subtitles placed on the picture find it.
class PictureWithSubtitles extends StatelessWidget {
  const PictureWithSubtitles({required this.player, required this.pictureKey, required this.fit, super.key});

  final MediaControlsWrapper player;
  final Key pictureKey;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final picture = player.videoWidget(pictureKey, fit);
    if (picture == null) return const SizedBox.shrink();
    final shownSize = player.shownVideoSize;
    final subtitle = player.subtitleWidget(false);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (shownSize == null)
          VideoPictureArea(videoSize: null, fit: fit, child: picture)
        else
          ValueListenableBuilder<Size?>(
            valueListenable: shownSize,
            child: picture,
            builder: (context, size, child) => VideoPictureArea(videoSize: size, fit: fit, child: child),
          ),
        ?subtitle,
      ],
    );
  }
}
