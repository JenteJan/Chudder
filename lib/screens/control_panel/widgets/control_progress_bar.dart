import 'package:flutter/material.dart';

/// A task's, a disk's or a library scan's progress, 0 to 1 (null while it is
/// not known): the part done in the accent at full strength on a faint track.
/// It was drawn the other way round in places, the done part dark and the rest
/// bright, and read as nearly finished.
class ControlProgressBar extends StatelessWidget {
  const ControlProgressBar({required this.value, super.key});

  final double? value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LinearProgressIndicator(
      value: value,
      minHeight: 6,
      borderRadius: BorderRadius.circular(16),
      backgroundColor: scheme.onSurface.withValues(alpha: 0.14),
      color: scheme.primary,
    );
  }
}
