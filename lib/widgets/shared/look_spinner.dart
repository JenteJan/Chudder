import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chudder/util/app_in_use.dart';

/// The app's one "something is on its way" spinner: a faint ring with a
/// quarter arc running round it, in the look's light (the theme's progress
/// colour: glass's white, spotlight's and classic's accent). The stock
/// indeterminate indicator is a thick, stretching stroke that ignored the
/// look; a spinner that shows real progress (a `value`) stays the stock one.
///
/// Sized by [size], or by a tight parent (a `SizedBox.square` around it).
class LookSpinner extends StatefulWidget {
  const LookSpinner({this.size = 32, this.color, super.key});

  final double size;

  /// The arc; the ring is the same at a quarter strength.
  final Color? color;

  @override
  State<LookSpinner> createState() => _LookSpinnerState();
}

class _LookSpinnerState extends State<LookSpinner> with SingleTickerProviderStateMixin, QuietWhenUnused {
  // Stops by itself where tickers are off (an offstage route, a hidden panel),
  // and while nobody uses the app and nothing plays.
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    if (showsAnimations) _turn.repeat();
  }

  @override
  void showAnimationsChanged(bool show) => show ? _turn.repeat() : _turn.stop();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = widget.color ?? theme.progressIndicatorTheme.color ?? theme.colorScheme.primary;
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: RotationTransition(
          turns: _turn,
          child: CustomPaint(painter: _SpinnerPainter(color)),
        ),
      ),
    );
  }
}

/// [child] with a [LookSpinner] in its middle while [loading]: for a page
/// that loads in place, under what it already shows, rather than behind a
/// pull-to-refresh indicator dropping over its top. The spinner takes no
/// taps, so the page stays usable while it turns.
class LookSpinnerOverlay extends StatelessWidget {
  const LookSpinnerOverlay({required this.loading, required this.child, super.key});

  final bool loading;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        if (loading)
          const Positioned.fill(
            child: IgnorePointer(
              child: Center(child: LookSpinner()),
            ),
          ),
      ],
    );
  }
}

/// On a 24 grid: a ring of radius 9 and a quarter of it drawn over, both 2.5
/// wide (thinner, relatively, as the spinner grows: a page loader is not a
/// fat ring).
class _SpinnerPainter extends CustomPainter {
  const _SpinnerPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 24;
    final ring = Rect.fromCircle(center: size.center(Offset.zero), radius: 9 * unit);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.min(2.5 * unit, 3.5)
      ..strokeCap = StrokeCap.round;
    canvas.drawOval(ring, paint..color = color.withValues(alpha: 0.22));
    canvas.drawArc(ring, -math.pi / 2, math.pi / 2, false, paint..color = color);
  }

  @override
  bool shouldRepaint(_SpinnerPainter oldDelegate) => oldDelegate.color != color;
}
