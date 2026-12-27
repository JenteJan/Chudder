import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/providers/items/movie_details_prefetch_provider.dart';
import 'package:chudder/providers/items/shown_details_provider.dart';
import 'package:chudder/providers/items/movies_details_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/details_screens/components/media_stream_information.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/screens/details_screens/components/detail_poster.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/details_screens/components/ratings_row.dart';
import 'package:chudder/screens/seerr/widgets/seerr_poster_row.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/media/chapter_row.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/expanding_text.dart';
import 'package:chudder/screens/shared/media/people_row.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/screens/shared/media/special_features_row.dart';
import 'package:chudder/providers/external_ratings_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/router_extension.dart';
import 'package:chudder/widgets/shared/defer_until_settled.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/subtle_icon_button.dart';
import 'package:chudder/util/studio_navigation.dart';
import 'package:chudder/util/same.dart';
import 'package:chudder/util/widget_extensions.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/subtitles/subtitle_track_actions.dart';
import 'package:chudder/providers/subtitles/subtitle_finder_provider.dart';

class MovieDetailScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  const MovieDetailScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends ConsumerState<MovieDetailScreen> {
  MovieDetailsProvider get providerInstance => movieDetailsProvider(widget.item.id);

  /// Whether the film is still on its way, so the header can hold the space its
  /// genres will need. They are not on the poster that opened the page — only
  /// the film's own request has them — and arriving into a row that is not
  /// there yet is what pushes the page down.
  bool loading = true;

  /// The fetch currently in flight — see the show page; the same two callers
  /// would otherwise make the same request twice.
  Future<void>? _inFlight;

  Future<void> _fetch() {
    final existing = _inFlight;
    if (existing != null) return existing;

    final future =
        ref.read(providerInstance.notifier).fetchDetails(_seed ?? widget.item).then<void>((_) {}).whenComplete(() {
      _inFlight = null;
      if (mounted) setState(() => loading = false);
    });

    _inFlight = future;
    return future;
  }

  /// Marked or put in a list, the film says so itself. Played, it is asked for
  /// again: the server remembers which tracks it was played with.
  late final WatchedRefresh _watched = WatchedRefresh(
    current: () => mounted && ref.read(providerInstance.notifier).current,
  );

  Future<void> _refresh() {
    if (_inFlight == null && !loading && mounted) setState(() => loading = true);
    return _fetch();
  }

  /// What the page paints until the provider has something.
  ///
  /// Opened from a poster we already have everything the header needs, so
  /// there is no reason for the page to start empty - and a reason for it not
  /// to: the poster that was tapped is flying towards the one in that header,
  /// and a hero looks for its far end on the first frame.
  ///
  /// Kept here rather than pushed into the provider: writing a provider from
  /// initState is writing it while the tree is building, which Riverpod
  /// refuses.
  ///
  /// The full film if its poster was hovered on the way in - see
  /// [movieDetailsPrefetchProvider] - so the page opens with its streams and
  /// resume state rather than a request later; else whatever handed us the
  /// page.
  ///
  /// And all of it, if this page was open before - see
  /// [shownDetailsProvider].
  late final MovieModel? _seed = ref.read(shownDetailsProvider).film(widget.item.id) ??
      ref.read(movieDetailsPrefetchProvider).of(widget.item.id) ??
      (widget.item is MovieModel ? widget.item as MovieModel : null);

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  Widget build(BuildContext context) {
    // The provider is handed the seed a moment after the page has drawn it,
    // which is nothing to build the page again for.
    final details = ref.watch(providerInstance.select((value) => Same(value ?? _seed))).value;
    // Subtitle files changed in the player on top of this page: list what is
    // there now, not what was.
    ref.listen(subtitleChangeProvider, (_, next) {
      final id = details?.id;
      if (next != null && id != null && next.concerns(id)) _fetch();
    });
    final wrapAlignment =
        AdaptiveLayout.viewSizeOf(context) != ViewSize.phone ? WrapAlignment.start : WrapAlignment.center;
    // What the rating sites know, for the links row: Rotten Tomatoes only has
    // an address once it has been asked.
    final ratingsRequest = details == null ? null : RatingsRow.requestFor(details);
    final externalRatings =
        ratingsRequest == null ? null : ref.watch(externalRatingsProvider(ratingsRequest)).value;
    final externalLinks = details?.externalLinks(ratings: externalRatings) ?? const [];

    return DetailScaffold(
      label: widget.item.name,
      item: details,
      actions: (context) => details?.generateActions(
        context,
        ref,
        exclude: {
          ItemActions.play,
          ItemActions.playFromStart,
          ItemActions.details,
        },
        onDeleteSuccesFully: (item) {
          if (context.mounted) {
            context.router.popBack();
          }
        },
      ),
      onRefresh: _refresh,
      watched: _watched,
      backDrops: details?.images,
      content: (detailsContext, padding) => details != null
          ? Padding(
              padding: EdgeInsets.only(bottom: 64 + MediaQuery.paddingOf(context).bottom),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OverviewHeader(
                    name: details.name,
                    image: details.images,
                    poster: DetailPoster.fitsBeside(context) ? DetailPoster(item: details) : null,
                    padding: padding,
                    mainButton: MediaPlayButton(
                      item: details,
                      // Never the page's opening focus: on a remote the
                      // artwork's copy takes that, and on a pointer
                      // nothing autofocuses at all.
                      autoFocus: OverviewHeader.showsArtworkButton(context) ? false : null,
                      onLongPressed: (restart) async {
                        await details.play(
                          detailsContext,
                          ref,
                          showPlaybackOption: true,
                          startPosition: restart ? Duration.zero : null,
                        );                      },
                      onPressed: (restart) async {
                        await details.play(
                          detailsContext,
                          ref,
                          startPosition: restart ? Duration.zero : null,
                        );                      },
                    ),
                    artworkButton: MediaPlayButton(
                      item: details,
                      large: true,
                      showRestartOption: false,
                      onLongPressed: (restart) async {
                        await details.play(
                          detailsContext,
                          ref,
                          showPlaybackOption: true,
                          startPosition: restart ? Duration.zero : null,
                        );                      },
                      onPressed: (restart) async {
                        await details.play(
                          detailsContext,
                          ref,
                          startPosition: restart ? Duration.zero : null,
                        );                      },
                    ),
                    centerButtons: switch (LabelTarget.of(details)) {
                      final target? => WatchLaterButton(target: target),
                      _ => null,
                    },
                    labelled: LabelTarget.of(details),
                    menuButton: SubtleIconButton(
                      tooltip: detailsContext.localized.moreOptions,
                      // Not "show details": this is the page it opens.
                      onTap: () => showItemActionsSheet(
                        detailsContext,
                        ref,
                        details,
                        exclude: const {ItemActions.details},
                      ),
                      icon: IconsaxPlusLinear.more,
                    ),
                    originalTitle: details.originalTitle.isEmpty ? null : details.originalTitle,
                    productionYear: details.premiereDate.year.toString(),
                    runTime: details.overview.runTime,
                    progress: details.userData.progress,
                    reserveGenres: loading,
                    // A card from the library carries no streams; the film's
                    // own request brings its "1080p SDR", and the line holds
                    // room for it until then.
                    pendingFacts: loading && details.mediaStreams.versionStreams.isEmpty
                        ? const MetadataStandIns(quality: '1080p SDR')
                        : null,
                    // Nor its credits - one line held for them meanwhile, as
                    // "Directed by A  Written by B" usually is on a phone.
                    reserveCredits: loading,
                    reserveCreditsLines: 1,
                    genres: details.overview.genreItems,
                    onGenreClicked: (genre) {
                      // Whole library, typed to movies/shows (see series screen).
                      LibrarySearchRoute(
                        genres: {genre.name: true},
                        types: const {FladderItemType.movie: true, FladderItemType.series: true},
                      ).push(context);
                    },
                    studios: details.overview.studios,
                    onStudioClicked: (studio) => studio.navigateTo(context),
                    officialRating: details.overview.parentalRating,
                    communityRating: details.overview.communityRating,
                    ratings: RatingsRow(
                      item: details,
                      communityRating: details.overview.communityRating,
                      criticRating: details.overview.criticRating,
                      alignment: wrapAlignment,
                      links: externalLinks,
                      reserve: loading,
                    ),
                    people: details.overview.people,
                    // An empty one while the film is still on its way, so a
                    // phone holds the pickers' line rather than having them
                    // turn up under the play button and push the page down.
                    // Any version at all brings the streams: asking for audio
                    // and subtitles both left a film without subtitles with
                    // no version or audio picker and no quality on its line.
                    mediaStreamHelper: details.mediaStreams.versionStreams.isEmpty && loading
                        ? MediaStreamHelper(mediaStream: details.mediaStreams, pending: true)
                        : details.mediaStreams.versionStreams.isNotEmpty
                        ? MediaStreamHelper(
                            mediaStream: details.mediaStreams,
                            onItemChanged: (changed) {
                              ref.read(providerInstance.notifier).setMediaStreamHelper(changed);
                            },
                            onFindSubtitles: canFindSubtitles(ref.watch(userProvider))
                                ? () => findSubtitlesFor(context, details,
                                    mediaSourceId: details.mediaStreams.currentVersionStream?.id)
                                : null,
                            onManageSubtitles: canFindSubtitles(ref.watch(userProvider)) || mightRemoveSubtitles(ref)
                                ? () => manageSubtitlesFor(context, details,
                                    mediaSourceId: details.mediaStreams.currentVersionStream?.id)
                                : null,
                          )
                        : null,
                  ),
                  if (details.overview.summary.isNotEmpty == true)
                    ExpandingText(
                      text: details.overview.summary,
                    ).padding(padding),
                  // Below the fold, so they wait for the transition, then come
                  // in one a frame from the top: their images - chapters,
                  // cast, related, some eighty of them - used to land as the
                  // poster was settling and stall its last frames, and
                  // building them all at once after it was a frame of its
                  // own several frames long. See [DeferUntilSettled].
                  // No chapters is nothing on a film's page: one film, so no
                  // place to hold for the next one's.
                  if (details.chapters.isNotEmpty)
                    DeferUntilSettled(
                      child: ChapterRow(
                        chapters: details.chapters,
                        contentPadding: padding,
                        onPressed: (chapter) {
                          details.play(
                            detailsContext,
                            ref,
                            startPosition: chapter.startPosition,
                          );
                        },
                      ),
                    ),
                  if (details.overview.people.isNotEmpty)
                    DeferUntilSettled(
                      order: 1,
                      child: PeopleRow(
                        people: details.overview.people,
                        contentPadding: padding,
                      ),
                    ),
                  if (details.specialFeatures.isNotEmpty)
                    DeferUntilSettled(
                      order: 2,
                      child: SpecialFeaturesRow(
                          contentPadding: padding,
                          label: detailsContext.localized.specialFeature(details.specialFeatures.length),
                          specialFeatures: details.specialFeatures),
                    ),
                  if (details.related.isNotEmpty)
                    DeferUntilSettled(
                      order: 3,
                      child: PosterRow(
                        posters: details.related,
                        contentPadding: padding,
                        label: detailsContext.localized.related,
                      ),
                    ),
                  if (details.seerrRecommended.isNotEmpty)
                    DeferUntilSettled(
                      order: 4,
                      child: SeerrPosterRow(
                        posters: details.seerrRecommended,
                        label:
                            "${detailsContext.localized.discover} ${detailsContext.localized.recommended.toLowerCase()}",
                        contentPadding: padding,
                      ),
                    ),
                  if (details.seerrRelated.isNotEmpty)
                    DeferUntilSettled(
                      order: 5,
                      child: SeerrPosterRow(
                        posters: details.seerrRelated,
                        label: "${detailsContext.localized.discover} ${detailsContext.localized.related.toLowerCase()}",
                        contentPadding: padding,
                      ),
                    ),
                ].addPadding(const EdgeInsets.symmetric(vertical: sectionSpacing / 2)),
              ),
            )
          : Container(),
    );
  }
}
