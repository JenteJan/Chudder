import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/adaptive_fab.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/syncplay/syncplay_extensions.dart';
import 'package:chudder/widgets/syncplay/syncplay_spinner.dart';
import 'package:chudder/widgets/syncplay/syncplay_utils.dart';

/// The one SyncPlay control, in every player bar and in the app's chrome. It
/// opens the group sheet.
///
/// In the player it is the people icon - plain outside a group, like the cast
/// button beside it - and in a group the icon with a dot for the group's state
/// and one word when there is something to say: "Paused", "Waiting", or, with
/// a spinner in place of the icon, what is on its way ("Pausing", "Seeking",
/// "Catching up", ...). Never the group's name: that is in the sheet.
///
/// In the app's chrome (app bar, rails, the library's corner cells) it stays a
/// plain icon button with the dot: those are fixed squares with no room for a
/// word, and nothing is on its way there anyway.
class SyncPlayButton extends ConsumerWidget {
  const SyncPlayButton({super.key, this.extended = false, this.background = false, this.inPlayer});

  /// When true renders a full-width labelled button; otherwise a compact icon.
  final bool extended;

  /// Chrome fill, for the app bar and navigation rails. The player controls
  /// have their own backdrop and want the button bare.
  final bool background;

  /// Whether this is a player's button (state dot and word) or the chrome's
  /// (icon only). Left out, it is the player's while the player is open: the
  /// player's bars build this as plain `const SyncPlayButton()`, the same as
  /// the library's corner cell does. A player surface shown with the full
  /// player closed - the mini bar, the floating window - passes true.
  final bool? inPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = SyncPlayStatus.watch(ref);
    if (extended) {
      return AdaptiveFab(
        context: context,
        title: context.localized.syncPlay,
        backgroundColor: status.inGroup ? Theme.of(context).colorScheme.primaryContainer : null,
        onPressed: () => showSyncPlaySheet(context),
        child: SyncPlayIcon(status: status, style: SyncPlayIconStyle.chrome),
      ).extended;
    }

    // Among a player's controls it is one of them, as the cast button beside
    // it is, whether or not the full player's route is the one open.
    final playerLook = !background &&
        (inPlayer ?? (PlayerControlPlace.maybeOf(context) != null || ref.watch(isVideoPlayerRouteOpenProvider)));
    if (!playerLook) {
      // The chrome's icon button, the same square as the cast button beside
      // it and the app bar's other buttons.
      return ChromeIconButton(
        tooltip: context.localized.syncPlay,
        background: background,
        onTap: () => showSyncPlaySheet(context),
        icon: SyncPlayIcon(status: status, style: SyncPlayIconStyle.chrome),
      );
    }

    // One button whatever it says, so a remote resting on it keeps its place
    // when the word comes and goes.
    return PlayerValueButton(
      label: context.localized.syncPlay,
      value: status.word(context),
      onPressed: () => showSyncPlaySheet(context),
      icon: status.busy ? const SyncPlaySpinner() : SyncPlayIcon(status: status),
    );
  }
}

/// How [SyncPlayIcon] carries the group's state.
enum SyncPlayIconStyle {
  /// The player's: the outline icon with the dot beside it, room being made
  /// for the word after it.
  player,

  /// The chrome's fixed square: filled in the accent while in a group, the
  /// dot on its corner.
  chrome,
}

/// The people icon, and the dot for the group's state when in one.
class SyncPlayIcon extends StatelessWidget {
  const SyncPlayIcon({required this.status, this.style = SyncPlayIconStyle.player, super.key});

  final SyncPlayStatus status;
  final SyncPlayIconStyle style;

  @override
  Widget build(BuildContext context) {
    final dot = SyncPlayDot(color: status.groupState.dotColor(context));
    switch (style) {
      case SyncPlayIconStyle.player:
        const icon = Icon(IconsaxPlusLinear.people);
        if (!status.inGroup) return icon;
        return Row(mainAxisSize: MainAxisSize.min, spacing: 7, children: [icon, dot]);
      case SyncPlayIconStyle.chrome:
        if (!status.inGroup) return const Icon(IconsaxPlusLinear.people);
        // The accent, unless the look has lit the button up under the remote:
        // there the button's own content colour reads on the light fill.
        return Stack(
          children: [
            Icon(IconsaxPlusBold.people, color: lookButtonLit(context) ? null : Theme.of(context).colorScheme.primary),
            Positioned(right: 0, bottom: 0, child: dot),
          ],
        );
    }
  }
}

/// The small round state dot.
class SyncPlayDot extends StatelessWidget {
  const SyncPlayDot({required this.color, this.size = 8, super.key});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
