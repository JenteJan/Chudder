import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/marquee_text.dart';

class ClickableText extends StatefulWidget {
  final String text;
  final double opacity;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextStyle? style;
  final VoidCallback? onTap;

  /// Given, a line too long for its room fades out at the edge instead of
  /// ending in an ellipsis, and slides along to show the rest while this is
  /// true - see [MarqueeText]. Only a single line can do that.
  final ValueListenable<bool>? highlight;

  /// Whether a remote can land on it. Off by default: a link sits under
  /// nearly every poster, and a stop for each title beside the card's own
  /// would double every move through a grid. A link that is the only way to
  /// somewhere (a track's artist and album) turns it on.
  final bool dpadFocusable;
  const ClickableText(
      {required this.text,
      this.style,
      this.maxLines,
      this.overflow = TextOverflow.ellipsis,
      this.opacity = 1.0,
      this.onTap,
      this.highlight,
      this.dpadFocusable = false,
      super.key});

  @override
  State<ClickableText> createState() => _ClickableTextState();
}

class _ClickableTextState extends State<ClickableText> {
  bool hovering = false;
  bool focused = false;

  /// The caller's style kept as given - its colour and decoration are the
  /// link's resting look (an album link is primary and underlined) - with
  /// only what a hover or the remote's selection adds on top: the underline,
  /// and the primary colour for a link that names no colour of its own.
  Widget _textWidget(bool showDecoration, {Color? focusColor}) {
    final given = widget.style;
    final restColor = given?.color ?? Theme.of(context).colorScheme.onSurface;
    final color = (focusColor ??
            (showDecoration && given?.color == null ? Theme.of(context).colorScheme.primary : restColor))
        .withValues(alpha: (focusColor ?? restColor).a * widget.opacity);
    final decoration = showDecoration ? TextDecoration.underline : given?.decoration ?? TextDecoration.none;
    final style = (given ?? const TextStyle()).copyWith(
      color: color,
      decoration: decoration,
      decorationColor: given?.decorationColor ?? color,
      decorationThickness: showDecoration ? 3 : given?.decorationThickness,
    );
    if (widget.highlight != null && (widget.maxLines ?? 1) == 1) {
      return MarqueeText(
        widget.text,
        style: style,
        active: widget.highlight,
      );
    }
    return Text(
      widget.text,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      style: style,
    );
  }

  Widget _buildClickable() {
    final showDecoration = ((widget.onTap != null) && hovering);
    return MouseRegion(
      cursor: widget.onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (event) => setState(() => hovering = true),
      onExit: (event) => setState(() => hovering = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Tooltip(message: widget.text, child: _textWidget(showDecoration)),
      ),
    );
  }

  /// A remote's stop: the look's plain button round the words, marked the
  /// look's way when selected. Lit (spotlight), the words take the button's
  /// content colour so they stay readable on its fill.
  Widget _buildFocusable() {
    final lit = focused && ButtonLookData.of(context).focusMark == FocusMark.light;
    return LookButton(
      role: LookRole.plain,
      onTap: widget.onTap,
      height: null,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      radius: BorderRadius.circular(4),
      onFocusChanged: (value) {
        if (value != focused) setState(() => focused = value);
        if (value) context.ensureVisible();
      },
      child: Builder(
        builder: (context) => _textWidget(focused, focusColor: lit ? DefaultTextStyle.of(context).style.color : null),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) return _textWidget(false);
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) {
      return widget.dpadFocusable ? _buildFocusable() : _textWidget(false);
    }
    return _buildClickable();
  }
}
