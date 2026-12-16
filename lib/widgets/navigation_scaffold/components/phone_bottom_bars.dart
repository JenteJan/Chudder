import 'package:flutter/material.dart';

import 'package:chudder/screens/shared/nested_bottom_appbar.dart';

/// The height of the row of entries in the phone's bottom bar.
const double phoneBarRowHeight = 56;

/// How much of the bottom the phone's bottom bar covers, above the safe area:
/// its row and the bar's margin and padding round it.
const double phoneBarHeight = phoneBarRowHeight + NestedBottomAppBar.verticalChrome;

/// Whether the minimized player bar rides on the phone's bottom bar instead of
/// under it: always, on a phone that shows its bottom bar - the cast bar, the
/// music bar and a video minimized to the bar all sit in the same place,
/// where the video window starts too.
bool playerBarRidesPhoneBar({required bool showPlayerBar, required bool showsPhoneBar}) =>
    showPlayerBar && showsPhoneBar;

/// The player bar on top of the phone's bottom bar, both in the scaffold's
/// bottom bar slot - or the bottom bar alone, without [playerBar]. One widget
/// for both, the bottom bar at the same place in it, so playback starting or
/// stopping does not build the bottom bar anew.
///
/// The safe area under the two is kept apart from the bottom bar, so when the
/// bottom bar scrolls away (it collapses to nothing) the player bar comes down
/// to the floor and stays clear of the home indicator, rather than hanging
/// over a gap or sliding under the indicator.
class PhoneBottomBars extends StatelessWidget {
  const PhoneBottomBars({required this.playerBar, required this.phoneBar, super.key});

  /// On top of the bottom bar; none when nothing plays in the bar.
  final Widget? playerBar;

  /// The bottom bar; it reads its own safe-area inset, which is taken from it
  /// here and laid under both bars instead.
  final Widget phoneBar;

  @override
  Widget build(BuildContext context) {
    final playerBar = this.playerBar;
    final withPlayer = playerBar != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (playerBar != null) MediaQuery.removePadding(context: context, removeBottom: true, child: playerBar),
        // Keyed, so it keeps its state when the player bar comes or goes.
        KeyedSubtree(
          key: const ValueKey('phoneBar'),
          child: MediaQuery.removePadding(context: context, removeBottom: withPlayer, child: phoneBar),
        ),
        if (withPlayer) SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}
