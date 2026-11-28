import 'package:flutter/material.dart';

/// Which of a banner's items is showing: a dot each, the current one drawn
/// out into a bar, any of them a press away.
///
/// The detailed banner and the television banner each had their own: one a
/// bare gesture with nothing to say it could be pressed, the other an ink
/// well whose wash was painted under the dot where it could not be seen.
/// Here a dot under the mouse comes up to full strength, as everything
/// pressable answers a hover. Mouse and touch only - on a remote the banner
/// steps with left and right instead.
class PageDots extends StatelessWidget {
  const PageDots({
    required this.count,
    required this.current,
    required this.onTap,
    required this.color,
    this.size = 7,
    this.activeLength = 22,
    this.gap = 6,
    this.restAlpha = 0.35,
    this.activeAlpha = 0.9,
    this.duration = const Duration(milliseconds: 300),
    super.key,
  });

  final int count;
  final int current;
  final ValueChanged<int>? onTap;
  final Color color;
  final double size;
  final double activeLength;

  /// Between two dots; half of it on each side of each, so the gap is part
  /// of what can be pressed.
  final double gap;
  final double restAlpha;
  final double activeAlpha;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        count,
        (index) => _Dot(
          active: index == current,
          onTap: onTap == null ? null : () => onTap!(index),
          color: color,
          size: size,
          activeLength: activeLength,
          padding: EdgeInsets.symmetric(horizontal: gap / 2, vertical: 6),
          restAlpha: restAlpha,
          activeAlpha: activeAlpha,
          duration: duration,
        ),
      ),
    );
  }
}

class _Dot extends StatefulWidget {
  const _Dot({
    required this.active,
    required this.onTap,
    required this.color,
    required this.size,
    required this.activeLength,
    required this.padding,
    required this.restAlpha,
    required this.activeAlpha,
    required this.duration,
  });

  final bool active;
  final VoidCallback? onTap;
  final Color color;
  final double size;
  final double activeLength;
  final EdgeInsets padding;
  final double restAlpha;
  final double activeAlpha;
  final Duration duration;

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final alpha = _hovered ? 1.0 : (widget.active ? widget.activeAlpha : widget.restAlpha);
    return MouseRegion(
      cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Padding(
          padding: widget.padding,
          child: AnimatedContainer(
            duration: widget.duration,
            curve: Curves.easeOutCubic,
            width: widget.active ? widget.activeLength : widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: alpha),
              borderRadius: BorderRadius.circular(widget.size),
            ),
          ),
        ),
      ),
    );
  }
}
