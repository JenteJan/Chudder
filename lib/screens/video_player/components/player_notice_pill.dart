import 'package:flutter/material.dart';

import 'package:chudder/widgets/shared/fade_and_drop.dart';

/// The short notice in the middle of the picture after a key: the speed now,
/// a screenshot taken, the scaling tier now in use - or, lower down
/// ([alignment]), that a subtitle track is still being read. Fades in and
/// out over [fade] as [visible] changes, and takes no touches. Faded out it is
/// not built at all: the spinner of a track being read went on turning unseen,
/// and had the app draw a frame at every refresh under the film.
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
      // The alignment stays in the tree, so what holds the pill keeps its size.
      child: Align(
        alignment: alignment,
        child: FadeAndDrop(
          duration: fade,
          visible: visible,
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
