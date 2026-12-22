import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/sticky_heading.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart' show debugTraceFocusMoves;

/// Where a focused thing comes to rest on a remote: a little above centre.
///
/// The value matters far less than the fact that there is only one of it. On a
/// television nothing is under a cursor and nothing is under a finger — the
/// only thing telling you what is selected is where the highlight is, and the
/// only thing telling you where the highlight is, is where it was a moment
/// ago. A page that rests the header's buttons on the bottom edge, its
/// episodes four fifths down and everything else dead centre gives you three
/// places to look, so every press ends in a hunt for the outline.
///
/// Above centre rather than on it because a row is read downwards: the thing
/// you are about to move to should already be on screen when you decide to
/// move to it.
const double kTvFocusRest = 0.4;

/// Scroll positions on their way somewhere one control has claimed for
/// itself (see [claimScroll]).
final Expando<bool> _claimed = Expando<bool>('claimed scroll');

/// Scrolls [position] to [offset] as the one movement it makes now: every
/// [EnsureVisibleHelper.ensureVisible] on it stands aside until it is there.
///
/// For a control whose selection means a place on the page rather than
/// itself in view - the artwork play button is the top of the page. Each
/// thing that hears of the selection used to scroll for it as well: the
/// button, its row and the page each started a glide, each cutting into the
/// one before, and the page came up in three uneven hops.
Future<void> claimScroll(
  ScrollPosition position,
  double offset, {
  Duration duration = const Duration(milliseconds: 275),
  Curve curve = Curves.fastOutSlowIn,
}) {
  _claimed[position] = true;
  return position.animateTo(offset, duration: duration, curve: curve).whenComplete(() => _claimed[position] = null);
}

/// How a page or a row scrolls after the selection: a glide from standing
/// still, or, when it was still on its way ([moving]), the rest of a movement.
///
/// A held button moves the selection every 50 ms. Each glide starts slowly, so
/// started anew that often none of them got anywhere: the page stood still
/// while the selection ran off it, and followed once the button was let go.
({Duration duration, Curve curve}) followScroll({
  required bool moving,
  Duration duration = const Duration(milliseconds: 275),
  Curve curve = Curves.fastOutSlowIn,
}) => moving
    ? (duration: const Duration(milliseconds: 120), curve: Curves.easeOutSine)
    : (duration: duration, curve: curve);

extension EnsureVisibleHelper on BuildContext {
  /// Where a focused thing should come to rest, given what this spot would
  /// like when there is a pointer.
  ///
  /// On a remote the request is ignored in favour of [kTvFocusRest] — see
  /// there for why a page is not allowed its own opinion per row.
  double focusRestAlignment([double pointerAlignment = 0.5]) =>
      AdaptiveLayout.inputDeviceOf(this) == InputDevice.dPad ? kTvFocusRest : pointerAlignment;

  Future<void> ensureVisible({
    Duration duration = const Duration(milliseconds: 275),
    double? alignment,
    Curve curve = Curves.fastOutSlowIn,
    bool onlyNearest = false,
  }) {
    final scrollable = Scrollable.maybeOf(this);
    if (scrollable == null) return Future.value();
    // Somewhere else to be already, for the control that asked first.
    if (_claimed[scrollable.position] == true) return Future.value();

    final follow = followScroll(
      moving: scrollable.position.isScrollingNotifier.value,
      duration: duration,
      curve: curve,
    );

    // An alignment passed in is what this spot wants on a pointer; on a remote
    // every spot wants the same thing.
    final resolved = focusRestAlignment(alignment ?? 0.5);
    if (debugTraceFocusMoves) {
      debugPrint('[ensure] ${widget.runtimeType} alignment=$resolved axis=${scrollable.axisDirection} '
          'from=${scrollable.position.pixels.round()}');
    }

    final renderObject = findRenderObject();
    if (onlyNearest && renderObject != null) {
      final viewport = RenderAbstractViewport.of(renderObject);
      final offset = viewport.getOffsetToReveal(renderObject, resolved).offset;
      return scrollable.position.animateTo(
        offset.clamp(
          scrollable.position.minScrollExtent,
          scrollable.position.maxScrollExtent,
        ),
        duration: follow.duration,
        curve: follow.curve,
      );
    }
    // Under a pinned heading - a poster in a grid that has scrolled up under
    // its group's name - the part of the view the heading covers is no place
    // to rest. The viewport keeps a child clear of the slivers pinned before
    // it (a bar, a page's chrome: see ChromeInset), but not of the heading of
    // the sliver the child is in: a remote walking up a collection's grid
    // brought each row to the top edge, most of it behind "Movies".
    final heading = renderObject == null ? 0.0 : stickyHeadingExtentAbove(renderObject);
    if (heading > 0 && renderObject != null) {
      final viewport = RenderAbstractViewport.maybeOf(renderObject);
      final position = Scrollable.maybeOf(this, axis: Axis.vertical)?.position;
      if (viewport != null && position != null) {
        final offset = viewport.getOffsetToReveal(renderObject, resolved).offset - heading * (1 - resolved);
        return position.animateTo(
          offset.clamp(position.minScrollExtent, position.maxScrollExtent),
          duration: follow.duration,
          curve: follow.curve,
        );
      }
    }
    return Scrollable.ensureVisible(
      this,
      duration: follow.duration,
      alignment: resolved,
      curve: follow.curve,
    );
  }
}
