import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_player_chapters.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/fade_and_drop.dart';
import 'package:chudder/widgets/shared/look_button.dart';

class ChapterButton extends ConsumerWidget {
  final Duration position;
  const ChapterButton({super.key, required this.position});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentChapters = ref.watch(playBackModel.select((value) => value?.chapters));
    if (currentChapters != null) {
      // One of the player's controls, drawn as they are.
      return PlayerIconButton(
        onPressed: () {
          showPlayerChapterDialogue(
            context,
            chapters: currentChapters,
            currentPosition: position,
            onChapterTapped: (chapter) => ref.read(videoPlayerProvider).seek(
                  chapter.startPosition,
                ),
          );
        },
        icon: const Icon(
          Icons.video_collection_rounded,
        ),
      );
    } else {
      return Container();
    }
  }
}

class SkipSegmentButton extends ConsumerWidget {
  final MediaSegment? segment;
  final SegmentSkip? skipType;
  final SegmentVisibility visibility;

  final Function() pressedSkip;
  const SkipSegmentButton({
    required this.segment,
    this.skipType,
    required this.visibility,
    required this.pressedSkip,
    super.key,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AnimatedFadeSize(
      child: segment != null && skipType != SegmentSkip.none
          // Out of the tree once faded out of view, rather than an
          // invisible stop for the remote for the rest of the segment.
          ? FadeAndDrop(
              visible: visibility != SegmentVisibility.hidden,
              opacity: visibility == SegmentVisibility.partially ? 0.15 : 1.0,
              duration: const Duration(milliseconds: 500),
              // Always over the picture (or the cast remote's still of it),
              // so glass may frost it.
              child: LookButton(
                role: LookRole.secondary,
                overMedia: true,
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
