import 'package:flutter/rendering.dart';

/// Where [object] is on screen, or null where that cannot be told yet.
///
/// Placing a panel next to something during a build asks every box between
/// it and the screen for its size. A box that is not laid out - a page's
/// transition built anew in this very frame, as a window is resized into
/// another layout, or anything on a page that is offstage - has none, and the
/// question throws instead of answering. Null then: the panel is placed again
/// on the next frame, by which time the boxes are laid out.
Rect? globalRectOf(RenderObject? object) {
  final offset = globalOffsetOf(object);
  if (offset == null) return null;
  return offset & (object! as RenderBox).size;
}

/// The top left corner of [object] on screen; see [globalRectOf].
Offset? globalOffsetOf(RenderObject? object) {
  if (object is! RenderBox || !object.attached || !object.hasSize) return null;
  for (var above = object.parent; above != null; above = above.parent) {
    if (above is RenderBox && !above.hasSize) return null;
  }
  return object.localToGlobal(Offset.zero);
}
