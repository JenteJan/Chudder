import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';

import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/screens/video_player/components/remember_languages_prompt.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/widgets/shared/offline_empty_state.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/season_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/providers/items/series_details_provider.dart';
import 'package:chudder/providers/items/series_next_up_provider.dart';
import 'package:chudder/providers/items/shown_details_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/providers/external_ratings_provider.dart';
import 'package:chudder/screens/details_screens/components/detail_poster.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/details_screens/components/media_stream_information.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/details_screens/components/ratings_row.dart';
import 'package:chudder/screens/seerr/widgets/seerr_poster_row.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/media/chapter_row.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/episode_details_list.dart';
import 'package:chudder/screens/shared/media/episode_posters.dart';
import 'package:chudder/screens/shared/media/expanding_text.dart';
import 'package:chudder/screens/shared/media/people_row.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/screens/shared/media/season_row.dart';
import 'package:chudder/screens/shared/media/special_features_row.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/util/favourite_prompt.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/people_extension.dart';
import 'package:chudder/util/router_extension.dart';
import 'package:chudder/widgets/shared/subtle_icon_button.dart';
import 'package:chudder/util/studio_navigation.dart';
import 'package:chudder/widgets/shared/defer_until_settled.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/shimmer.dart';
import 'package:chudder/widgets/shared/shimmer_poster_row.dart';
import 'package:chudder/widgets/shared/sliver_swipe_pages.dart';
import 'package:chudder/util/same.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';

/// How long the swapping half of the header takes to cross over. Short enough
/// to read as instant, long enough that the page does not appear to jump.
const _swapDuration = Duration(milliseconds: 180);

/// The whole of a show on one page: the series, its seasons and every episode.
///
/// A season is a filter over the episode row and an episode is a selection
/// within it, so moving between them changes the information on screen without
/// touching the navigator or the network — everything is already in
/// [seriesDetailsProvider], which fetches the show in one pass.
///
/// It accepts a series, a season or an episode, because all three are things
/// the rest of the app links to; whichever arrives only decides what is
/// selected when the page opens.
class ShowDetailScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  const ShowDetailScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ShowDetailScreenState();
}

class _ShowDetailScreenState extends ConsumerState<ShowDetailScreen> {
  /// The show this page is, whichever of its parts we were handed.
  late final String seriesId = switch (widget.item) {
    SeriesModel series => series.id,
    SeasonModel season => season.showId,
    EpisodeModel episode => episode.parentId ?? episode.id,
    final item => item.parentId ?? item.id,
  };

  /// Held by id rather than by model so a refresh — after playing something,
  /// say — hands the header the new progress instead of a stale copy.
  late String? selectedEpisodeId = switch (widget.item) {
    EpisodeModel episode => episode.id,
    _ => null,
  };

  /// null is every season at once, the way the episode row has always meant it.
  late int? selectedSeason = switch (widget.item) {
    EpisodeModel episode => episode.season,
    SeasonModel season => season.season,
    _ => null,
  };

  /// Whether "all seasons" is something that was asked for or only where we
  /// started. Until it is asked for, the row opens on the season next-up is in
  /// — which is the season the show is at, and what the series page has always
  /// shown — and next-up is not known until the show has been fetched.
  late bool seasonChosen = selectedSeason != null;

  /// Whether the show is still on its way. Drives the placeholders, which is
  /// the whole reason it is worth tracking: the rows have to hold their space
  /// before there is anything to put in them.
  bool loading = true;

  /// What was last chosen in the version, audio and subtitle pickers, and for
  /// which episode. Held here as well as in the provider because the header
  /// reads whichever copy of the episode is fullest at the time, and that copy
  /// changes underneath it as fetches land.
  MediaStreamsModel? _streamChoice;
  String? _streamChoiceFor;

  void _chooseStreams(EpisodeModel episode, MediaStreamsModel streams) {
    final before = languagesOf(episode.mediaStreams);
    setState(() {
      _streamChoice = streams;
      _streamChoiceFor = episode.id;
    });
    ref.read(providerId.notifier).updateEpisodeInfo(episode.copyWith(mediaStreams: streams));
    // A language picked here for one episode is likely wanted for the show.
    final after = languagesOf(streams);
    if (after == null || after == before) return;
    askToRememberLanguages(
      context,
      ProviderScope.containerOf(context, listen: false),
      LanguageScope(id: seriesId, name: episode.seriesName ?? episode.name, kind: LanguageScopeKind.series),
      after,
    );
  }

  StateNotifierProvider<SeriesDetailViewNotifier, SeriesModel?> get providerId =>
      seriesDetailsProvider(seriesId);

  /// What the page paints until the provider has something.
  ///
  /// Whatever we were handed already carries the show's name and artwork, so
  /// there is no reason for the page to start as placeholders — and a reason
  /// for it not to: the poster that was tapped is flying towards the one in
  /// the header, and a hero looks for its far end on the first frame. A page
  /// that starts as a skeleton has nothing there to be found.
  ///
  /// Kept here rather than pushed into the provider: writing a provider from
  /// initState is writing it while the tree is building, which Riverpod
  /// refuses. The provider is handed the same seed by [_fetch], which applies
  /// it once the build is over.
  ///
  /// Carries the next-up episode too when the poster was hovered on the way
  /// in — see [seriesNextUpProvider] — so the play button names an episode on
  /// the frame the page is built rather than a request later.
  late final SeriesModel? _seed = _buildSeed();

  SeriesModel? _buildSeed() {
    final cache = ref.read(seriesNextUpProvider);
    // This page as it was when it was last open, episodes and all. The next-up
    // episode's own copy goes with it only while it still is the next one.
    final shown = ref.read(shownDetailsProvider).show(seriesId);
    if (shown != null) {
      final next = cache.of(seriesId);
      return next != null && next.id == shown.nextUp?.id ? shown.copyWith(selectedEpisode: next) : shown;
    }
    // The show from the cache before whatever handed us the page: an episode
    // knows the show's name and poster, the cache knows its genres and its
    // overview too, and the header is complete on the first frame either way.
    final show = cache.showOf(seriesId) ?? _seedShow();
    final prefetched = cache.of(seriesId);
    if (show == null || prefetched == null) return show;
    return show.copyWith(selectedEpisode: prefetched);
  }

  @override
  void initState() {
    super.initState();
    // Opened from a show's own poster, everything the header still needs is
    // behind this one call — the episode the play button names, the streams the
    // language pickers list. Waiting for the pull-to-refresh indicator to
    // trigger it costs a frame and the indicator's own start-up before the
    // request has even left, which is the whole of the difference between this
    // and a page opened from an episode, where nothing had to be asked at all.
    //
    // Held from here, not only from build: the provider is autoDispose, and
    // between this read and the first build's watch nothing else need be
    // listening. When a second State of this page took over - a rebuilt route,
    // a cold-start restore - the instance the fetch was filling was disposed
    // under it, and the visible page watched a fresh, empty one that nobody
    // would ever fill: placeholders until you left and came back.
    ref.listenManual(providerId, (_, _) {});
    ref.listenManual(playbackStoppedProvider, (_, next) => _onPlaybackStopped(next));
    _fetch();
  }

  /// An episode of this show was just played: the page moves on to whatever
  /// comes next, the way it opens on it. It used to stay on the episode just
  /// watched, so coming back from the player the play button offered the same
  /// one again.
  ///
  /// Worked out here rather than asked of the server: the stop has already
  /// been folded into the episode list (see [userDataUpdatesProvider]), and
  /// that list is what next-up is read from when the page opens as well.
  void _onPlaybackStopped(PlaybackStopped? stopped) {
    final episode = stopped?.item;
    if (episode is! EpisodeModel || (episode.parentId ?? episode.id) != seriesId) return;
    final next = details?.nextUp;
    if (next == null || !mounted) return;
    setState(() {
      selectedEpisodeId = next.id;
      if (seasonChosen && selectedSeason != null) selectedSeason = next.season;
      if (_streamChoiceFor != next.id) {
        _streamChoice = null;
        _streamChoiceFor = null;
      }
    });
  }

  /// A stand-in for the show, built from whichever of its parts opened the page.
  ///
  /// Deliberately bare — a name, the artwork, and nothing claimed about the
  /// show that is not actually known. The real thing replaces it within about a
  /// tenth of a second; anything invented to fill the gap would be visible for
  /// exactly that long and then change under the reader.
  SeriesModel? _seedShow() {
    final item = widget.item;
    if (item is SeriesModel) return item;

    final (String name, ImagesData? images) = switch (item) {
      EpisodeModel episode => (episode.seriesName ?? "", episode.parentImages),
      SeasonModel season => (season.seriesName, season.parentImages),
      _ => ("", null),
    };
    if (images == null && name.isEmpty) return null;

    return SeriesModel(
      name: name,
      id: seriesId,
      overview: const OverviewModel(),
      parentId: null,
      playlistId: null,
      images: images,
      childCount: null,
      primaryRatio: null,
      userData: const UserData(),
      originalTitle: "",
      sortName: "",
      status: "",
    );
  }

  SeriesModel? get details => ref.read(providerId);

  /// "3 seasons, 24 episodes, Ended": the shape of the show in a few words,
  /// for the line under its title. Only what is actually known.
  List<String> _showFacts(BuildContext context, SeriesModel show, List<EpisodeModel> episodes) {
    final seasonCount = show.seasons?.length ?? episodes.episodesBySeason.length;
    final episodeCount = episodes.isNotEmpty ? episodes.length : (show.childCount ?? 0);
    final status = switch (show.status.toLowerCase()) {
      'continuing' => context.localized.seriesStatusContinuing,
      'ended' => context.localized.seriesStatusEnded,
      _ => null,
    };
    return [
      if (seasonCount > 0 && episodeCount > 0) context.localized.seasonEpisodeCount(seasonCount, episodeCount),
      ?status,
    ];
  }

  /// The fetch currently in flight, so the two things that ask for one — this
  /// page opening, and the refresh indicator starting itself — join the same
  /// request instead of making two of it.
  Future<void>? _inFlight;

  Future<void> _fetch() {
    final existing = _inFlight;
    if (existing != null) return existing;

    final future =
        ref.read(providerId.notifier).fetchDetails(seriesId, seed: _seed).then<void>((_) {}).whenComplete(() {
      _inFlight = null;
      if (mounted) setState(() => loading = false);
    });

    _inFlight = future;
    return future;
  }

  /// Played or marked, the episodes say so themselves, and only which one comes
  /// next is asked for.
  late final WatchedRefresh _watched = WatchedRefresh(
    current: () => mounted && ref.read(providerId.notifier).current,
    afterMark: (item) async {
      if (item is EpisodeModel && mounted) await ref.read(providerId.notifier).refreshNextUp();
    },
    afterPlaying: () => ref.read(providerId.notifier).refreshAfterPlaying(),
  );

  /// Runs [play], which refreshes the page once the player is left. Not every
  /// way out of it does - a player that was only minimized is brought back
  /// without - and then a page that is behind, or that something was cast
  /// from, still has its refresh.
  Future<void> _playing(Future<void> Function() play) async {
    final fetches = ref.read(providerId.notifier).fetchCount;
    await play();
    if (!mounted) return;
    final shows = ref.read(providerId.notifier);
    if (shows.fetchCount == fetches && !shows.current) await _refresh();
  }

  Future<void> _refresh() {
    if (_inFlight == null && !loading && mounted) setState(() => loading = true);
    return _fetch();
  }

  /// Chapters and an episode's own cast are not in the show-wide fetch — see
  /// [SeriesDetailViewNotifier.ensureEpisodeDetails]. Asked for as soon as we
  /// know which episode the header is on, which includes next-up, so the
  /// common case has them before anyone picks anything.
  void _ensureEpisodeDetails(String? episodeId) {
    if (episodeId == null) return;
    // No guard here any more. The provider decides, on what the episode is
    // actually missing - a guard on this side once meant that an episode asked
    // about early, and then replaced by a thinner copy, was never asked about
    // again.
    Future.microtask(() {
      if (mounted) ref.read(providerId.notifier).ensureEpisodeDetails(episodeId);
    });
  }

  /// Selecting is what tapping an episode does now. Tapping the one that is
  /// already selected leaves it selected: a second tap used to undo the first,
  /// which read as the page losing what you had just chosen. The way back to
  /// the show's own overview is the show's title above, which passes null.
  void _selectEpisode(EpisodeModel? episode) {
    setState(() {
      // Deliberately leaves the season filter alone: narrowing the row you
      // just tapped in, out from under you, is not what the tap asked for.
      selectedEpisodeId = episode?.id;
      if (_streamChoiceFor != selectedEpisodeId) {
        _streamChoice = null;
        _streamChoiceFor = null;
      }
    });
  }

  /// A season used to be a page of its own; it is a filter now, and picking one
  /// lands on the episode you would have opened it for.
  void _selectSeason(int? season) {
    setState(() {
      selectedSeason = season;
      seasonChosen = true;
      if (season == null) {
        selectedEpisodeId = null;
        return;
      }
      final inSeason = details?.availableEpisodes?.where((episode) => episode.season == season).toList() ?? [];
      selectedEpisodeId = (inSeason.nextUp ?? inSeason.firstOrNull)?.id;
    });
  }

  @override
  Widget build(BuildContext context) {
    // The provider is handed the seed a moment after the page has drawn it,
    // which is nothing to build the page again for.
    final details = ref.watch(providerId.select((value) => Same(value ?? _seed))).value;
    // Subtitle files changed in the player on top of this page: list what is
    // there now, not what was.
    ref.listen(subtitleChangeProvider, (_, next) {
      final id = details?.id;
      if (next != null && id != null && next.concerns(id)) _fetch();
    });
    final wrapAlignment =
        AdaptiveLayout.viewSizeOf(context) != ViewSize.phone ? WrapAlignment.start : WrapAlignment.center;

    final allEpisodes = details?.availableEpisodes ?? const <EpisodeModel>[];

    // The shape the season row will have, so its placeholder reserves exactly
    // that.
    final seasonMetrics = posterCardMetrics(context, ref, artRatio: 2 / 3, maxLines: 1);

    // And the shape of a row of faces, for the guest cast's placeholder. The
    // same numbers [PeopleRow] measures itself with.
    final castMetrics = posterCardMetrics(context, ref, artRatio: 1, maxLines: 2);

    // The episode we were handed is a complete one — whatever offered it, a
    // next-up card or a search result, fetched it with its streams and its
    // overview. The show's own fetch brings back a thinner copy of the same
    // episode, so where the two overlap the fuller one wins.
    //
    // Without this the page went backwards a moment after it opened: the
    // header appeared with the episode's title, rating and language buttons,
    // and then the list arrived and took them all away again until the
    // per-episode request had been and gone.
    final handedEpisode = widget.item is EpisodeModel ? widget.item as EpisodeModel : null;

    // Copies of the same episode that were fetched with their streams: the one
    // that opened the page, and the single early one the show page asks for
    // before the episode list. The list itself is fetched without streams, so
    // when it lands it is thinner than what the header is already showing —
    // and without this the language pickers went blank the moment it did.
    final richer = [handedEpisode, details?.selectedEpisode].nonNulls;

    EpisodeModel? fullest(EpisodeModel? episode) {
      if (episode == null || episode.mediaStreams.versionStreams.isNotEmpty) return episode;
      // Only ever fills in the same episode. Standing in for a different one
      // would put the wrong streams behind the right title.
      final fuller = richer.firstWhereOrNull(
        (candidate) => candidate.id == episode.id && candidate.mediaStreams.versionStreams.isNotEmpty,
      );
      if (fuller == null) return episode;
      return episode.copyWith(
        mediaStreams: fuller.mediaStreams,
        chapters: episode.chapters.isEmpty ? fuller.chapters : episode.chapters,
      );
    }

    // Found in the list once it is here, and taken from what opened the page
    // until then — so an episode page is an episode page from its first frame,
    // rather than a show page that turns into one.
    final selectedEpisode = selectedEpisodeId == null
        ? null
        : fullest(allEpisodes.firstWhereOrNull((episode) => episode.id == selectedEpisodeId)) ??
            (handedEpisode?.id == selectedEpisodeId ? handedEpisode : null);

    // The play button follows next-up until you pick something, exactly as the
    // series page always has; the rest of the header only leaves the series
    // behind once there is a selection to leave it for.
    // In order of authority: what you picked, what the episode list says is
    // next, the early stand-in fetched on its own for exactly this moment, and
    // finally whatever handed us the page.
    // Worked out from every episode there is, so once for the page.
    final nextUp = details?.nextUp;
    final baseHeaderEpisode = selectedEpisode ?? fullest(nextUp) ?? details?.selectedEpisode ?? handedEpisode;

    // Whatever was last chosen in the pickers, laid over whichever copy of the
    // episode the header is reading. The provider is told as well, but the
    // header must not wait for that to come back around to it — nor lose the
    // choice when a fetch swaps the copy underneath.
    final headerEpisode = baseHeaderEpisode != null && _streamChoice != null && _streamChoiceFor == baseHeaderEpisode.id
        ? baseHeaderEpisode.copyWith(mediaStreams: _streamChoice!)
        : baseHeaderEpisode;
    final focused = selectedEpisode != null;

    _ensureEpisodeDetails(headerEpisode?.id);

    // Whether that request is still out. What comes back with it - the
    // chapters, the stream pickers, the guest cast - holds its space until it
    // lands rather than appearing into a page that has already been read.
    final episodeFilling = ref.read(providerId.notifier).episodeStillFilling(headerEpisode?.id);

    // What the play button acts on: the episode when there is one, the show
    // itself before the episode list has arrived. Null only on a bare link,
    // where there is nothing to show yet and the page is placeholders anyway.
    final ItemBaseModel? playTarget = headerEpisode ?? details;

    final activeSeason = seasonChosen ? selectedSeason : nextUp?.season;

    // What the rating sites know about the show, for the links row.
    final ratingsRequest = details == null ? null : RatingsRow.requestFor(details);
    final externalRatings =
        ratingsRequest == null ? null : ref.watch(externalRatingsProvider(ratingsRequest)).value;
    final externalLinks = details?.externalLinks(ratings: externalRatings) ?? const [];
    final seasonEpisodes =
        activeSeason == null ? allEpisodes : allEpisodes.where((e) => e.season == activeSeason).toList();

    // A season picked - opened from a season, or chosen in the row - with no
    // episode in hand: the header names the season and counts its episodes,
    // so a season's page says which season it is.
    final pickedSeason = !focused && seasonChosen && selectedSeason != null
        ? details?.seasons?.firstWhereOrNull((season) => season.season == selectedSeason)
        : null;

    // The season that opened the page, until the show's own list of seasons
    // can say which one is picked: its name is what the line under the title
    // will read, and a line that turns up a moment late moves the page.
    final handedSeason = widget.item is SeasonModel && !focused && seasonChosen
        ? (widget.item as SeasonModel).season == selectedSeason
            ? widget.item as SeasonModel
            : null
        : null;
    final seasonLine = pickedSeason?.name ?? handedSeason?.name;

    // Facts the line under the title will carry once the show is here, held
    // open by stand-ins of about their width until then - see
    // [OverviewHeader.pendingFacts]. A page opened from a season or an
    // episode starts from a bare stand-in for the show, with none of them.
    final pendingFacts = !loading || details == null
        ? null
        : MetadataStandIns(
            officialRating: 'TV-14',
            productionYear: focused ? null : '2000',
            runTime: focused ? null : const Duration(minutes: 45),
            quality: '1080p SDR',
            // The whole list as it will be: the count waits on the episodes
            // even when the show's status is already known.
            infoLabels: focused
                ? const []
                : seasonLine != null
                    ? [context.localized.detailsEpisodeCount(10)]
                    : [
                        context.localized.seasonEpisodeCount(3, 24),
                        switch (_showFacts(context, details, allEpisodes)) {
                          [] => context.localized.seriesStatusContinuing,
                          final known => known.last,
                        },
                      ],
          );

    // What the top-right menu and the download button act on: the episode when
    // you are looking at one, the show otherwise.
    final actionItem = selectedEpisode ?? details;

    return DetailScaffold(
      label: details?.name ?? widget.item.name,
      windowTitle: (selectedEpisode ?? details)?.windowTitle(context.localized),
      // Falls back to whatever opened the page, so the artwork the flight from
      // the poster is heading for exists before the show has been fetched.
      item: actionItem ?? widget.item,
      // The show, whichever episode is selected: editing artwork from up here
      // kept landing on the episode. The episode's own row and the header's
      // buttons still act on the episode, and the editor opened from here
      // can be switched to any season or episode.
      actions: (context) => details?.generateActions(
        context,
        ref,
        exclude: {
          ItemActions.play,
          ItemActions.playFromStart,
          ItemActions.details,
          // Both would land back on this page.
          ItemActions.openShow,
          ItemActions.openParent,
        },
        onDeleteSuccesFully: (item) {
          if (context.mounted) {
            context.router.popBack();
          }
        },
      ),
      onRefresh: _refresh,
      watched: _watched,
      // A new episode goes into its season, a new season into the show.
      liveIds: () => [seriesId, ...?details?.editTargets.map((item) => item.id)],
      liveRefresh: _fetch,
      backDrops: details?.images,
      content: (detailsContext, padding) => details == null
          // Nothing to go on and nothing on the device: offline that is the
          // answer, not a load still under way, and the skeleton stood there
          // for good.
          ? (!loading && ref.watch(offlineStateProvider)
              ? Padding(padding: padding, child: const OfflineEmptyState())
              : _ShowSkeleton(padding: padding))
          // The header and the summary; the episodes and the rows under them
          // follow as [DetailScaffold.slivers], half a section's gap below.
          : Padding(
              padding: const EdgeInsets.only(bottom: sectionSpacing / 2),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OverviewHeader(
                    name: details.name,
                    image: details.images,
                    // The season's own poster on a season, when it has one.
                    poster: DetailPoster.fitsBeside(context)
                        ? DetailPoster(item: details, image: pickedSeason?.images?.primary)
                        : null,
                    // The episode once we know which one, and the show itself
                    // until then — opened from a show's own poster there is no
                    // episode in hand and the list takes a moment, and a play
                    // button that turns up after the page has been read is a
                    // play button that was not there when it was wanted.
                    // Playing a show resolves to its next-up episode anyway, so
                    // the early button does the same thing as the late one; all
                    // that changes is what it calls itself.
                    mainButton: playTarget == null
                        ? null
                        : MediaPlayButton(
                            // Not keyed on the episode: when the stand-in
                            // gives way to the list's answer the button
                            // should change its label, not be torn down and
                            // faded back in.
                            item: playTarget,
                            // Never the page's opening focus: on a remote
                            // the artwork's copy takes that, and on a
                            // pointer nothing autofocuses at all.
                            autoFocus: OverviewHeader.showsArtworkButton(context) ? false : null,
                            onPressed: (restart) async {
                              await _playing(() => playTarget.play(
                                    detailsContext,
                                    ref,
                                    startPosition: restart ? Duration.zero : null,
                                  ));
                            },
                            onLongPressed: (restart) async {
                              await _playing(() => playTarget.play(
                                    detailsContext,
                                    ref,
                                    showPlaybackOption: true,
                                    startPosition: restart ? Duration.zero : null,
                                  ));
                            },
                          ),
                    artworkButton: playTarget == null
                        ? null
                        : MediaPlayButton(
                            item: playTarget,
                            large: true,
                            showRestartOption: false,
                            onPressed: (restart) async {
                              await _playing(() => playTarget.play(
                                    detailsContext,
                                    ref,
                                    startPosition: restart ? Duration.zero : null,
                                  ));
                            },
                            onLongPressed: (restart) async {
                              await _playing(() => playTarget.play(
                                    detailsContext,
                                    ref,
                                    showPlaybackOption: true,
                                    startPosition: restart ? Duration.zero : null,
                                  ));
                            },
                          ),
                    // The whole show in a random order, whichever season or
                    // episode the page is on. There from the first frame and
                    // only live once there is more than one episode to mix,
                    // so it does not arrive into a row that has been read.
                    centerButtons: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        SubtleIconButton(
                          tooltip: detailsContext.localized.audioPlayerShuffle,
                          icon: IconsaxPlusLinear.shuffle,
                          onTap: allEpisodes.length < 2
                              ? null
                              : () async {
                                  await _playing(() => List<ItemBaseModel>.of(allEpisodes)
                                      .playLibraryItems(detailsContext, ref, shuffle: true));
                                },
                        ),
                        if (LabelTarget.of(details) case final target?) WatchLaterButton(target: target),
                      ],
                    ),
                    labelled: LabelTarget.of(details),
                    menuButton: SubtleIconButton(
                      tooltip: detailsContext.localized.moreOptions,
                      onTap: () => showItemActionsSheet(
                        detailsContext,
                        ref,
                        selectedEpisode ?? details,
                        onFavorite: selectedEpisode != null
                            ? () async => await setAsFavoriteWithPrompt(
                                context, ref, selectedEpisode, !selectedEpisode.userData.isFavourite)
                            : null,
                        exclude: const {
                          ItemActions.openParent,
                          ItemActions.openShow,
                          ItemActions.details,
                        },
                      ),
                      icon: IconsaxPlusLinear.more,
                    ),
                    padding: padding,
                    // Naming the episode is what tells you the page has moved;
                    // the show's own title stays put above it.
                    subTitle: selectedEpisode?.detailedName(detailsContext.localized) ?? seasonLine,
                    // The show's name or logo picks the episode you left off
                    // at - what the page shows before anything is picked, and
                    // the way back to it.
                    onTitleClicked: nextUp == null ? null : () => _selectEpisode(nextUp),
                    originalTitle: details.originalTitle.isEmpty ? null : details.originalTitle,
                    productionYear: focused
                        ? (selectedEpisode.dateAired != null
                            ? DateFormat.yMMMEd(context.localized.localeName).format(selectedEpisode.dateAired!)
                            : null)
                        : details.overview.yearAired?.toString(),
                    runTime: focused ? selectedEpisode.overview.runTime : details.overview.runTime,
                    // A show's own running time is an episode's length, so it
                    // only says when something ends once an episode is chosen.
                    progress: focused ? selectedEpisode.userData.progress : null,
                    infoLabels: focused
                        ? const []
                        : pickedSeason != null
                            ? [
                                if (seasonEpisodes.isNotEmpty)
                                  context.localized.detailsEpisodeCount(seasonEpisodes.length),
                              ]
                            : _showFacts(context, details, allEpisodes),
                    studios: details.overview.studios,
                    onStudioClicked: (studio) => studio.navigateTo(context),
                    ratings: focused
                        ? null
                        : RatingsRow(
                            item: details,
                            communityRating: details.overview.communityRating,
                            criticRating: details.overview.criticRating,
                            alignment: wrapAlignment,
                            links: externalLinks,
                            reserve: loading,
                          ),
                    // An episode's own credits come with its own request, a
                    // beat after it is selected, and a line of them appearing
                    // in the middle of the header pushes the whole page down
                    // under the reader. The show's stand there until the
                    // episode's arrive, so the line is written from the first
                    // frame and only its names change.
                    people: focused && selectedEpisode.overview.people.isNotEmpty
                        ? selectedEpisode.overview.people
                        : details.overview.people,
                    // An episode keeps the line whether or not anybody is
                    // credited on it: its own credits arrive a beat after it is
                    // selected, and a good many shows credit nobody at series
                    // level, so there is nothing standing there in the meantime.
                    reserveCredits: focused,
                    officialRating: focused ? selectedEpisode.overview.parentalRating : details.overview.parentalRating,
                    // Held open until the show has answered, since that is the
                    // only place its genres exist.
                    reserveGenres: loading,
                    pendingFacts: pendingFacts,
                    // The show's, once it has told us. Until then whatever the
                    // episode carried, which is usually the same list.
                    genres: details.overview.genreItems.isNotEmpty
                        ? details.overview.genreItems
                        : (handedEpisode?.overview.genreItems ?? const []),
                    onGenreClicked: (genre) {
                      // Whole library, not just the source view — and typed to
                      // movies/shows so the recursive fetch doesn't drown the
                      // result in episodes.
                      LibrarySearchRoute(
                        genres: {genre.name: true},
                        types: const {FladderItemType.movie: true, FladderItemType.series: true},
                      ).push(context);
                    },
                    // Present from the first frame, whether or not there is an
                    // episode behind them yet. Opened from a show's own poster
                    // there is not one for a moment, and buttons that turn up
                    // afterwards are buttons that move the page — these sit
                    // directly above everything else on it.
                    mediaStreamHelper: MediaStreamHelper(
                      mediaStream: headerEpisode?.mediaStreams ?? MediaStreamsModel(versionStreams: const []),
                      // No episode yet while the show loads, or one whose own
                      // request has not been answered.
                      // One that answered with no media (a missing episode)
                      // shows no pickers.
                      pending: headerEpisode == null
                          ? loading
                          : episodeFilling && headerEpisode.mediaStreams.versionStreams.isEmpty,
                      onItemChanged: headerEpisode == null ? null : (changed) => _chooseStreams(headerEpisode, changed),
                      onFindSubtitles: headerEpisode != null && canFindSubtitles(ref.watch(userProvider))
                          ? () => findSubtitlesFor(context, headerEpisode,
                              mediaSourceId: headerEpisode.mediaStreams.currentVersionStream?.id)
                          : null,
                      onManageSubtitles:
                          headerEpisode != null && (canFindSubtitles(ref.watch(userProvider)) || mightRemoveSubtitles(ref))
                              ? () => manageSubtitlesFor(context, headerEpisode,
                                  mediaSourceId: headerEpisode.mediaStreams.currentVersionStream?.id)
                              : null,
                    ),
                    communityRating:
                        focused ? selectedEpisode.overview.communityRating : details.overview.communityRating,
                  ),
                  // Everything below swaps with the selection, so it animates
                  // its own height rather than shunting the rows underneath.
                  AnimatedSize(
                    duration: _swapDuration,
                    alignment: Alignment.topLeft,
                    curve: Curves.easeOutCubic,
                    child: AnimatedSwitcher(
                      duration: _swapDuration,
                      // A switcher stacks its children centred unless told
                      // otherwise, which took the description off the left
                      // margin every other block on the page lines up with.
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        alignment: AlignmentDirectional.topStart,
                        children: [
                          ...previousChildren,
                          ?currentChild,
                        ],
                      ),
                      child: Builder(
                        key: ValueKey(selectedEpisodeId ?? details.id),
                        builder: (context) {
                          final summary = focused ? selectedEpisode.overview.summary : details.overview.summary;
                          if (summary.isEmpty) return const SizedBox(width: double.infinity);
                          // Full width, so the text wraps against the margin
                          // rather than against its own longest line.
                          return SizedBox(
                            width: double.infinity,
                            child: Padding(
                              padding: padding,
                              child: ExpandingText(
                                text: summary,
                                onFocusChange: (onFocus) {
                                  if (onFocus) {
                                    context.ensureVisible(alignment: 1);
                                  }
                                },
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ].addPadding(const EdgeInsets.symmetric(vertical: sectionSpacing / 2)),
              ),
            ),
      // Built as they scroll in: in the column above, a long season in the
      // list view built every one of its rows when it was picked.
      slivers: (detailsContext, padding) => details == null
          ? const []
          : [
              if (allEpisodes.isEmpty && loading)
                _SectionBox(
                  child: ShimmerPosterRow(
                    label: detailsContext.localized.episode(2),
                    contentPadding: padding,
                    aspectRatio: 1.76,
                  ),
                )
              else if (allEpisodes.isNotEmpty)
                ShowEpisodeSection(
                  padding: padding,
                  label: detailsContext.localized.episode(allEpisodes.length),
                  allEpisodes: allEpisodes,
                  seasonEpisodes: seasonEpisodes,
                  seasons: details.seasons ?? const [],
                  selectedEpisode: selectedEpisode ?? nextUp,
                  selectedSeason: activeSeason,
                  // Remembered: a show opens as the last one was left.
                  viewType: ref.watch(clientSettingsProvider.select((s) => s.episodeViewType)),
                  onViewTypeChanged: ref.read(clientSettingsProvider.notifier).setEpisodeViewType,
                  onSeasonChanged: _selectSeason,
                  onEpisodeSelected: _selectEpisode,
                  onPlayEpisode: (episode) async {
                    await _playing(() => episode.play(detailsContext, ref));
                  },
                ),
              // An episode's own chapters, so they arrive and leave with it.
              // Below the fold, so it waits for the transition rather
              // than competing with it. See [DeferUntilSettled].
              _SectionBox(
                // The page's own room below its last row: clear of the
                // phone's bottom bar, and of the player bar when one is up.
                bottom: 64 + MediaQuery.paddingOf(context).bottom,
                child: DeferUntilSettled(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (focused)
                        ChapterRow(
                          key: ValueKey('chapters-${selectedEpisode.id}'),
                          chapters: selectedEpisode.chapters,
                          holdPlace: true,
                          contentPadding: padding,
                          onPressed: (chapter) async {
                            await _playing(() =>
                                selectedEpisode.play(detailsContext, ref, startPosition: chapter.startPosition));
                          },
                        ),
                      if ((details.seasons?.isEmpty ?? true) && loading)
                        ShimmerPosterRow(
                          label: detailsContext.localized.season(2),
                          contentPadding: padding,
                          aspectRatio: seasonMetrics.ratio,
                          height: seasonMetrics.height,
                        )
                      else if (details.seasons?.isNotEmpty ?? false)
                        SeasonsRow(
                          contentPadding: padding,
                          seasons: details.seasons,
                          currentSeason: activeSeason ?? headerEpisode?.season,
                          // A season no longer opens anything; it narrows the row
                          // above and takes the header to where you left off in it.
                          onSeasonTap: (season) => _selectSeason(season.season),
                        ),
                      // The guest cast of the episode you are on, ahead of the
                      // show's regulars — it is the part that just changed.
                      if (focused && selectedEpisode.overview.people.guestActors.isNotEmpty)
                        PeopleRow(
                          key: ValueKey('guests-${selectedEpisode.id}'),
                          people: selectedEpisode.overview.people.guestActors,
                          contentPadding: padding,
                        )
                      // Its space while the episode's own request is still
                      // out. The guest cast comes with that request, and a
                      // row of faces appearing after the page has settled
                      // pulls everything under it up a row's height.
                      else if (focused && episodeFilling)
                        ShimmerPosterRow(
                          label: detailsContext.localized.guestActor(2),
                          contentPadding: padding,
                          aspectRatio: castMetrics.ratio,
                          height: castMetrics.height,
                        ),
                      if (details.overview.people.isNotEmpty)
                        _footRow('cast', 1, PeopleRow(
                          people: details.overview.people,
                          contentPadding: padding,
                        )),
                      if (details.specialFeatures?.isNotEmpty ?? false)
                        _footRow('features', 2, SpecialFeaturesRow(
                            contentPadding: padding,
                            label: detailsContext.localized.specialFeature(details.specialFeatures?.length ?? 2),
                            specialFeatures: details.specialFeatures ?? [])),
                      if (details.related.isNotEmpty)
                        _footRow('related', 3, PosterRow(
                          posters: details.related,
                          contentPadding: padding,
                          label: detailsContext.localized.related,
                        )),
                      // Last: these are things to request elsewhere, not things in
                      // the library you can press play on.
                      if (details.seerrRecommended.isNotEmpty)
                        _footRow('seerr-recommended', 4, SeerrPosterRow(
                          posters: details.seerrRecommended,
                          label:
                              "${detailsContext.localized.discover} ${detailsContext.localized.recommended.toLowerCase()}",
                          contentPadding: padding,
                        )),
                      if (details.seerrRelated.isNotEmpty)
                        _footRow('seerr-related', 5, SeerrPosterRow(
                          posters: details.seerrRelated,
                          label:
                              "${detailsContext.localized.discover} ${detailsContext.localized.related.toLowerCase()}",
                          contentPadding: padding,
                        ))
                    ].addPadding(const EdgeInsets.symmetric(vertical: sectionSpacing / 2)),
                  ),
                ),
              ),
            ],
    );
  }
}

/// A box among the page's slivers, spaced and clipped as the rows in its
/// column are: half a section's gap above and below, ended at the side bar.
class _SectionBox extends StatelessWidget {
  const _SectionBox({required this.child, this.bottom = sectionSpacing / 2});

  final Widget child;

  /// The room below: the page's last box has its own.
  final double bottom;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
        child: DetailColumnClip(
          child: Padding(
            padding: EdgeInsets.only(top: sectionSpacing / 2, bottom: bottom),
            child: child,
          ),
        ),
      );
}

/// The page before the show has arrived.
///
/// This is the gap that actually exists. The rows have their own placeholders,
/// but by the time there is a show to hang them under, the rows are there too -
/// they come back in the same response now - so on their own they were never on
/// screen long enough to see. What there is instead is this: a moment where the
/// page knows which show it is opening and nothing else.
class _ShowSkeleton extends ConsumerWidget {
  final EdgeInsets padding;
  const _ShowSkeleton({required this.padding});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPhone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final seasonMetrics = posterCardMetrics(context, ref, artRatio: 2 / 3, maxLines: 1);
    // Where [OverviewHeader] starts once it has something to draw: just inside
    // the bottom of the artwork on a phone, below it everywhere else.
    final headerOffset = detailArtworkHeight(context) * (isPhone ? 0.74 : 1.0);

    return Padding(
      padding: EdgeInsets.only(bottom: 64 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: headerOffset),
          Padding(
            padding: padding,
            child: Shimmer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  const ShimmerBox(height: 38, width: 280),
                  const ShimmerBox(height: 46, width: 190),
                  ...List.filled(3, const ShimmerBox(height: 16)),
                  const ShimmerBox(height: 16, width: 220),
                ],
              ),
            ),
          ),
          ShimmerPosterRow(
            label: context.localized.episode(2),
            contentPadding: padding,
            aspectRatio: 1.76,
          ),
          ShimmerPosterRow(
            label: context.localized.season(2),
            contentPadding: padding,
            aspectRatio: seasonMetrics.ratio,
            height: seasonMetrics.height,
          ),
        ].addPadding(const EdgeInsets.symmetric(vertical: sectionSpacing / 2)),
      ),
    );
  }
}

/// The episode picker, as a sliver, in whichever shape is selected: the row
/// the series page has always had, or the list the season page used to own.
/// Both select in place rather than opening anything.
class ShowEpisodeSection extends StatelessWidget {
  final EdgeInsets padding;
  final String label;
  final List<EpisodeModel> allEpisodes;
  final List<EpisodeModel> seasonEpisodes;
  final List<SeasonModel> seasons;
  final EpisodeModel? selectedEpisode;
  final int? selectedSeason;
  final EpisodeDetailsViewType viewType;
  final ValueChanged<EpisodeDetailsViewType> onViewTypeChanged;
  final ValueChanged<int?> onSeasonChanged;
  final ValueChanged<EpisodeModel> onEpisodeSelected;
  final ValueChanged<EpisodeModel> onPlayEpisode;

  const ShowEpisodeSection({
    required this.padding,
    required this.label,
    required this.allEpisodes,
    required this.seasonEpisodes,
    required this.seasons,
    required this.selectedEpisode,
    required this.selectedSeason,
    required this.viewType,
    required this.onViewTypeChanged,
    required this.onSeasonChanged,
    required this.onEpisodeSelected,
    required this.onPlayEpisode,
    super.key,
  });

  /// The first press on an episode picks it - the page above shows it, its
  /// play button plays it - and a press on the one already picked plays it:
  /// on a remote it took going all the way up to the play button, and back.
  void _tapEpisode(EpisodeModel episode) {
    if (episode.id == selectedEpisode?.id && episode.status == EpisodeStatus.available) {
      onPlayEpisode(episode);
    } else {
      onEpisodeSelected(episode);
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewSwitch = EpisodeViewTypeButton(
      current: viewType,
      onChanged: onViewTypeChanged,
    );
    final bySeason = allEpisodes.episodesBySeason;
    final seasonNumbers = bySeason.keys.toList();
    // A phone's list, in the hand: a remote walks the rows with its keys, and
    // a wider window keeps its one list. "All" is a list of its own, not a
    // page among the seasons.
    final swipesSeasons = seasonNumbers.length > 1 &&
        seasonNumbers.contains(selectedSeason) &&
        AdaptiveLayout.viewSizeOf(context) == ViewSize.phone &&
        AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad;
    final seasonPicker = bySeason.length > 1
        ? SeasonSelectionBox(
            episodes: allEpisodes,
            seasons: seasons,
            selectedSeason: selectedSeason,
            onSeasonChanged: onSeasonChanged,
          )
        : null;

    if (viewType == EpisodeDetailsViewType.row) {
      return _SectionBox(
        child: EpisodePosters(
          contentPadding: padding,
          selectedEpisode: selectedEpisode,
          seasons: seasons,
          selectedSeason: selectedSeason,
          onSeasonChanged: onSeasonChanged,
          // Above the row, like every other row on the page. A d-pad gets no
          // bar, because there the focus says where you are and the header
          // only competes: the seasons and the switch line up under the row.
          titleActionsPosition: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad ? null : VerticalDirection.up,
          label: label,
          trailingTitleActions: [viewSwitch],
          // Low on the page, under the episode's own summary.
          revealAlignment: 0.8,
          onEpisodeTap: (_, episode) => _tapEpisode(episode),
          currentTapPlays: true,
          playEpisode: onPlayEpisode,
          episodes: allEpisodes,
        ),
      );
    }

    // The same bar the row draws above itself, so the switch that got us here
    // has not moved by so much as a pixel; the rows under it are built as
    // they scroll in.
    return SliverPadding(
      padding: const EdgeInsets.symmetric(vertical: sectionSpacing / 2),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: DetailColumnClip(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: HorizontalListTitleBar(
                  contentPadding: padding,
                  label: label,
                  titleActions: [
                    if (seasonPicker != null) ...[
                      const SizedBox(width: 16),
                      seasonPicker,
                    ]
                  ],
                  trailingTitleActions: [viewSwitch],
                ),
              ),
            ),
          ),
          if (swipesSeasons)
            // On a phone each season is a page, swiped between sideways: a
            // season further on was a trip up to the picker and back down.
            // The picker and the pages are one choice - [selectedSeason] -
            // so either moves the other.
            SliverSwipePages(
              count: seasonNumbers.length,
              index: seasonNumbers.indexOf(selectedSeason!),
              onChanged: (index) => onSeasonChanged(seasonNumbers[index]),
              pageBuilder: (context, index) => EpisodeDetailsList(
                episodes: bySeason[seasonNumbers[index]]!,
                padding: padding,
                selectedEpisode: selectedEpisode,
                onEpisodeTap: _tapEpisode,
              ),
            )
          else
            EpisodeDetailsList(
              episodes: seasonEpisodes,
              padding: padding,
              selectedEpisode: selectedEpisode,
              onEpisodeTap: _tapEpisode,
            ),
        ],
      ),
    );
  }
}

/// A row at the foot of the page, [order] frames after the first of them:
/// every poster of the cast, the related shows and Seerr's built together was
/// a frame of its own several frames long. Keyed by [name], as rows come and
/// go above one that may hold the selection.
Widget _footRow(String name, int order, Widget row) =>
    DeferUntilSettled(key: ValueKey('foot-$name'), order: order, child: row);
