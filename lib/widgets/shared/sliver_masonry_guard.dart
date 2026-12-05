import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Lets a [SliverMasonryGrid] be scrolled past, which on its own it cannot.
///
/// The masonry grid finds its place by walking back to the first child of
/// every column. A column with nothing in it - a group of two covers in a grid
/// six wide - or a grid whose children were all let go once it scrolled out of
/// the cache, never gets there, and the grid answers with a scroll correction
/// that sends the page back to its own start. One grid on its own is the last
/// thing on its page, so nothing ever scrolls past it; a page of grouped
/// masonry grids stopped dead at the first group short of a full row, and the
/// wheel did nothing from there on.
///
/// Such a grid is laid out from its own start instead (only ever a small
/// group: a full grid finds its columns), and once it is wholly behind the
/// cache it is not laid out at all and keeps the extent it last had.
class SliverMasonryGuard extends SingleChildRenderObjectWidget {
  const SliverMasonryGuard({required Widget sliver, super.key}) : super(child: sliver);

  @override
  RenderObject createRenderObject(BuildContext context) => RenderSliverMasonryGuard();
}

class RenderSliverMasonryGuard extends RenderProxySliver {
  /// The grid's extent the last time it was laid out, and whether anything
  /// inside it has changed since.
  double? _extent;
  bool _childChanged = true;

  @override
  void markNeedsLayout() {
    // A new constraint does not come through here, only the grid or one of
    // its children asking to be laid out again.
    _childChanged = true;
    super.markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      geometry = SliverGeometry.zero;
      return;
    }
    final behind = constraints.scrollOffset + constraints.cacheOrigin;
    final extent = _extent;
    if (!_childChanged && extent != null && behind >= extent) {
      geometry = _behind(extent);
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    if (child.geometry!.scrollOffsetCorrection != null && behind > 0) {
      // From the grid's own start, with the cache reaching back to it.
      child.layout(
        constraints.copyWith(
          cacheOrigin: -constraints.scrollOffset,
          remainingCacheExtent: constraints.remainingCacheExtent + behind,
        ),
        parentUsesSize: true,
      );
      final laidOut = child.geometry!;
      if (laidOut.scrollOffsetCorrection != null) {
        geometry = laidOut;
        return;
      }
      _childChanged = false;
      _extent = laidOut.scrollExtent;
      geometry = laidOut.scrollExtent <= behind
          ? _behind(laidOut.scrollExtent)
          : laidOut.copyWith(
              cacheExtent: math.min(
                calculateCacheOffset(constraints, from: 0, to: laidOut.scrollExtent),
                constraints.remainingCacheExtent,
              ),
            );
      return;
    }
    geometry = child.geometry;
    if (geometry!.scrollOffsetCorrection == null) {
      _childChanged = false;
      _extent = geometry!.scrollExtent;
    }
  }

  SliverGeometry _behind(double extent) => SliverGeometry(scrollExtent: extent, maxPaintExtent: extent);

  @override
  void paint(PaintingContext context, Offset offset) {
    // The grid keeps whatever it last laid out while it is behind; only what
    // this sliver says is visible is drawn.
    if (geometry!.visible) super.paint(context, offset);
  }

  @override
  bool hitTestChildren(
    SliverHitTestResult result, {
    required double mainAxisPosition,
    required double crossAxisPosition,
  }) {
    if (!geometry!.visible) return false;
    return super.hitTestChildren(result, mainAxisPosition: mainAxisPosition, crossAxisPosition: crossAxisPosition);
  }
}
