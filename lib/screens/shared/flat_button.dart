import 'package:flutter/material.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';

class FlatButton extends StatefulWidget {
  final Widget? child;
  final bool autoFocus;
  final FocusNode? focusNode;
  final Function(bool value)? onFocusChange;
  final Function()? onTap;
  final Function()? onLongPress;
  final Function()? onDoubleTap;
  final Function(TapDownDetails details)? onSecondaryTapDown;
  final BorderRadius? borderRadiusGeometry;
  final Color? splashColor;
  final double elevation;
  final bool showFeedback;

  /// Whether the ink well washes the button under the mouse. Off for a
  /// button that draws its own wash ([LookButton]): both drew it, and every
  /// row under the mouse took twice the look's wash.
  final bool hoverFeedback;
  final Clip clipBehavior;
  final List<Widget> overlays;

  /// Whether to draw the ring around the button while its ink well holds the
  /// selection. Off for a button that sits inside something else that holds
  /// it, and draws its own.
  final bool focusRing;

  /// How far the ring reaches out past the child, which keeps its place: a
  /// block of text marked tight round its letters reads as cramped, and
  /// padding it inside would move it off the line the page's text keeps.
  final EdgeInsets focusOutset;
  const FlatButton({
    this.child,
    this.onFocusChange,
    this.focusNode,
    this.autoFocus = false,
    this.onTap,
    this.onLongPress,
    this.onDoubleTap,
    this.onSecondaryTapDown,
    this.borderRadiusGeometry,
    this.splashColor,
    this.elevation = 0,
    this.showFeedback = true,
    this.hoverFeedback = true,
    this.clipBehavior = Clip.none,
    this.overlays = const [],
    this.focusRing = true,
    this.focusOutset = EdgeInsets.zero,
    super.key,
  });

  @override
  State<FlatButton> createState() => _FlatButtonState();
}

class _FlatButtonState extends State<FlatButton> {
  /// Whether the ink well itself holds the selection. Inside a [FocusButton]
  /// it never does - that widget keeps the focus node and excludes this one -
  /// so the ring here only ever shows on a bare button used on its own: a
  /// synced episode, the user's avatar, a chapter.
  bool _focused = false;

  bool get _hasInteraction => widget.onTap != null || widget.onLongPress != null || widget.onDoubleTap != null;

  @override
  Widget build(BuildContext context) {
    if (!_hasInteraction) {
      return widget.child ?? Container();
    }
    final look = ButtonLookData.of(context);
    final radius = widget.borderRadiusGeometry ?? (FladderTheme.smallShape.borderRadius as BorderRadius);
    // On a remote nothing presses or hovers the ink, and what holds the
    // selection draws its own mark: a press is all there is to hear, for one
    // that points anyway. The ink was a third of what a card is made of, and
    // a row of them comes up at every step down a page.
    final inkless =
        !widget.focusRing &&
        widget.focusNode == null &&
        !widget.autoFocus &&
        widget.splashColor == null &&
        AdaptiveLayout.maybeOf(context)?.data.inputDevice == InputDevice.dPad;
    final button = Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child ?? Container(),
        if (inkless)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              onDoubleTap: widget.onDoubleTap,
              onSecondaryTapDown: widget.onSecondaryTapDown,
            ),
          )
        else
          Positioned.fill(
            // Transparency rather than a canvas in a transparent colour. The
            // canvas kind is an animated physical shape that fills its outline
            // with that colour - an invisible path drawn, and an animation
            // set up, for every card in a grid - where all this is here for is
            // somewhere for the ink to land.
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: widget.clipBehavior,
              borderRadius: radius,
              elevation: 0,
              child: InkWell(
                autofocus: widget.autoFocus,
                focusNode: widget.focusNode,
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                onFocusChange: (value) {
                  if (value != _focused) setState(() => _focused = value);
                  widget.onFocusChange?.call(value);
                },
                onDoubleTap: widget.onDoubleTap,
                onSecondaryTapDown: widget.onSecondaryTapDown,
                borderRadius: radius,
                // The ring is the mark; Material's wash under it is not wanted.
                focusColor: Colors.transparent,
                // The look's wash on hover and press, as on every other
                // button; no ripple, which nothing else in the app has.
                splashColor: widget.splashColor ?? Colors.transparent,
                highlightColor: widget.showFeedback ? look.pressWash : Colors.transparent,
                hoverColor: widget.showFeedback && widget.hoverFeedback ? look.hoverWash : Colors.transparent,
                splashFactory: widget.splashColor != null ? InkSparkle.splashFactory : NoSplash.splashFactory,
              ),
            ),
          ),
        ...widget.overlays,
      ],
    );
    if (!widget.focusRing) return button;
    // Glass marks it with its glow, as its buttons are; the ring otherwise,
    // as the cards (spotlight's lit fill cannot go over a picture).
    Widget marked(Widget child) => look.focusMark == FocusMark.glow
        ? LookFocusMark(visible: _focused, radius: radius, child: child)
        : FocusRing(visible: _focused, borderRadius: radius, child: child);
    final outset = widget.focusOutset;
    if (outset == EdgeInsets.zero) return marked(button);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        button,
        Positioned(
          left: -outset.left,
          top: -outset.top,
          right: -outset.right,
          bottom: -outset.bottom,
          child: IgnorePointer(child: marked(const SizedBox.expand())),
        ),
      ],
    );
  }
}
