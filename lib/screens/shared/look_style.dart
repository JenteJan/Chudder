import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/util/position_provider.dart';

export 'package:chudder/widgets/shared/look_button.dart' show LookFocusMarkPainter;

/// The pieces of the chosen button look that controls with drawing of their
/// own need: a card's corner, an icon button's tonal fill, the focus mark of
/// something that cannot be a [LookButton] (the side bar keeps its own focus
/// node and ink well), and the dimmed look of a control with nothing to do.

/// The one red of a favourite, everywhere one is shown: a poster's badge, a
/// list row's heart, the favourite button when on, a track's mark. It was
/// two reds, the accent in track lists and white in some glass lists.
const Color kFavouriteRed = Color(0xFFE0304A);

/// The corner of a card - a poster, a still, a banner - in the current look.
BorderRadius lookCardRadius(BuildContext context) => BorderRadius.circular(ButtonLookData.of(context).cardRadius);

/// What marks the card that is current - the next episode up, the season a
/// page is on - in the look: a band of the look's selected colour along the
/// card's top and a light wash of it over the picture, never an outline. An
/// outline is what focus looks like, and on a remote the two read as one:
/// the next-up episode, the current season and the selection all wore the
/// same ring. Along the top, not the foot, where a progress bar may be.
BoxDecoration lookCurrentCardDecoration(BuildContext context) {
  final look = ButtonLookData.of(context);
  final accent = look.look == ButtonLook.glass ? Colors.white : Theme.of(context).colorScheme.primary;
  return BoxDecoration(
    borderRadius: lookCardRadius(context),
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: const [0, 0.035, 0.035, 1],
      colors: [accent, accent, accent.withValues(alpha: 0.16), accent.withValues(alpha: 0.16)],
    ),
  );
}

/// Where a control in a [PositionProvider] row sits, for a [LookButton]'s
/// segment corners.
SegmentPosition lookSegmentPosition(PositionContext? position) => switch (position) {
  null || PositionContext.single => SegmentPosition.only,
  PositionContext.first => SegmentPosition.first,
  PositionContext.middle => SegmentPosition.middle,
  PositionContext.last => SegmentPosition.last,
};

/// The height of every control in a page's action row - Play, Restart, the
/// stream pickers, favourite / watched / more - on every layout, so the row
/// reads as one row of the same thing. They used to be three heights: the
/// play button hugged its label (44), the pickers were held at 40, and the
/// icon buttons were 40 tall and 44 wide.
const double lookActionHeight = 44;

/// The icon in an action row's icon button, and in a picker.
const double lookActionIconSize = 20;

/// A chip's size, everywhere one is: genres and studios, the library's
/// filters, seasons, joined choices. Compact, and the same in every look -
/// not LookButton's defaults, which are a button's (40 tall, 16 a side) and
/// made the genres under a title as big as the play button.
const double lookChipHeight = 32;
const EdgeInsets lookChipPadding = EdgeInsets.symmetric(horizontal: 12);
const double lookChipIconSize = 16;
const double lookChipGap = 6;

/// What goes inside a chip: its icon at the chip's size, the gap, and the
/// label in the chip's type (labelLarge, w600, 13 px) - the colour is the
/// chip's own, from the look.
Widget lookChipContent(BuildContext context, {Widget? icon, required Widget label}) {
  // Only the size and weight: the chip's button already sets labelLarge
  // in its content colour, and a full style here would take the colour away.
  return DefaultTextStyle.merge(
    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    maxLines: 1,
    child: IconTheme.merge(
      data: const IconThemeData(size: lookChipIconSize),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: lookChipGap,
        children: [
          ?icon,
          Flexible(child: label),
        ],
      ),
    ),
  );
}

/// The mark [LookButton] draws on a focused control, for one that draws
/// itself: the same ring (the ring on the edge, a hairline in the surface
/// colour inside it) or glow (a thin light stroke with a faint halo) stroked
/// just inside its edge, where no clipping parent can cut it, with the same
/// numbers, or the shadow under a lit control. LookButton's own painter, so
/// the side bar's focus and a button's are the same mark.
class LookFocusMark extends StatelessWidget {
  const LookFocusMark({
    required this.visible,
    required this.radius,
    required this.child,
    this.row = false,
    super.key,
  });

  final bool visible;
  final BorderRadius radius;
  final Widget child;

  /// A full-width row (a side bar entry): lit, it takes the row's soft shade,
  /// not a button's lift.
  final bool row;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final lit = visible && look.focusMark == FocusMark.light;
    // Always the same wrappers, whatever the state: only what they paint
    // changes, so the control under them is not rebuilt on focus.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: lit ? LookFocusMarkPainter.litShadow(row: row) : const [],
      ),
      child: CustomPaint(
        foregroundPainter: visible && look.focusMark != FocusMark.light
            ? LookFocusMarkPainter(radius: radius, mark: look.focusMark, ring: look.ringColor, edge: look.ringEdge)
            : null,
        child: child,
      ),
    );
  }
}

/// An icon button with a tonal fill that follows the look: the classic
/// tonal colour, glass's frosted pane with its hairline, spotlight's quiet
/// fill that lights up when the remote lands on it. [rest] keeps a fill of
/// the caller's own (the chrome's faint surface, a coloured toggle).
ButtonStyle lookTonalIconStyle(BuildContext context, {Color? rest, Color? content, Size? fixedSize}) {
  final look = ButtonLookData.of(context);
  final lit = look.focusMark == FocusMark.light;
  final classic = look.look == ButtonLook.classic;
  return ButtonStyle(
    fixedSize: fixedSize == null ? null : WidgetStatePropertyAll(fixedSize),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return (rest ?? look.secondaryFill).withValues(alpha: 0.12);
      if (lit && states.contains(WidgetState.focused)) return look.focusFill;
      return rest ?? (classic ? null : look.secondaryFill);
    }),
    foregroundColor: content == null
        ? null
        : WidgetStateProperty.resolveWith((states) {
            if (lit && states.contains(WidgetState.focused)) return look.focusContent;
            return content;
          }),
    iconColor: content == null
        ? null
        : WidgetStateProperty.resolveWith((states) {
            if (lit && states.contains(WidgetState.focused)) return look.focusContent;
            return content;
          }),
    side: look.secondaryBorder == null
        ? null
        : WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused) && !lit) return BorderSide(color: look.ringColor, width: 2);
            return BorderSide(color: look.secondaryBorder!);
          }),
  );
}

/// Where a menu opened from the control at [context] goes: just below it, as
/// a popup menu button puts its menu.
RelativeRect menuPositionBelow(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return RelativeRect.fill;
  final topLeft = box.localToGlobal(Offset(0, box.size.height), ancestor: overlay);
  final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay);
  return RelativeRect.fromRect(Rect.fromPoints(topLeft, bottomRight), Offset.zero & overlay.size);
}

/// A floating action button's shape that carries the look's ring while it is
/// focused. The button resolves its shape by state, but nothing gave it one
/// that changed: a remote's selection on it showed no mark at all.
OutlinedBorder lookFabShape(BuildContext context, {required double radius}) {
  final look = ButtonLookData.of(context);
  final corners = BorderRadius.circular(radius);
  return WidgetStateOutlinedBorder.resolveWith((states) {
    final focused = states.contains(WidgetState.focused);
    return RoundedRectangleBorder(
      borderRadius: corners,
      side: focused
          // On the edge's inside, as every focus mark is: outside, a
          // clipping parent cut it.
          ? BorderSide(color: look.ringColor, width: 2.5)
          : BorderSide.none,
    );
  });
}
