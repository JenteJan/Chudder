import 'dart:math' as math;
import 'dart:ui';

/// Where on screen the subtitles' canvas goes, for a video shown in
/// [videoRect].
///
/// A disc's subtitles are positioned on the disc's frame. An encode that
/// cropped the black bars off a 2.39:1 film plays 1920x800 while its PGS
/// still counts in 1920x1080, with the lines low in what was the bottom bar.
/// Stretching the canvas over the cropped picture squeezes them up into the
/// film; here the canvas is laid back over the picture the way the frame
/// was: the smallest rect of the canvas's shape that holds the picture,
/// centred on it, so the picture's pixels and the canvas's line up again
/// and a line meant for the bar is drawn below the picture.
///
/// A canvas and a video of the same shape - the usual case - is simply the
/// video's rect; and so is any canvas with [stretch], for a DVD's
/// subpictures (see PgsDisplaySet.stretchToVideo).
Rect pgsCanvasRect(Size canvas, Rect videoRect, {bool stretch = false}) {
  if (stretch || canvas.isEmpty || videoRect.isEmpty) return videoRect;
  final scale = math.max(videoRect.width / canvas.width, videoRect.height / canvas.height);
  return Rect.fromCenter(center: videoRect.center, width: canvas.width * scale, height: canvas.height * scale);
}

/// Where each of [objects] (rects in canvas pixels) is drawn.
///
/// The pictures go where the disc put them, mapped through
/// [pgsCanvasRect] ([stretch] as there). Then, all together so lines keep
/// their places relative to each other:
/// * [lift] moves them up by that many logical pixels;
/// * they are kept inside [bounds] - a canvas mapped past the edges of the
///   screen (a film zoomed to fill it, or a cropped one on a screen as wide
///   as it) would otherwise lose the lines below the picture;
/// * and they are lifted clear of anything [keepClearBottom] tall at the
///   bottom of [bounds] (the player's controls), only as far as needed.
List<Rect> pgsPlaceObjects({
  required Size canvas,
  required Rect videoRect,
  required List<Rect> objects,
  required Rect bounds,
  double lift = 0,
  double keepClearBottom = 0,
  bool stretch = false,
}) {
  if (objects.isEmpty) return const [];
  final area = pgsCanvasRect(canvas, videoRect, stretch: stretch);
  final scaleX = canvas.isEmpty ? 1.0 : area.width / canvas.width;
  final scaleY = canvas.isEmpty ? 1.0 : area.height / canvas.height;
  final placed = [
    for (final object in objects)
      Rect.fromLTWH(
        area.left + object.left * scaleX,
        area.top + object.top * scaleY - lift,
        object.width * scaleX,
        object.height * scaleY,
      ),
  ];
  final union = placed.reduce((a, b) => a.expandToInclude(b));
  var shift = 0.0;
  final floor = bounds.bottom - math.max(0.0, keepClearBottom);
  if (union.bottom > floor) shift = floor - union.bottom;
  // The top edge wins over the bottom one: of a set too tall for the space,
  // the start of it is what can be read.
  if (union.top + shift < bounds.top) shift = bounds.top - union.top;
  if (shift == 0) return placed;
  return [for (final rect in placed) rect.shift(Offset(0, shift))];
}
