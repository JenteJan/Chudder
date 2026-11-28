import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/settings_user_icon.dart';

class NestedSliverAppBar extends ConsumerWidget {
  final BuildContext parent;
  final PageRouteInfo? route;
  const NestedSliverAppBar({required this.parent, this.route, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final surfaceColor = Theme.of(context).colorScheme.surface;
    // The chrome's own button style, as SyncPlay and Cast beside it wear. It
    // used to copy the filled button's, whose focus turns the content the
    // surface colour, while keeping its own surface fill: focused, the menu
    // icon vanished into its button.
    //
    // Round, as SyncPlay, Cast and the avatar beside it are: classic's 12 px
    // corner made the one square in a row of circles.
    final buttonStyle = chromeButtonStyle(
      context,
    ).copyWith(fixedSize: const WidgetStatePropertyAll(null), shape: const WidgetStatePropertyAll(CircleBorder()));
    return SliverAppBar(
      automaticallyImplyLeading: false,
      elevation: 0,
      forceElevated: false,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      backgroundColor: Colors.transparent,
      // A soft shade from the top edge, the same at the top of the page and
      // scrolled: enough for the buttons over bright art, with no solid band
      // (a solid band of the page colour read as a dark lid over the rows).
      flexibleSpace: Builder(
        builder: (context) {
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [surfaceColor.withValues(alpha: 0.55), surfaceColor.withValues(alpha: 0)],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
            child: Padding(
              padding: MediaQuery.paddingOf(context).copyWith(bottom: 0),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: SizedBox(
                  height: 50,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      AspectRatio(
                        aspectRatio: 1.0,
                        child: frostChrome(
                          context,
                          IconButton.filledTonal(
                            style: buttonStyle,
                            // maybeOf, not of: the drawer lives on the navigation
                            // Scaffold above this screen, and a missing one should
                            // do nothing rather than throw.
                            onPressed: () => Scaffold.maybeOf(parent)?.openDrawer(),
                            icon: const Icon(IconsaxPlusLinear.menu),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                      const Spacer(),
                      const Center(child: PlaybackChromeActions()),
                      const SettingsUserIcon(),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
      toolbarHeight: 80,
      // Pinned rather than floating: the bar stays put while content scrolls
      // under it, so the menu, SyncPlay, Cast and profile are always there.
      pinned: true,
    );
  }
}
