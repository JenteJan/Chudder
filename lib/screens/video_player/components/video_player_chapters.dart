import 'package:flutter/material.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

void showPlayerChapterDialogue(
  BuildContext context, {
  required List<Chapter> chapters,
  required Function(Chapter chapter) onChapterTapped,
  required Duration currentPosition,
}) {
  showDialog(
    context: context,
    builder: (context) => TvDialogFrame(
      // The app's dialog panel; over the playing picture it does not frost
      // (the player's LookPanelBlur).
      child: LookDialog(
        child: TvDialogSurface(
          child: VideoPlayerChapters(
            chapters: chapters,
            onChapterTapped: onChapterTapped,
            currentPosition: currentPosition,
          ),
        ),
      ),
    ),
  );
}

class VideoPlayerChapters extends ConsumerWidget {
  final List<Chapter> chapters;
  final Function(Chapter chapter) onChapterTapped;
  final Duration currentPosition;
  const VideoPlayerChapters(
      {required this.chapters, required this.onChapterTapped, required this.currentPosition, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentChapter = chapters.getChapterFromDuration(currentPosition);
    return SizedBox(
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: HorizontalList(
          label: "Chapters",
          height: 200,
          startIndex: chapters.indexOf(currentChapter ?? chapters.first),
          contentPadding: const EdgeInsets.symmetric(horizontal: 32),
          items: chapters.toList(),
          itemBuilder: (context, index) {
            final chapter = chapters[index];
            final isCurrent = chapter == currentChapter;
            final radius = BorderRadius.circular(ButtonLookData.of(context).cardRadius);
            // A card, so the app's card button: the ring on hover as well as
            // for a remote, in the card's own corners. A flat button laid
            // over it showed the ring for a remote only.
            return FocusButton(
              ringOnHover: true,
              borderRadius: radius,
              onTap: () {
                Navigator.of(context).pop();
                onChapterTapped(chapter);
              },
              child: Card(
                color: Colors.black,
                clipBehavior: Clip.hardEdge,
                shape: RoundedRectangleBorder(borderRadius: radius),
                child: Stack(
                  children: [
                    Center(
                      child: CachedNetworkImage(
                        imageUrl: chapter.imageUrl,
                        fit: BoxFit.fitWidth,
                        // Decoded for the 200 high card, not at the size the
                        // server keeps it: a row of full-size frames each.
                        memCacheHeight: (200 * MediaQuery.devicePixelRatioOf(context)).round(),
                      ),
                    ),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: Card(
                        color: isCurrent ? Theme.of(context).colorScheme.onPrimary : null,
                        margin: const EdgeInsets.all(8),
                        child: Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Text(
                            chapter.name,
                            style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
