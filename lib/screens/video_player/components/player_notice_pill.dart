import 'package:flutter/material.dart';

/// The short notice in the middle of the picture after a key: the speed now,
/// a screenshot taken, the scaling tier now in use - or, lower down
/// ([alignment]), that a subtitle track is still being read. Fades in and
/// out over [fade] as [visible] changes, and takes no touches.
class PlayerNoticePill extends StatelessWidget {
  const PlayerNoticePill({
    required this.visible,
    required this.icon,
    required this.text,
    this.fade = const Duration(milliseconds: 250),
    this.alignment = Alignment.center,
    super.key,
  });

  final bool visible;
  final Widget icon;
  final String text;
  final Duration fade;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        duration: fade,
        opacity: visible ? 1 : 0,
        child: Align(
          alignment: alignment,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: IconTheme.merge(
                data: const IconThemeData(color: Colors.white),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    icon,
                    Text(
                      text,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
