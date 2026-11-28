import 'package:flutter/material.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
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
  final Clip clipBehavior;
  final List<Widget> overlays;

  /// Whether to draw the ring around the button while its ink well holds the
  /// selection. Off for a button that sits inside something else that holds
  /// it, and draws its own.
  final bool focusRing;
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
    this.clipBehavior = Clip.none,
    this.overlays = const [],
    this.focusRing = true,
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
    final button = Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child ?? Container(),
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
              hoverColor: widget.showFeedback ? look.hoverWash : Colors.transparent,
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
    if (look.focusMark == FocusMark.glow) return LookFocusMark(visible: _focused, radius: radius, child: button);
    return FocusRing(visible: _focused, borderRadius: radius, child: button);
  }
}
