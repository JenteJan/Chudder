import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/navigation_scaffold/persistent_navigation_chrome.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';

/// Pages on which the minimized player is not shown at all: places a playing
/// video has no business floating over. The lock screen hides everything,
/// and the album viewer fills the screen with a picture.
const _routesWithoutOverlay = {
  LockRoute.name,
  LoginRoute.name,
  SplashRoute.name,
  PhotoViewerRoute.name,
};

/// Whether this overlay is showing the mini player bar - over a root page that
/// is not Home - and so how much of the bottom of that page it covers: the
/// bar's height and its gap, or 0. [PersistentNavigationChrome] hands it to
/// the pages as bottom padding, as Home's scaffold does for its own bar.
double rootPlayerBarInset(BuildContext context, WidgetRef ref, String routeName) {
  final minimized = ref.watch(mediaPlaybackProvider.select((value) => value.state == VideoPlayerState.minimized));
  if (!minimized || ref.watch(isVideoPlayerRouteOpenProvider)) return 0;
  if (routeName == HomeRoute.name || _routesWithoutOverlay.contains(routeName)) return 0;
  if (useFloatingVideoWindow(context, ref)) return 0;
  return floatingPlayerHeight(context) + 12;
}

/// The minimized player, above the router.
///
/// The floating window lives here on every page, Home included: up here it
/// does not get covered when a details page, a sibling of Home on the root
/// stack, opens over the scaffold. It keeps off the side bar all the same,
/// which is told it here (see [sideNavigationWidth]).
///
/// The bar is another matter. On Home it belongs inside the scaffold, where
/// it pushes the content up and the tabs know about it; this overlay only
/// carries it over the pages that are not Home, where the film used to play
/// on with nothing to see and nothing to press until the page was left.
class MinimizedPlayerOverlay extends ConsumerWidget {
  const MinimizedPlayerOverlay({required this.router, super.key});

  final AutoRouter router;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final minimized = ref.watch(mediaPlaybackProvider.select((value) => value.state == VideoPlayerState.minimized));
    final playerRouteOpen = ref.watch(isVideoPlayerRouteOpenProvider);
    if (!minimized || playerRouteOpen) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: router,
      builder: (context, _) {
        final routeName = router.current.name;
        if (_routesWithoutOverlay.contains(routeName)) return const SizedBox.shrink();
        final asWindow = useFloatingVideoWindow(context, ref);
        if (!asWindow && routeName == HomeRoute.name) return const SizedBox.shrink();
        // Above the pages, so out of a dialog's barrier: dimmed with them,
        // but for a loading card, which is about the page and not the film.
        // The window and the bar lay the dim over themselves: the picture
        // shows through them from its own layer, which a dim of the whole
        // would have cut off (see ModalDimmed.coveredInside).
        return ModalDimmed(
          player: true,
          coveredInside: true,
          child: Material(
            type: MaterialType.transparency,
            child: asWindow
                ? FloatingVideoWindow(sideBarWidth: sideNavigationWidth(context, ref, router))
                : const Align(
                    alignment: Alignment.bottomCenter,
                    child: FloatingPlayerBar(),
                  ),
          ),
        );
      },
    );
  }
}
