import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/fade_and_drop.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/picture_arrow_button.dart';

class SkipSegmentButton extends ConsumerWidget {
  final MediaSegment? segment;
  final SegmentSkip? skipType;
  final SegmentVisibility visibility;

  /// The button's place in the focus tree, for a player that steers the
  /// remote onto it (see the full player's controls).
  final FocusNode? focusNode;

  final Function() pressedSkip;
  const SkipSegmentButton({
    required this.segment,
    this.skipType,
    required this.visibility,
    required this.pressedSkip,
    this.focusNode,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = onBarePicture(context);
    return AnimatedFadeSize(
      child: segment != null && skipType != SegmentSkip.none
          // Out of the tree once faded out of view, rather than an
          // invisible stop for the remote for the rest of the segment.
          ? FadeAndDrop(
              visible: visibility != SegmentVisibility.hidden,
              opacity: visibility == SegmentVisibility.partially ? 0.15 : 1.0,
              duration: const Duration(milliseconds: 500),
              // Always over the bare picture (or the cast remote's still of
              // it), halfway up the screen where nothing darkens it.
              child: LookButton(
                role: LookRole.secondary,
                overMedia: true,
                fill: colors.fill,
                content: colors.content,
                border: colors.border,
                focusNode: focusNode,
                onTap: pressedSkip,
                // The height and air of the player's other labelled buttons.
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    Text(context.localized.skipButtonLabel(segment!.type.label(context))),
                    const Icon(Icons.skip_next_rounded)
                  ],
                ),
              ),
            )
          : const SizedBox.shrink(key: Key("Other")),
    );
  }
}
