import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Where subtitles sit, and how far the player's controls push them up.
///
/// Text moves for the controls only as far as the controls would cover it,
/// and not at all where they stay clear of it. It used to jump to the top of
/// the controls whenever those were up, even when it already sat above them.
/// A picture subtitle mpv draws (VobSub, DVB) does not move for them at all;
/// the lines libass draws move by [mpvLiftedPosition].
class SubtitlePositionCalculator {
  /// Space kept between the controls and a subtitle they pushed up.
  static const double controlsGap = 8;

  /// How long a subtitle takes to move up for the controls or back down: in
  /// step with their fade, rather than a jump the moment they are called.
  static const Duration liftDuration = Duration(milliseconds: 250);

  /// The easing of that move.
  static const Curve liftCurve = Curves.easeOutCubic;

  /// How far up a subtitle whose bottom sits [restBottom] pixels above the
  /// bottom edge must move to clear controls [controlsHeight] tall.
  static double liftForControls({required double restBottom, required double controlsHeight}) {
    if (controlsHeight <= 0) return 0;
    return math.max(0.0, controlsHeight + controlsGap - restBottom);
  }

  /// How far the controls marked by [controlsKey] reach up from the bottom
  /// of the subtitle area that [subtitles] lays out: from its bottom edge to
  /// the top of what the controls show. Their gradient, and the window's
  /// padding above them, are not counted - measured as one box they pushed
  /// text a good way past the buttons.
  static double? controlsReach(BuildContext subtitles, GlobalKey? controlsKey) {
    final controls = controlsKey?.currentContext?.findRenderObject();
    final area = subtitles.findRenderObject();
    if (controls is! RenderBox || area is! RenderBox) return null;
    if (!controls.hasSize || !area.hasSize || !controls.attached || !area.attached) return null;
    // Nothing laid out to measure against.
    if (area.size.isEmpty) return null;
    final top = controls.localToGlobal(Offset.zero).dy;
    final bottom = area.localToGlobal(Offset(0, area.size.height)).dy;
    return math.max(0.0, bottom - top);
  }

  /// [restPosition] - mpv's `sub-pos` with the controls away - moved up for
  /// controls reaching [controlsFraction] of the window's height up from its
  /// bottom edge (0 while they are away).
  ///
  /// libass moves a bottom line by that share of the distance from where the
  /// line sits to the top of the window, which is less than the whole window
  /// by the line's own margin; asking for the controls' share of the whole
  /// window plus [controlsGap] therefore always clears them, and never by
  /// more than the line's margin. Lines placed anywhere else - top lines,
  /// signs with their own position - stay where they are.
  static int mpvLiftedPosition(int restPosition, double controlsFraction) {
    if (controlsFraction <= 0) return restPosition;
    final lift = (controlsFraction.clamp(0.0, 1.0) * 100).ceil();
    return (restPosition - lift).clamp(0, 100);
  }

  /// The subtitle position setting a picture subtitle is left where the disc
  /// put it at: the setting's own default.
  static const double pictureRestOffset = 0.10;

  /// Where mpv puts a picture subtitle (PGS, VobSub) for the position setting
  /// [offset], as `sub-pos` - 100 is where the disc placed it.
  ///
  /// A picture is not placed like text: mpv moves the whole picture by the
  /// shift, from wherever the disc drew it, and discs draw them near the
  /// bottom already. Given the text's position - 10% up - it moved them a
  /// further tenth of the frame up and they sat high in the picture. Only a
  /// move of the setting away from its default moves them now.
  static int mpvSubtitlePosition(double offset) =>
      (100 - (offset - pictureRestOffset) * 100).clamp(0.0, 100.0).round();
}
