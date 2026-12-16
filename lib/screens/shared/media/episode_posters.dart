import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/sync/sync_provider_helpers.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/media/components/card_hover_controls.dart';
import 'package:chudder/screens/syncing/sync_button.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/focus_row.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/marquee_text.dart';
import 'package:chudder/widgets/shared/status_card.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';

/// The names to put on a season picker, by season number: the season's own
/// name when the show gave us one, and a numbered fallback when it did not.
Map<int, String> seasonNamesFor(
  AppLocalizations l10n,
  List<EpisodeModel> episodes,
  List<SeasonModel> seasons, {
  /// The grouping, when the caller has it already; grouping a long show is
  /// a sort of every episode, and this used to do it again for the names.
  Map<int, List<EpisodeModel>>? bySeason,
}) {
  return {
    for (final entry in (bySeason ?? episodes.episodesBySeason).entries)
      entry.key: seasonLabel(
        l10n,
        entry.key,
        name: seasons.firstWhereOrNull((element) => element.season == entry.key)?.name,
      ),
  };
}

/// The season dropdown, on its own so the episode row and the episode
/// grid/list can put the same control in their title.
class SeasonSelectionBox extends StatelessWidget {
  final List<EpisodeModel> episodes;
  final List<SeasonModel> seasons;
  final int? selectedSeason;
  final ValueChanged<int?> onSeasonChanged;
  const SeasonSelectionBox({
    required this.episodes,
    required this.seasons,
    required this.selectedSeason,
    required this.onSeasonChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final bySeason = episodes.episodesBySeason;
    final names = seasonNamesFor(context.localized, episodes, seasons, bySeason: bySeason);
    return EnumBox(
      current: selectedSeason != null
          ? names[selectedSeason!] ?? seasonLabel(context.localized, selectedSeason!)
          : context.localized.all,
      itemBuilder: (context) => [
        ItemActionButton(
          label: Text(context.localized.all),
          action: () => onSeasonChanged(null),
        ),
        ...bySeason.keys.map(
          (season) => ItemActionButton(
            label: Text(names[season] ?? seasonLabel(context.localized, season)),
            action: () => onSeasonChanged(season),
          ),
        )
      ],
    );
  }
}

class EpisodePosters extends ConsumerStatefulWidget {
  final List<EpisodeModel> episodes;
  final List<SeasonModel> seasons;
  final String? label;
  final VerticalDirection? titleActionsPosition;
  final ValueChanged<EpisodeModel> playEpisode;
  final EdgeInsets contentPadding;
  final EpisodeModel? selectedEpisode;
  final Function(VoidCallback action, EpisodeModel episodeModel)? onEpisodeTap;

  /// Whether a press on the picked episode plays it (see [onEpisodeTap]):
  /// then it wears the play glyph, so the second press is no surprise.
  final bool currentTapPlays;
  final Function(EpisodeModel selected)? onFocused;

  /// See [HorizontalList.revealAlignment].
  final double revealAlignment;

  /// Which season the row is narrowed to, null being all of them. Only read
  /// when [onSeasonChanged] is given; without one the row keeps its own.
  final int? selectedSeason;

  /// Given, the season picker reports upwards instead of filtering on its own,
  /// so a page can keep a season row and this row saying the same thing.
  final ValueChanged<int?>? onSeasonChanged;

  /// Put in the title ahead of the season picker.
  final List<Widget> leadingTitleActions;

  /// Put at the far end of the title, away from the name.
  final List<Widget> trailingTitleActions;

  const EpisodePosters({
    this.label,
    this.titleActionsPosition = VerticalDirection.up,
    required this.contentPadding,
    required this.playEpisode,
    required this.episodes,
    this.seasons = const [],
    this.onEpisodeTap,
    this.currentTapPlays = false,
    this.selectedEpisode,
    this.onFocused,
    this.revealAlignment = 0.5,
    this.selectedSeason,
    this.onSeasonChanged,
    this.leadingTitleActions = const [],
    this.trailingTitleActions = const [],
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _EpisodePosterState();
}

class _EpisodePosterState extends ConsumerState<EpisodePosters> {
  // The season of whatever you are looking at, falling back to next-up for
  // the screens that don't have a selected episode.
  late int? _ownSeason = widget.selectedSeason ?? widget.selectedEpisode?.season ?? widget.episodes.nextUp?.season;

  bool get _controlled => widget.onSeasonChanged != null;

  int? get selectedSeason => _controlled ? widget.selectedSeason : _ownSeason;

  void _setSeason(int? season) {
    if (_controlled) {
      widget.onSeasonChanged!(season);
    } else {
      setState(() => _ownSeason = season);
    }
  }

  final FocusNode seasonFocusNode = FocusNode();

  /// One hero tag per episode for the life of this row. A tag made in the
  /// item builder was a new one on every rebuild, so a poster that rebuilt
  /// between the tap and the page opening had a different tag by then and
  /// no flight began.
  final Map<String, UniqueKey> _heroTags = {};

  // The season's episodes and the grouping by season, each kept until the
  // list or the selection changes. Both are read several times per build,
  // and each read used to walk - and for the grouping, sort - every episode
  // of the show again.
  List<EpisodeModel>? _episodesSource;
  int? _episodesSeason;
  List<EpisodeModel>? _episodes;
  Map<int, List<EpisodeModel>>? _bySeason;

  List<EpisodeModel> get episodes {
    if (_episodes != null && identical(_episodesSource, widget.episodes) && _episodesSeason == selectedSeason) {
      return _episodes!;
    }
    _episodesSource = widget.episodes;
    _episodesSeason = selectedSeason;
    return _episodes = selectedSeason == null
        ? widget.episodes
        : widget.episodes.where((element) => element.season == selectedSeason).toList();
  }

  Map<int, List<EpisodeModel>> get episodesBySeason {
    if (_bySeason != null && identical(_episodesSource, widget.episodes)) return _bySeason!;
    // Reading [episodes] first keeps both caches keyed on the same list.
    episodes;
    return _bySeason = widget.episodes.episodesBySeason;
  }

  @override
  void dispose() {
    seasonFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final episodes = this.episodes;
    final episodesBySeason = this.episodesBySeason;
    // Where the row parks itself: on the episode being looked at when there is
    // one, so selecting a season brings that season's place into view, and on
    // next-up otherwise.
    final selectedIndex = widget.selectedEpisode == null
        ? -1
        : episodes.indexWhere((episode) => episode.id == widget.selectedEpisode!.id);
    final indexOfCurrent = selectedIndex >= 0
        ? selectedIndex
        : (episodes.nextUp != null ? episodes.indexOf(episodes.nextUp!) : 0).clamp(0, episodes.length);
    final allPlayed = episodes.allPlayed;

    final isDPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;

    final constructSeasonNames =
        seasonNamesFor(context.localized, widget.episodes, widget.seasons, bySeason: episodesBySeason);

    final hasSeasons = episodesBySeason.isNotEmpty && episodesBySeason.length > 1;
    // With no bar above the row (a d-pad's), the bar's far end - the show
    // page's row/list switch - comes along to the end of the row under it:
    // left out, a remote had no way to switch.
    final trailingBelow =
        isDPad && widget.titleActionsPosition == null ? widget.trailingTitleActions : const <Widget>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 16,
      children: [
        HorizontalList(
          label: widget.label,
          titleActionsPosition: widget.titleActionsPosition,
          onFocused: (index) {
            widget.onFocused?.call(episodes[index]);
          },
          revealAlignment: widget.revealAlignment,
          titleActions: [
            if (widget.leadingTitleActions.isNotEmpty) ...[
              const SizedBox(width: 16),
              ...widget.leadingTitleActions,
            ],
            if (!isDPad && hasSeasons) ...{
              const SizedBox(width: 16),
              SeasonSelectionBox(
                episodes: widget.episodes,
                seasons: widget.seasons,
                selectedSeason: selectedSeason,
                onSeasonChanged: _setSeason,
              )
            }
          ],
          trailingTitleActions: widget.trailingTitleActions,
          contentPadding: widget.contentPadding,
          startIndex: indexOfCurrent,
          items: episodes,
          itemBuilder: (context, index) {
            final episode = episodes[index];
            final tag = _heroTags.putIfAbsent(episode.id, UniqueKey.new);
            return EpisodePoster(
              episode: episode,
              heroTag: tag,
              blur: allPlayed ? false : indexOfCurrent < index,
              onTap: widget.onEpisodeTap != null
                  ? () {
                      widget.onEpisodeTap?.call(
                        () {
                          episode.navigateTo(context, tag: tag);
                        },
                        episode,
                      );
                    }
                  : () {
                      episode.navigateTo(context, tag: tag);
                    },
              onLongPress: () async {
                await showItemActionsSheet(context, ref, episode, actions: episode.generateActions(context, ref));
                context.refreshData();
              },
              onPlay: () => widget.playEpisode(episode),
              actions: episode.generateActions(context, ref),
              isCurrentEpisode: widget.selectedEpisode?.id == episode.id,
              tapPlays: widget.currentTapPlays && widget.selectedEpisode?.id == episode.id,
            );
          },
        ),
        if (isDPad && (hasSeasons || trailingBelow.isNotEmpty))
          FocusRow(
            focusNode: seasonFocusNode,
            child: Container(
              padding: widget.contentPadding,
              height: 40,
              child: Row(
                spacing: 8,
                children: [
                  if (hasSeasons)
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Builder(builder: (context) {
                            return Row(
                              children: [
                                ItemActionButton(
                                  selected: selectedSeason == null,
                                  label: Text(context.localized.all),
                                  action: () => _setSeason(null),
                                ),
                                ...episodesBySeason.entries.map(
                                  (e) => ItemActionButton(
                                    selected: selectedSeason == e.key,
                                    label: Text(constructSeasonNames[e.key] ?? seasonLabel(context.localized, e.key)),
                                    action: () => _setSeason(e.key),
                                  ),
                                ),
                              ]
                                  .groupButtons(
                                    context,
                                    useIcons: true,
                                    shouldPop: false,
                                  )
                                  .addInBetween(
                                    const SizedBox(width: 12),
                                  ),
                            );
                          }),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  ...trailingBelow,
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class EpisodePoster extends ConsumerStatefulWidget {
  final EpisodeModel episode;
  final bool showLabel;
  final Function()? onTap;
  final Function()? onLongPress;

  /// Plays the episode straight from its still: a button over it under a
  /// pointer, and a small one that is always there on touch, where nothing
  /// can hover. Without one the still has no play button.
  final Function()? onPlay;
  final bool blur;
  final List<ItemAction> actions;
  final Function(bool value)? onFocusChanged;
  final bool isCurrentEpisode;
  final Object? heroTag;

  /// A press on the still plays it (the picked episode on a show's page):
  /// the play glyph sits on it at all times, not only under the mouse.
  final bool tapPlays;

  const EpisodePoster({
    super.key,
    required this.episode,
    this.showLabel = true,
    this.onTap,
    this.onLongPress,
    this.onPlay,
    this.blur = false,
    required this.actions,
    this.onFocusChanged,
    this.isCurrentEpisode = false,
    this.heroTag,
    this.tapPlays = false,
  });

  @override
  ConsumerState<EpisodePoster> createState() => _EpisodePosterTileState();
}

class _EpisodePosterTileState extends ConsumerState<EpisodePoster> {
  final ValueNotifier<bool> _highlight = ValueNotifier(false);
  bool _hovered = false;
  bool _focused = false;

  EpisodeModel get episode => widget.episode;
  bool get showLabel => widget.showLabel;
  Function()? get onTap => widget.onTap;
  Function()? get onLongPress => widget.onLongPress;
  Function()? get onPlay => widget.onPlay;
  bool get blur => widget.blur;
  List<ItemAction> get actions => widget.actions;
  Function(bool value)? get onFocusChanged => widget.onFocusChanged;
  bool get isCurrentEpisode => widget.isCurrentEpisode;
  Object? get heroTag => widget.heroTag;

  void _updateHighlight() => _highlight.value = _hovered || _focused;

  @override
  void dispose() {
    _highlight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget placeHolder = Container(
      height: double.infinity,
      child: const Icon(Icons.local_movies_outlined),
    );
    bool episodeAvailable = episode.status == EpisodeStatus.available;
    final syncedDetails = ref.watch(syncedItemProvider(episode));
    final inputDevice = AdaptiveLayout.inputDeviceOf(context);
    final canPlay = onPlay != null && episodeAvailable;
    final tapPlays = widget.tapPlays && episodeAvailable;
    // Only the still lifts on a pad, from its foot, so the label under it
    // stays on the row's line instead of shifting with the card.
    return AspectRatio(
      aspectRatio: 1.76,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: FocusScale(
              highlight: _highlight,
              alignment: Alignment.bottomCenter,
              child: FocusButton(
                ringOnHover: true,
                borderRadius: lookCardRadius(context),
                onTap: onTap,
                onLongPress: onLongPress,
                onHover: (hovering) {
                  _hovered = hovering;
                  _updateHighlight();
                },
                onFocusChanged: (focused) {
                  _focused = focused;
                  _updateHighlight();
                  onFocusChanged?.call(focused);
                },
                onSecondaryTapDown: (details) async {
                  await showItemActionsSheet(context, ref, episode, actions: actions);
                },
                child: Hero(
                  tag: heroTag ?? UniqueKey(),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: lookCardRadius(context),
                      color: Theme.of(context).colorScheme.surfaceContainer,
                    ),
                    foregroundDecoration: isCurrentEpisode
                        ? lookCurrentCardDecoration(context)
                        : null,
                    child: FladderImage(
                      image: !episodeAvailable ? episode.parentImages?.primary : episode.images?.primary,
                      placeHolder: placeHolder,
                      blurOnly: !episodeAvailable
                          ? true
                          : ref.watch(clientSettingsProvider.select((value) => value.blurUpcomingEpisodes))
                              ? blur
                              : false,
                    ),
                  ),
                ),
                overlays: [
                  if (!episodeAvailable)
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Card(
                          color: episode.status.color,
                          elevation: 3,
                          child: Padding(
                            padding: const EdgeInsets.all(8.0),
                            child: Text(
                              episode.status.label(context.localized, episode.dateAired),
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Align(
                    alignment: Alignment.topRight,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        switch (syncedDetails) {
                          AsyncValue<SyncedItem?>(:final value) => Builder(
                              builder: (context) {
                                if (value == null) {
                                  return const SizedBox.shrink();
                                }
                                return StatusCard(
                                  child: SyncButton(item: episode, syncedItem: value),
                                );
                              },
                            ),
                        },
                        if (episode.userData.isFavourite)
                          const StatusCard(
                            color: kFavouriteRed,
                            child: Icon(
                              Icons.favorite_rounded,
                            ),
                          ),
                        if (episode.playedThrough)
                          StatusCard(
                            color: Theme.of(context).colorScheme.primary,
                            child: const Icon(
                              Icons.check_rounded,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (tapPlays)
                    ExcludeFocus(
                      child: Align(
                        alignment: Alignment.center,
                        child: CardHoverPlay(tooltip: context.localized.play(episode.name), onPressed: onTap),
                      ),
                    ),
                  if (canPlay && !tapPlays && inputDevice == InputDevice.touch)
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: CardHoverPlay(
                          tooltip: context.localized.play(episode.name),
                          iconSize: 20,
                          onPressed: onPlay,
                        ),
                      ),
                    ),
                  if ((episode.userData.progress) > 0)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: LinearProgressIndicator(
                        minHeight: 6,
                        backgroundColor: Colors.black.withValues(alpha: 0.75),
                        value: episode.userData.progress / 100,
                      ),
                    ),
                ],
                focusedOverlays: [
                  if (canPlay && !tapPlays && inputDevice == InputDevice.pointer)
                    ExcludeFocus(
                      child: Align(
                        alignment: Alignment.center,
                        child: CardHoverPlay(onPressed: onPlay),
                      ),
                    ),
                  if (inputDevice == InputDevice.pointer && actions.isNotEmpty)
                    ExcludeFocus(
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: CardHoverOptions(
                          onPressed: () => showItemActionsSheet(context, ref, episode, actions: actions),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (showLabel) ...{
            const SizedBox(height: 4),
            MarqueeText(
              episode.episodeLabel(context.localized),
              active: _highlight,
            ),
          }
        ],
      ),
    );
  }
}
