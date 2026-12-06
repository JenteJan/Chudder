import 'package:flutter/material.dart';

import 'package:chudder/util/subtitle_position_calculator.dart';

/// How far a subtitle stands lifted over the player's controls, handed to
/// [builder]: up at once, down gently.
///
/// Up the moment the controls come, in the same frame - a line that stood at
/// its usual place for a moment and then jumped up over them was what the
/// controls used to do - and back down over [SubtitlePositionCalculator.liftDuration]
/// as they fade away, rather than dropping while they are still there.
class SubtitleLift extends StatefulWidget {
  const SubtitleLift({required this.lift, required this.builder, this.child, super.key});

  /// How far up the subtitle stands now, in pixels.
  final double lift;

  final ValueWidgetBuilder<double> builder;
  final Widget? child;

  @override
  State<SubtitleLift> createState() => _SubtitleLiftState();
}

class _SubtitleLiftState extends State<SubtitleLift> with SingleTickerProviderStateMixin {
  late final AnimationController _down = AnimationController(
    vsync: this,
    duration: SubtitlePositionCalculator.liftDuration,
  );

  /// Where the move down starts.
  late double _from = widget.lift;

  @override
  void didUpdateWidget(SubtitleLift oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lift == oldWidget.lift) return;
    final shown = _valueTowards(oldWidget.lift);
    if (widget.lift >= shown) {
      _down.stop();
      _from = widget.lift;
    } else {
      _from = shown;
      _down.forward(from: 0);
    }
  }

  double get _value => _valueTowards(widget.lift);

  /// Where the subtitle stands on its way down to [target].
  double _valueTowards(double target) {
    if (!_down.isAnimating) return target;
    final t = SubtitlePositionCalculator.liftCurve.transform(_down.value);
    return _from + (target - _from) * t;
  }

  @override
  void dispose() {
    _down.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _down,
    builder: (context, child) => widget.builder(context, _value, child),
    child: widget.child,
  );
}
