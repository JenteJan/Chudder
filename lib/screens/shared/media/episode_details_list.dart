import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/humanize_duration.dart';
import 'package:chudder/util/key_steering.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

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
class EpisodeViewTypeButton extends StatefulWidget {
  final EpisodeDetailsViewType current;
  final ValueChanged<EpisodeDetailsViewType> onChanged;
  const EpisodeViewTypeButton({required this.current, required this.onChanged, super.key});

  @override
  State<EpisodeViewTypeButton> createState() => _EpisodeViewTypeButtonState();
}

class _EpisodeViewTypeButtonState extends State<EpisodeViewTypeButton> {
  /// Set by a press made with the focus on the switch: the switch built for
  /// the new shape - on the show page a new one, in a new place - takes the
  /// focus on its choice. Without it a remote's focus went down with the
  /// shape it left, and the page dropped it at the top.
  ///
  /// Kept per page - by its route - so a page under it that follows the same
  /// setting, its switch built anew as well, cannot take it away.
  static final _carryFocus = Expando<bool>('episode view switch carries the focus');

  /// What [_carryFocus] is kept under: the page's route, while there is one.
  Object _page = _noPage;
  static final _noPage = Object();
  bool _dependenciesSeen = false;

  late final List<FocusNode> _nodes = [
    for (final type in EpisodeDetailsViewType.values) FocusNode(debugLabel: 'episode view ${type.name}'),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _page = ModalRoute.of(context) ?? _noPage;
    if (_dependenciesSeen) return;
    _dependenciesSeen = true;
    _takeCarriedFocus();
  }

  @override
  void didUpdateWidget(EpisodeViewTypeButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.current != widget.current) _takeCarriedFocus();
  }

  void _takeCarriedFocus() {
    if (_carryFocus[_page] != true) return;
    _carryFocus[_page] = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nodes[widget.current.index].requestFocus();
    });
  }

  void _pick(EpisodeDetailsViewType type) {
    if (type == widget.current) return;
    if (_nodes.any((node) => node.hasPrimaryFocus)) {
      final page = _page;
      _carryFocus[page] = true;
      // Let go again if nothing took it this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => _carryFocus[page] = null);
    }
    widget.onChanged(type);
  }

  @override
  void dispose() {
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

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
          focusNode: _nodes[index],
          role: LookRole.segment,
          position: index == 0
              ? SegmentPosition.first
              : index == values.length - 1
                  ? SegmentPosition.last
                  : SegmentPosition.middle,
          selected: e == widget.current,
          tooltip: e.label(context),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          onTap: () => _pick(e),
          child: Icon(e.icon, size: 18),
        );
      }).toList(),
    );
  }
}

/// A season's episodes as rows, as a sliver: only the rows near the screen
/// are built, so a long season costs no more to open than a short one. It
/// was a shrink-wrapped list inside the page's column, which built every row
/// of a hundred-episode season the moment the list view was picked.
class EpisodeDetailsList extends ConsumerWidget {
  final List<EpisodeModel> episodes;

  /// Round the rows; the page's margins.
  final EdgeInsets padding;

  /// Marked the way the episode row marks the one you are on.
  final EpisodeModel? selectedEpisode;

  /// Given, a tap selects the episode where it stands instead of opening it.
  final ValueChanged<EpisodeModel>? onEpisodeTap;

  /// What the play button on a still does; left out, it plays the episode.
  final ValueChanged<EpisodeModel>? onPlayEpisode;

  const EpisodeDetailsList({
    required this.episodes,
    this.padding = EdgeInsets.zero,
    this.selectedEpisode,
    this.onEpisodeTap,
    this.onPlayEpisode,
    super.key,
  });

  void Function() _tap(BuildContext context, EpisodeModel episode) =>
      onEpisodeTap != null ? () => onEpisodeTap!(episode) : () => episode.navigateTo(context);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // As the episode row blurs them: the ones after the one you are on, when
    // the setting asks for it and the season is not all watched.
    final blurUpcoming =
        ref.watch(clientSettingsProvider.select((value) => value.blurUpcomingEpisodes)) &&
        !episodes.every((episode) => episode.userData.played);
    final current = selectedEpisode != null
        ? episodes.indexWhere((episode) => episode.id == selectedEpisode!.id)
        : episodes.indexWhere((episode) => !episode.userData.played);
    // The player's episode list, as rows: a small still, the number and
    // title, how long, and two lines of what happens. It was a card per
    // episode with a still the width of a phone, three to a screen.
    final sides = EdgeInsets.only(left: padding.left, right: padding.right);
    return SliverPadding(
      padding: EdgeInsets.only(top: padding.top, bottom: padding.bottom),
      sliver: SliverList.builder(
        itemCount: episodes.length,
        itemBuilder: (context, index) {
          final episode = episodes[index];
          // Each row ends at the side bar, as the page's column does: rows
          // are built here one by one, outside that column's clip, which
          // measures from the page's edge - so the margins go inside it.
          return _RevealOnKeyFocus(
            child: DetailColumnClip(
              child: Padding(
                padding: sides,
                child: _EpisodeListRow(
                  episode: episode,
                  isCurrent: episode.id == selectedEpisode?.id,
                  blur: blurUpcoming && current >= 0 && index > current,
                  onTap: _tap(context, episode),
                  onPlay: onPlayEpisode != null
                      ? () => onPlayEpisode!(episode)
                      : () async {
                          await episode.play(context, ref);
                          if (context.mounted) context.refreshData();
                        },
                  onMore: () => showItemActionsSheet(context, ref, episode),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Walked onto with keys - the row or its play button - a row comes into view,
/// as a poster or a track does: rows further down are only built as they
/// near the screen, and the selection went on below its edge. A click leaves
/// the page where it is.
class _RevealOnKeyFocus extends StatelessWidget {
  const _RevealOnKeyFocus({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          if (focused && KeySteering.active) {
            context.ensureVisible();
          }
        },
        child: child,
      );
}

class _EpisodeListRow extends StatelessWidget {
  const _EpisodeListRow({
    required this.episode,
    required this.isCurrent,
    required this.blur,
    required this.onTap,
    required this.onPlay,
    required this.onMore,
  });

  final EpisodeModel episode;
  final bool isCurrent;
  final bool blur;
  final VoidCallback onTap;
  final VoidCallback onPlay;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final played = episode.userData.played;
    // No wider than a comfortable line: across a desktop page the play button
    // stood a screen's width from the title it plays.
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: LookButton(
                  role: LookRole.row,
                  selected: isCurrent,
                  onTap: onTap,
                  onLongPress: onMore,
                  onSecondaryTapDown: (_) => onMore(),
                  height: null,
                  padding: const EdgeInsets.all(8),
                  child: Builder(
                    builder: (context) {
                      // The row's own ink, as the player's rows take it.
                      final ink = DefaultTextStyle.of(context).style.color ?? colors.onSurface;
                      final muted = ink.withValues(alpha: 0.6 * ink.a);
                      final runTime = episode.overview.runTime?.humanize;
                      return Row(
                        children: [
                          PlayerPanelStill(
                            image: episode.images?.primary,
                            isCurrent: isCurrent,
                            played: played,
                            progress: episode.userData.progress,
                            blur: blur,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "${episode.episodeRange}. ${episode.name}",
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: played && !isCurrent ? muted : ink,
                                  ),
                                ),
                                if (runTime != null && runTime.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(runTime, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                                ],
                                if (episode.overview.summary.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  OverviewText(
                                    episode.overview.summary,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 4),
              LookIconButton(
                tooltip: context.localized.play(episode.name),
                onTap: onPlay,
                icon: const ChudderPlayIcon(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
