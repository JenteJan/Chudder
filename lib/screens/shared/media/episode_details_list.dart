import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/humanize_duration.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/theme_extensions.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/look_button.dart';

enum EpisodeDetailsViewType {
  /// The scrolling row the show page opens with.
  row(icon: IconsaxPlusBold.slider_horizontal),
  list(icon: IconsaxPlusBold.grid_6);

  const EpisodeDetailsViewType({required this.icon});

  String label(BuildContext context) => switch (this) {
        EpisodeDetailsViewType.row => context.localized.defaultLabel,
        EpisodeDetailsViewType.list => context.localized.list,
      };

  final IconData icon;
}

/// Picks which shape the episodes are in. Icon-only: it lives in a row's title,
/// next to a season picker that already carries the words.
class EpisodeViewTypeButton extends StatelessWidget {
  final EpisodeDetailsViewType current;
  final ValueChanged<EpisodeDetailsViewType> onChanged;
  const EpisodeViewTypeButton({required this.current, required this.onChanged, super.key});

  @override
  Widget build(BuildContext context) {
    // Joined choices in the look, each its own stop for the remote with the
    // look's focus mark; the segmented button had its outline taken away for
    // the look of it and with it the only ring it had.
    const values = EpisodeDetailsViewType.values;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: values.indexed.map((entry) {
        final (index, e) = entry;
        return LookButton(
          role: LookRole.segment,
          position: index == 0
              ? SegmentPosition.first
              : index == values.length - 1
                  ? SegmentPosition.last
                  : SegmentPosition.middle,
          selected: e == current,
          tooltip: e.label(context),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          onTap: () => onChanged(e),
          child: Icon(e.icon, size: 18),
        );
      }).toList(),
    );
  }
}

class EpisodeDetailsList extends ConsumerWidget {
  final List<EpisodeModel> episodes;
  final EdgeInsets? padding;

  /// Marked the way the episode row marks the one you are on.
  final EpisodeModel? selectedEpisode;

  /// Given, a tap selects the episode where it stands instead of opening it.
  final ValueChanged<EpisodeModel>? onEpisodeTap;

  /// What the play button on a still does; left out, it plays the episode.
  final ValueChanged<EpisodeModel>? onPlayEpisode;

  const EpisodeDetailsList({
    required this.episodes,
    this.padding,
    this.selectedEpisode,
    this.onEpisodeTap,
    this.onPlayEpisode,
    super.key,
  });

  void Function() _tap(BuildContext context, EpisodeModel episode) =>
      onEpisodeTap != null ? () => onEpisodeTap!(episode) : () => episode.navigateTo(context);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textStyle = Theme.of(context).textTheme.titleMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.65),
        );
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding,
      itemCount: episodes.length,
      itemBuilder: (context, index) {
        final episode = episodes[index];
        // As wide as a tile in the episode row, so the two views agree on how
        // big a still is and both follow the poster size setting.
        final stillWidth = horizontalListHeight(context, ref) * 1.76;
        List<Widget> children = [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: stillWidth),
            child: EpisodePoster(
              episode: episode,
              showLabel: false,
              actions: episode.generateActions(context, ref),
              onTap: _tap(context, episode),
              onPlay: onPlayEpisode != null
                  ? () => onPlayEpisode!(episode)
                  : () async {
                      await episode.play(context, ref);
                      if (context.mounted) context.refreshData();
                    },
              isCurrentEpisode: episode.id == selectedEpisode?.id,
            ),
          ),
          const SizedBox(width: 16, height: 16),
          Flexible(
            flex: 3,
            child: Row(
              mainAxisSize: MainAxisSize.max,
              children: [
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.max,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SelectableText(
                            episode.seasonEpisodeLabel(context.localized),
                            style: textStyle,
                          ),
                          if (episode.overview.runTime != null)
                            SelectableText(
                              " - ${episode.overview.runTime!.humanize!}",
                              style: textStyle,
                            ),
                        ],
                      ),
                      SelectableText(
                        episode.name,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      SelectableText(
                        episode.overview.summary,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ].addPadding(const EdgeInsets.symmetric(vertical: 4)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ];
        return LayoutBuilder(
          builder: (context, constraints) {
            return Padding(
              padding: const EdgeInsets.all(8.0),
              child: Card(
                color: episode.id == selectedEpisode?.id ? context.colors.primaryContainer : null,
                child: Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: constraints.maxWidth > 800
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: children,
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: children,
                        ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
