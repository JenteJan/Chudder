import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/favourites_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/dashboard/dashboard_rows.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/screens/shared/nested_scaffold.dart';
import 'package:chudder/screens/shared/nested_sliver_appbar.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/sliver_list_padding.dart';
import 'package:chudder/widgets/navigation_scaffold/components/background_image.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/offline_empty_state.dart';
import 'package:chudder/widgets/shared/pinch_poster_zoom.dart';
import 'package:chudder/widgets/shared/poster_size_slider.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';

@RoutePage()
class FavouritesScreen extends ConsumerWidget {
  const FavouritesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favourites = ref.watch(favouritesProvider);
    final padding = AdaptiveLayout.adaptivePadding(context);

    final useTVExpandedLayout = ref.watch(clientSettingsProvider.select((value) => value.useTVExpandedLayout));

    return PullToRefresh(
      onRefresh: () async => await ref.read(favouritesProvider.notifier).fetchFavourites(),
      child: (context) => NestedScaffold(
        topScrim: true,
        background: BackgroundImage(items: favourites.favourites.values.expand((element) => element).toList()),
        body: PinchPosterZoom(
          scaleDifference: (difference) => ref.read(clientSettingsProvider.notifier).addPosterSize(difference / 2),
          child: CustomScrollView(
            scrollCacheExtent: posterCacheExtent(ref),
            physics: const AlwaysScrollableScrollPhysics(),
            controller: AdaptiveLayout.scrollOf(context, HomeTabs.favorites),
            slivers: [
              if (AdaptiveLayout.viewSizeOf(context) == ViewSize.phone)
                NestedSliverAppBar(
                  parent: context,
                  route: LibrarySearchRoute(favourites: true),
                )
              else
                const DefaultSliverTopBadding(),
              if (AdaptiveLayout.of(context).isDesktop)
                const SliverToBoxAdapter(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      PosterSizeWidget(),
                    ],
                  ),
                ),
              // The same rows as Home's, with Home's gap between them: built
              // as they come into view, and keyed by what they hold.
              DashboardRows(
                spacing: sectionSpacing,
                rows: [
                ...favourites.favourites.entries.where((element) => element.value.isNotEmpty).map(
                      (e) => PosterRow(
                        key: ValueKey('favourites-${e.key.name}'),
                        tvMode: useTVExpandedLayout,
                        contentPadding: padding,
                        onLabelClick: () => context.pushRoute(
                          LibrarySearchRoute().withFilter(
                            LibraryFilterModel(
                              favourites: true,
                              types: {e.key: true},
                              recursive: true,
                            ),
                          ),
                        ),
                        // What the row holds, as a heading: "Movies", not the
                        // type's own singular name.
                        label: e.key.label(context.localized, count: 2),
                        posters: e.value,
                      ),
                    ),
                if (favourites.people.isNotEmpty)
                  PosterRow(
                    key: const ValueKey('favourites-people'),
                    contentPadding: padding,
                    tvMode: useTVExpandedLayout,
                    label: context.localized.actor(favourites.people.length),
                    posters: favourites.people,
                  ),
                ],
              ),
              // Offline only the downloaded favourites are here, and with none
              // of those the page was simply blank.
              if (ref.watch(offlineStateProvider) &&
                  favourites.people.isEmpty &&
                  favourites.favourites.values.every((items) => items.isEmpty))
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: OfflineEmptyState(body: context.localized.offlineFavouritesBody),
                ),
              const DefaultSliverBottomPadding(),
            ],
          ),
        ),
      ),
    );
  }
}
