import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/humanize_duration.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

/// The episodes of the show [current] belongs to, as far as [queue] holds
/// them, in queue order.
///
/// Nothing is fetched: the queue is the whole show when playback started from
/// an episode, a season or the series - see [PlaybackModelHelper.collectQueue]
/// - and the playlist when it started from one. Only the current show's
/// episodes out of it, because a playlist that mixes shows would otherwise
/// put every show's season one on the same picker with nothing to tell them
/// apart. Empty when a film is playing.
///
/// In the show's own order, whatever order the queue plays them in: the panel
/// is for finding an episode, and a shuffled show's queue is in the queue
/// panel. Specials (season 0) go last, after the seasons.
List<EpisodeModel> browsableEpisodes(ItemBaseModel? current, List<ItemBaseModel> queue) {
  if (current is! EpisodeModel) return const [];
  final episodes = queue.whereType<EpisodeModel>().where((episode) => episode.parentId == current.parentId).toList();
  int season(EpisodeModel episode) => episode.season == 0 ? 1 << 30 : episode.season;
  mergeSort(
    episodes,
    compare: (a, b) {
      final bySeason = season(a).compareTo(season(b));
      return bySeason != 0 ? bySeason : a.episode.compareTo(b.episode);
    },
  );
  return episodes;
}

/// Whether there is a show to browse. One episode is nowhere to go.
///
/// Stops at the second one: it is asked at every change of what is playing,
/// and a long show's queue is not put in order only to be counted.
bool canBrowseEpisodes(PlaybackModel? model) {
  final current = model?.item;
  if (model == null || current is! EpisodeModel) return false;
  return model.queue.whereType<EpisodeModel>().where((episode) => episode.parentId == current.parentId).skip(1).isNotEmpty;
}

/// The show's episodes in a panel over the video, the way a streaming service
/// does it: the picture keeps playing, the panel slides in from the side (up
/// from the bottom when the phone is upright), and a tap on an episode swaps
/// what is playing. Nothing to open when [canBrowseEpisodes] says no.
Future<void> showPlayerEpisodes(BuildContext context, WidgetRef ref) {
  final model = ref.read(playBackModel);
  final current = model?.item;
  final episodes = browsableEpisodes(current, model?.queue ?? const []);
  if (current is! EpisodeModel || episodes.length < 2) return Future.value();

  return showPlayerSidePanel(
    context,
    builder: (context) => _EpisodePanel(episodes: episodes, currentEpisode: current),
  );
}

/// How tall one episode is in the list. Fixed, so the list can be opened at
/// the episode that is playing without laying out everything above it.
const double _tileExtent = 100;

/// The show's episodes as part of the page, under the picture on a phone held
/// upright. Nothing when there is no show to browse - see [canBrowseEpisodes].
class PlayerEpisodesInline extends ConsumerWidget {
  const PlayerEpisodesInline({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(playBackModel);
    final current = model?.item;
    final episodes = browsableEpisodes(current, model?.queue ?? const []);
    if (current is! EpisodeModel || episodes.length < 2) return const SizedBox.shrink();
    // Keyed by the episode, so moving to the next one opens on it again.
    return _EpisodePanel(key: ValueKey(current.id), episodes: episodes, currentEpisode: current, embedded: true);
  }
}

class _EpisodePanel extends ConsumerStatefulWidget {
  final List<EpisodeModel> episodes;
  final EpisodeModel currentEpisode;

  const _EpisodePanel({required this.episodes, required this.currentEpisode, this.embedded = false, super.key});

  /// Part of the page - under the picture on a phone held upright - rather
  /// than a panel over it: no frame, no close button, and picking an episode
  /// leaves the page where it is.
  final bool embedded;

  @override
  ConsumerState<_EpisodePanel> createState() => _EpisodePanelState();
}

class _EpisodePanelState extends ConsumerState<_EpisodePanel> {
  late final Map<int, List<EpisodeModel>> _bySeason = widget.episodes.episodesBySeason;
  late final int _currentIndex = widget.episodes.indexWhere((episode) => episode.id == widget.currentEpisode.id);

  /// The season on show, null being the whole run. Opens on the one that is
  /// playing: that is where the next episode is.
  late int? _season = widget.currentEpisode.season;

  late final ScrollController _scroll = ScrollController(initialScrollOffset: _offsetOfCurrent(_visible));

  /// One node per episode for the life of the panel, so the selection can be
  /// put on a given episode after the list has been re-parked on it.
  final Map<String, FocusNode> _tileNodes = {};

  /// The pill of the season on show, for up from the top of the list.
  final FocusNode _selectedChip = FocusNode(debugLabel: 'Selected season');

  FocusNode _nodeFor(EpisodeModel episode) =>
      _tileNodes.putIfAbsent(episode.id, () => FocusNode(debugLabel: episode.id));

  List<EpisodeModel> get _visible => _season == null ? widget.episodes : (_bySeason[_season] ?? const []);

  /// The pills' order: the whole run first, then the seasons.
  List<int?> get _seasonOrder => [null, ..._bySeason.keys];

  /// Where to open the list so the playing episode sits one row down from the
  /// top - what came before for context, what comes next in view.
  double _offsetOfCurrent(List<EpisodeModel> episodes) {
    final index = episodes.indexWhere((episode) => episode.id == widget.currentEpisode.id);
    return math.max(0, (index - 1) * _tileExtent);
  }

  /// Shows [season] and re-parks the list. With [moveFocus] the selection
  /// goes with it - onto the playing episode when it is in this season, and
  /// the season's first otherwise - because the tile that held it is gone.
  void _setSeason(int? season, {bool moveFocus = false}) {
    if (season == _season) return;
    setState(() => _season = season);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final episodes = _visible;
      _scroll.jumpTo(_offsetOfCurrent(episodes).clamp(0, _scroll.position.maxScrollExtent));
      if (!moveFocus || episodes.isEmpty) return;
      // Once more round: the jump builds the tiles at the new offset, and a
      // node only takes the selection once its tile is built.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = episodes.firstWhere((e) => e.id == widget.currentEpisode.id, orElse: () => episodes.first);
        final node = _nodeFor(target);
        if (node.context != null) node.requestFocus();
      });
    });
  }

  /// Left and right in the list step through the pills, so a remote does not
  /// have to climb out of the episodes to get to the next season.
  KeyEventResult _stepSeason(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // Up from the first episode is the season it belongs to, in one press:
    // left to the list's own search, it could spend the first press on
    // scrolling and look as though nothing happened.
    if (event.logicalKey == LogicalKeyboardKey.arrowUp && _bySeason.length > 1) {
      final first = _visible.firstOrNull;
      if (first != null && _nodeFor(first).hasPrimaryFocus && _selectedChip.context != null) {
        _selectedChip.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final int delta;
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      delta = -1;
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      delta = 1;
    } else {
      return KeyEventResult.ignored;
    }
    final order = _seasonOrder;
    final next = (order.indexOf(_season) + delta).clamp(0, order.length - 1);
    _setSeason(order[next], moveFocus: true);
    // Taken even at the ends: letting it through would send the selection
    // off sideways to wherever traversal finds, which is nowhere useful.
    return KeyEventResult.handled;
  }

  void _select(EpisodeModel episode) {
    // Read ahead of the pop: the panel and its ref are on the way out after it.
    final helper = ref.read(playbackModelHelper);
    if (!widget.embedded) Navigator.of(context).pop();
    if (episode.id == widget.currentEpisode.id) return;
    helper.loadNewVideo(episode);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _selectedChip.dispose();
    for (final node in _tileNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final episodes = _visible;
    final blurUpcoming =
        ref.watch(clientSettingsProvider.select((value) => value.blurUpcomingEpisodes)) && !widget.episodes.allPlayed;
    final isDPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final seasonNames = seasonNamesFor(context.localized, widget.episodes, const [], bySeason: _bySeason);

    final header = PlayerSidePanelHeader(
      title: widget.currentEpisode.seriesName ?? widget.currentEpisode.name,
      // No counts: the season chips and the list say it (as the queue has none).
      subtitle: '',
      showClose: !widget.embedded,
    );
    final chips = [
      if (_bySeason.length > 1)
        _SeasonChips(names: seasonNames, selected: _season, selectedNode: _selectedChip, onSelected: _setSeason),
    ];
    final list = Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _stepSeason,
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemExtent: _tileExtent,
          itemCount: episodes.length,
          itemBuilder: (context, index) {
            final episode = episodes[index];
            final isCurrent = episode.id == widget.currentEpisode.id;
            final position = _season == null ? index : widget.episodes.indexOf(episode);
            return _EpisodeTile(
              episode: episode,
              focusNode: _nodeFor(episode),
              isCurrent: isCurrent,
              blur: blurUpcoming && position > _currentIndex,
              // A remote opens on the episode that is playing rather
              // than on the close button.
              autoFocus: isCurrent && isDPad,
              onTap: () => _select(episode),
              onMore: () => showItemActionsSheet(
                context,
                ref,
                episode,
                actions: episode.generateActions(context, ref, exclude: {ItemActions.play}),
              ),
            );
          },
        ),
      );
    if (widget.embedded) {
      final hairline = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [header, ...chips, Divider(height: 1, color: hairline), Expanded(child: list)],
      );
    }
    return PlayerSidePanel(header: header, belowHeader: chips, child: list);
  }
}

/// One pill per season, and one for the whole run, in a row that scrolls
/// when a long show has more of them than fit.
class _SeasonChips extends StatelessWidget {
  final Map<int, String> names;
  final int? selected;
  final ValueChanged<int?> onSelected;

  /// Worn by the selected pill.
  final FocusNode selectedNode;

  const _SeasonChips({
    required this.names,
    required this.selected,
    required this.selectedNode,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Row(
        spacing: 8,
        children: [
          _Chip(
            label: context.localized.all,
            selected: selected == null,
            focusNode: selected == null ? selectedNode : null,
            onTap: () => onSelected(null),
          ),
          for (final entry in names.entries)
            _Chip(
              label: entry.value,
              selected: selected == entry.key,
              focusNode: selected == entry.key ? selectedNode : null,
              onTap: () => onSelected(entry.key),
            ),
        ],
      ),
    );
  }
}

class _Chip extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  const _Chip({required this.label, required this.selected, required this.onTap, this.focusNode});

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  @override
  void didUpdateWidget(_Chip oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Selected from the list rather than by a tap on it - see
    // [_EpisodePanelState._stepSeason] - it may be off the end of the row.
    if (widget.selected && !oldWidget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          alignment: 0.5,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // The app's one chip, as every season and filter is.
    return LookChip(
      // Keyed by the node it wears: FocusButton takes its node once, and the
      // selected pill's node moves with the selection.
      key: widget.focusNode == null ? null : ValueKey(widget.focusNode),
      selected: widget.selected,
      focusNode: widget.focusNode,
      onTap: widget.onTap,
      label: Text(widget.label),
    );
  }
}

/// A still, the name, the length and a line or two of what happens - with
/// how far along it is under the still, and the one that is playing marked.
class _EpisodeTile extends ConsumerWidget {
  final EpisodeModel episode;
  final FocusNode focusNode;
  final bool isCurrent;
  final bool blur;
  final bool autoFocus;
  final VoidCallback onTap;
  final VoidCallback onMore;

  const _EpisodeTile({
    required this.episode,
    required this.focusNode,
    required this.isCurrent,
    required this.blur,
    required this.autoFocus,
    required this.onTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final played = episode.userData.played;
    final progress = episode.userData.progress;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      // The look's row, the one playing as its selected one. A wash on hover,
      // as the queue's and the pickers' rows have, not a darkening.
      child: LookButton(
        role: LookRole.row,
        selected: isCurrent,
        focusNode: focusNode,
        autofocus: autoFocus,
        onTap: onTap,
        onLongPress: onMore,
        onSecondaryTapDown: (_) => onMore(),
        height: null,
        padding: const EdgeInsets.all(8),
        child: Builder(builder: (context) {
          // The words take the row's colour from the look - dark on a lit
          // spotlight row - in their own strengths of it.
          final ink = DefaultTextStyle.of(context).style.color ?? colors.onSurface;
          final lit = lookButtonLit(context);
          final muted = ink.withValues(alpha: 0.6 * ink.a);
          final meta = isCurrent
              ? Text(
                  context.localized.nowPlaying,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: lit ? ink : colors.primary, fontWeight: FontWeight.w600),
                )
              : switch (episode.overview.runTime?.humanize) {
                  // None: no empty line under the title, which then sat
                  // above the middle of its still.
                  final String runTime when runTime.isNotEmpty =>
                    Text(runTime, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                  _ => null,
                };
          return Row(
            children: [
              PlayerPanelStill(
                image: episode.images?.primary,
                isCurrent: isCurrent,
                played: played,
                progress: progress,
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
                    if (meta != null) ...[const SizedBox(height: 2), meta],
                    if (episode.overview.summary.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      OverviewText(
                        episode.overview.summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: ink.withValues(alpha: 0.6 * ink.a)),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}
