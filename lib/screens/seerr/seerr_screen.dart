import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/seerr_dashboard_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/dashboard/dashboard_rows.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/seerr/widgets/seerr_poster_row.dart';
import 'package:chudder/screens/seerr/widgets/seerr_request_banner_row.dart';
import 'package:chudder/screens/shared/nested_scaffold.dart';
import 'package:chudder/screens/shared/nested_sliver_appbar.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/seerr/tmdb_images.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/sliver_list_padding.dart';
import 'package:chudder/widgets/navigation_scaffold/components/background_image.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/offline_empty_state.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';

@RoutePage()
class SeerrScreen extends ConsumerStatefulWidget {
  const SeerrScreen({super.key});

  @override
  ConsumerState<SeerrScreen> createState() => _SeerrScreenState();
}

class _SeerrScreenState extends ConsumerState<SeerrScreen> {
  // Nothing fetches here. The PullToRefresh below refreshes on start, which
  // fills the dashboard as the tab appears and shows the indicator while it
  // does; doing it here as well sent the whole fan-out - seven requests - twice
  // over on every visit to the tab.

  @override
  Widget build(BuildContext context) {
    final padding = AdaptiveLayout.adaptivePadding(context);
    final dashboardState = ref.watch(seerrDashboardProvider);
    final canViewRecent = ref.watch(seerrUserProvider.select((state) => state?.canViewRecent ?? false));
    final backgroundImages = [
      ...dashboardState.recentlyAdded,
      ...dashboardState.recentRequests,
      ...dashboardState.trending,
      ...dashboardState.popularMovies,
      ...dashboardState.popularSeries,
      ...dashboardState.expectedMovies,
      ...dashboardState.expectedSeries,
    ].map((e) => _behindThePage(e.images)).toList(growable: false);

    return MediaQuery.removeViewInsets(
      context: context,
      child: NestedScaffold(
        background: BackgroundImage(
          images: backgroundImages,
        ),
        body: PullToRefresh(
          onRefresh: () => ref.read(seerrDashboardProvider.notifier).fetchDashboard(),
          child: (context) => CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            controller: AdaptiveLayout.scrollOf(context, HomeTabs.seerr),
            scrollCacheExtent: posterCacheExtent(ref),
            slivers: [
              if (AdaptiveLayout.viewSizeOf(context) == ViewSize.phone)
                NestedSliverAppBar(parent: context)
              else
                const DefaultSliverTopBadding(),
              // Each row keyed by which row it is, not by where it sits. The
              // seven rows arrive one request at a time, in whatever order the
              // server answers, and a sliver list matches the children it is
              // given: a row appearing above the one you were on used to hand
              // that row's whole state - scroll offset, remembered card, the
              // selection - to the next row down's posters. The selection went
              // with it, onto a card in the wrong row, and the page followed.
              // It looked random because the order the answers came in was.
              //
              // Built as they come into view, as the Library tab's are. Each row
              // was a box of its own, which is built wherever it stands: all
              // seven were laid out on the first frame and had their pictures
              // fetched and decoded, most of them never scrolled to. The first
              // takes the remote's focus.
              if (backgroundImages.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.only(bottom: sectionSpacing),
                  sliver: DashboardRows(
                    spacing: sectionSpacing,
                    rows: [
                      if (canViewRecent && dashboardState.recentlyAdded.isNotEmpty)
                        SeerrPosterRow(
                          key: const ValueKey('seerr-recently-added'),
                          label: context.localized.recentlyAdded,
                          posters: dashboardState.recentlyAdded,
                          contentPadding: padding,
                        ),
                      if (dashboardState.recentRequests.isNotEmpty)
                        SeerrRequestBannerRow(
                          key: const ValueKey('seerr-recent-requests'),
                          label: context.localized.recentRequests,
                          posters: dashboardState.recentRequests,
                          contentPadding: padding,
                        ),
                      if (dashboardState.trending.isNotEmpty)
                        SeerrPosterRow(
                          key: const ValueKey('seerr-trending'),
                          label: context.localized.trending,
                          posters: dashboardState.trending,
                          contentPadding: padding,
                          onLabelClick: () => context.pushRoute(SeerrSearchRoute(mode: SeerrSearchMode.trending)),
                        ),
                      if (dashboardState.popularMovies.isNotEmpty)
                        SeerrPosterRow(
                          key: const ValueKey('seerr-popular-movies'),
                          label: context.localized.popularMovies,
                          posters: dashboardState.popularMovies,
                          contentPadding: padding,
                          onLabelClick: () => context.pushRoute(SeerrSearchRoute(mode: SeerrSearchMode.discoverMovies)),
                        ),
                      if (dashboardState.popularSeries.isNotEmpty)
                        SeerrPosterRow(
                          key: const ValueKey('seerr-popular-series'),
                          label: context.localized.popularSeries,
                          posters: dashboardState.popularSeries,
                          contentPadding: padding,
                          onLabelClick: () => context.pushRoute(SeerrSearchRoute(mode: SeerrSearchMode.discoverTv)),
                        ),
                      if (dashboardState.expectedMovies.isNotEmpty)
                        SeerrPosterRow(
                          key: const ValueKey('seerr-expected-movies'),
                          label: context.localized.expectedMovies,
                          posters: dashboardState.expectedMovies,
                          contentPadding: padding,
                          onLabelClick: () => context.pushRoute(
                            SeerrSearchRoute(
                              mode: SeerrSearchMode.discoverMovies,
                              yearGte: DateTime.now().year,
                            ),
                          ),
                        ),
                      if (dashboardState.expectedSeries.isNotEmpty)
                        SeerrPosterRow(
                          key: const ValueKey('seerr-expected-series'),
                          label: context.localized.expectedSeries,
                          posters: dashboardState.expectedSeries,
                          contentPadding: padding,
                          onLabelClick: () => context.pushRoute(
                            SeerrSearchRoute(
                              mode: SeerrSearchMode.discoverTv,
                              yearGte: DateTime.now().year,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              // Seerr is a server of its own, but away from home without a
              // connection it is out of reach with the rest, and every row
              // simply stayed away: a blank tab.
              if (backgroundImages.isEmpty && ref.watch(offlineStateProvider))
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: OfflineEmptyState(body: context.localized.offlineSeerrBody),
                ),
              const DefaultSliverBottomPadding(),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the page's background is made of: a smear 64 pixels tall, for which
/// the original upload was fetched.
ImagesData _behindThePage(ImagesData images) =>
    ImagesData(primary: images.primary, backDrop: images.backDrop?.map((image) => image.tmdbAt(TmdbSize.w300)).toList());
