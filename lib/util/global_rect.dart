import 'package:flutter/rendering.dart';

/// Where [object] is on screen, or null where that cannot be told yet.
///
/// Placing a panel next to something during a build asks every box between
/// it and the screen for its size. A box that is not laid out - a page's
/// transition built anew in this very frame, as a window is resized into
/// another layout, or anything on a page that is offstage - has none, and the
/// question throws instead of answering. Null then: the panel is placed again
/// on the next frame, by which time the boxes are laid out.
///
/// At the size it is drawn, which on a television is smaller than it is laid
/// out (MediaQueryScaler): a corner on the screen with a size from the layout
/// is a rectangle that reaches over whatever is next to it. [within] an
/// ancestor, the rectangle is in that one's coordinates instead.
Rect? globalRectOf(RenderObject? object, {RenderObject? within}) {
  if (!_isPlaced(object)) return null;
  return MatrixUtils.transformRect(object!.getTransformTo(within), Offset.zero & (object as RenderBox).size);
}

/// The top left corner of [object] on screen; see [globalRectOf].
Offset? globalOffsetOf(RenderObject? object) =>
    _isPlaced(object) ? (object! as RenderBox).localToGlobal(Offset.zero) : null;

bool _isPlaced(RenderObject? object) {
  if (object is! RenderBox || !object.attached || !object.hasSize) return false;
  for (var above = object.parent; above != null; above = above.parent) {
    if (above is RenderBox && !above.hasSize) return false;
  }
  return true;
}
