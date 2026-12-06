import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/screens/shared/media/components/track_picker_button.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/sticky_header_text.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

class NextUpEpisode extends ConsumerWidget {
  /// Characters of the summary shown, counted on its words: a cut in the
  /// source split a Markdown mark or an HTML tag.
  static const _summaryLength = 250;

  final EpisodeModel nextEpisode;
  final Function(EpisodeModel episode)? onChanged;
  const NextUpEpisode({required this.nextEpisode, this.onChanged, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alreadyPlayed = nextEpisode.userData.played;
    final style = Theme.of(context).textTheme.titleMedium;
    return Column(
      mainAxisSize: MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StickyHeaderText(
          label: alreadyPlayed ? context.localized.reWatch : context.localized.nextUp,
        ),
        SelectableText(
          nextEpisode.seasonEpisodeLabelFull(context.localized),
          style: style?.copyWith(
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.75),
          ),
        ),
        SelectableText(
          nextEpisode.name,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 550) {
              return Column(
                children: [
                  EpisodePoster(
                    episode: nextEpisode,
                    showLabel: false,
                    onTap: () => nextEpisode.navigateTo(context),
onPlay: () => nextEpisode.play(context, ref),
                    actions: const [],
                    onFocusChanged: (value) {
                      if (value) {
                        context.ensureVisible();
                      }
                    },
                    isCurrentEpisode: false,
                  ),
                  const SizedBox(height: 16),
                  if (nextEpisode.overview.summary.isNotEmpty)
                    SafeHtml.overview(
                      nextEpisode.overview.summary,
                      maxLength: _summaryLength,
                      textStyle: Theme.of(context).textTheme.titleMedium,
                    ),
                ],
              );
            } else {
              return Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                        maxHeight: horizontalListHeight(context, ref), maxWidth: MediaQuery.sizeOf(context).width / 2),
                    child: EpisodePoster(
                      episode: nextEpisode,
                      showLabel: false,
                      onTap: () => nextEpisode.navigateTo(context),
onPlay: () => nextEpisode.play(context, ref),
                      actions: const [],
                      onFocusChanged: (value) {
                        if (value) {
                          context.ensureVisible();
                        }
                      },
                      isCurrentEpisode: false,
                    ),
                  ),
                  const SizedBox(width: 32),
                  Flexible(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TrackPickerRow(
                          streams: nextEpisode.mediaStreams,
                          onChanged: (streams) => onChanged?.call(nextEpisode.copyWith(mediaStreams: streams)),
                        ),
                        const SizedBox(height: 12),
                        if (nextEpisode.overview.summary.isNotEmpty)
                          SafeHtml.overview(
                            nextEpisode.overview.summary,
                            maxLength: _summaryLength,
                            textStyle: Theme.of(context).textTheme.titleMedium,
                          ),
                      ],
                    ),
                  ),
                ],
              );
            }
          },
        ),
      ],
    );
  }
}
