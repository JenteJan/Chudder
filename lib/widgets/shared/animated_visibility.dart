import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

/// Fades [child] out and folds it to [hiddenHeight] while not [visible].
///
/// Folded, the child is still laid out at its own height and cut off at the
/// fold: squeezed into the fold instead, the phone's bottom bars overflowed it
/// for as long as the window was wider than a phone. The same widgets in both
/// states, so the child keeps its state through the change.
class AnimatedVisibility extends StatelessWidget {
  final Widget? child;
  final bool visible;
  final double hiddenHeight;
  final Duration duration;
  const AnimatedVisibility(
      {required this.child,
      required this.visible,
      this.hiddenHeight = 16,
      this.duration = const Duration(milliseconds: 250),
      super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: duration,
      opacity: visible ? 1 : 0,
      child: IgnorePointer(
        ignoring: !visible,
        child: SizedBox(
          height: visible ? null : hiddenHeight,
          child: ClipRect(
            child: OverflowBox(
              fit: OverflowBoxFit.deferToChild,
              alignment: Alignment.topCenter,
              minHeight: 0,
              maxHeight: visible ? null : double.infinity,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
