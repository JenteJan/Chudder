
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/music_player_bar_content.dart';
import 'package:chudder/widgets/navigation_scaffold/components/playback_chrome_actions.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/full_screen_player_launcher.dart';
import 'package:chudder/widgets/navigation_scaffold/components/video_player_bar_content.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/screens/shared/look_style.dart';

double floatingPlayerHeight(BuildContext context) => switch (AdaptiveLayout.viewSizeOf(context)) {
      ViewSize.phone => 75,
      ViewSize.tablet => 85,
      ViewSize.desktop => 95,
      ViewSize.television => 105,
    };

class FloatingPlayerBar extends ConsumerStatefulWidget {
  const FloatingPlayerBar({super.key});

  @override
  ConsumerState<FloatingPlayerBar> createState() => _CurrentlyPlayingBarState();
}

class _CurrentlyPlayingBarState extends ConsumerState<FloatingPlayerBar> with FullScreenPlayerLauncher {
  bool showExpandButton = false;

  Future<void> _openFullScreenPlayer() async {
    setState(() => showExpandButton = false);
    await openFullScreenPlayer();
  }

  void _setShowExpandButton(bool value) {
    if (showExpandButton != value) {
      setState(() => showExpandButton = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = ref.watchEveryCopy(playBackModel, (value) => value?.item);
    final isFavourite = item?.userData.isFavourite == true;
    // A video playing in the bar's own little picture.
    final showsVideo = item is! AudioModel &&
        ref.watch(mediaPlaybackProvider.select((value) => value.state == VideoPlayerState.minimized));
    final isDesktop = AdaptiveLayout.of(context).isDesktop;

    final itemActions = [
      // No mute here: the video bar carries the full player's volume button
      // itself (a mute on a phone and a TV, the hover slider with a mouse),
      // and the music bar has its own.
      ItemActionButton(
        label: Text(isFavourite ? context.localized.removeAsFavorite : context.localized.addAsFavorite),
        icon: Icon(
          color: isFavourite ? kFavouriteRed : null,
          isFavourite ? IconsaxPlusBold.heart : IconsaxPlusLinear.heart,
        ),
        action: () async {
          final result = (await ref.read(userProvider.notifier).setAsFavorite(
                    !isFavourite,
                    item?.id ?? "",
                  ))
              ?.body;

          if (result != null) {
            ref.read(playBackModel.notifier).update((state) => state?.updateUserData(result));
          }
        },
      ),
      ItemActionButton(
        label: Text(context.localized.stop),
        action: () async => ref.read(videoPlayerProvider).stop(),
        icon: const Icon(Icons.close_rounded),
      ),
    ];

    return Padding(
      padding: MediaQuery.paddingOf(context).copyWith(
        left: isDesktop ? 0 : 8,
        right: isDesktop ? 0 : 8,
        top: 0,
        bottom: isDesktop ? 0 : MediaQuery.paddingOf(context).bottom,
      ),
      // Up opens the player, and the bar follows the finger up only: pulled
      // down it stays where it is rather than sliding off its place.
      child: Dismissible(
        key: const Key("CurrentlyPlayingBar"),
        confirmDismiss: (direction) async {
          await _openFullScreenPlayer();
          return false;
        },
        direction: DismissDirection.up,
        child: _PlayerBarSurface(
          frosted: !showsVideo,
          seeThrough: !ref.watch(lowMemoryProvider.select((value) => value.uses(LowMemoryPart.chromeBlur))),
          height: floatingPlayerHeight(context),
          onLongPress: () => FladderSnack.show(context.localized.playerBarSwipeHint, context: context),
          // The bar itself runs the width of the page, under the side bar
          // as everything does; what is in it keeps clear of the bar, or
          // the thumbnail and its title sat under the settings entry.
          sideBarWidth: AdaptiveLayout.of(context).sideBarWidth,
          // The bar's controls are the player's, on the app's surface: drawn
          // as the full player draws its own (each its own capsule in glass,
          // the transport sharing one), cast and volume with them rather
          // than as the chrome's icon buttons they fell back to.
          child: PlayerControlPlace(
            overMedia: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                return switch (item) {
                AudioModel audioItem => MusicFloatingPlayerBarContent(
                    constraints: constraints,
                    item: audioItem,
                    itemActions: itemActions,
                    showExpandButton: showExpandButton,
                    onShowExpandButton: _setShowExpandButton,
                    openFullScreenPlayer: _openFullScreenPlayer,
                  ),
                _ => VideoFloatingPlayerBarContent(
                    constraints: constraints,
                    item: item,
                    itemActions: itemActions,
                    showExpandButton: showExpandButton,
                    onShowExpandButton: _setShowExpandButton,
                    openFullScreenPlayer: _openFullScreenPlayer,
                  ),
                };
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The bar's own surface, in the chosen look: the app's card in Classic and
/// Spotlight (whose controls are what stays quiet until landed on), a
/// frosted capsule in Glass - see-through to the page under it, a hairline
/// round it, and the content kept clear of the round ends.
class _PlayerBarSurface extends StatelessWidget {
  const _PlayerBarSurface({
    required this.height,
    required this.sideBarWidth,
    required this.onLongPress,
    required this.frosted,
    required this.seeThrough,
    required this.child,
  });

  /// Glass frosts the page under the bar - unless a video plays in it: the
  /// blur ran again with every frame of it, the whole time.
  final bool frosted;

  /// Off while [ChromeFrost] does not blur: words over a sharp page would
  /// not be readable.
  final bool seeThrough;

  final double height;
  final double sideBarWidth;
  final VoidCallback onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final colors = Theme.of(context).colorScheme;
    final glass = look.look == ButtonLook.glass;
    final radius = glass
        ? BorderRadius.circular(height / 2)
        : FladderTheme.defaultShape.borderRadius.resolve(Directionality.of(context));
    // Far enough in that the thumbnail and the last control sit inside the
    // round ends rather than under them.
    final ends = glass ? height * 0.18 : 0.0;

    Widget surface = Container(
      height: height,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        // Glass is the frosted panel's own see-through fill over a blur of
        // the page (added below); the opaque grey it had read as no glass.
        color: glass
            ? (frosted && seeThrough ? LookPanel.fillFor(look.look, colors) : LookPanel.solidPaneFor(colors))
            : colors.surfaceContainerLow,
        borderRadius: radius,
        border: glass && look.secondaryBorder != null ? Border.all(color: look.secondaryBorder!) : null,
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Padding(
            // Glass's capsule starts after the side bar (below), the others
            // run under it and keep their content clear of it.
            padding: EdgeInsetsDirectional.only(start: (glass ? 0 : sideBarWidth) + ends, end: ends),
            // The progress line along the bottom stays on the capsule's
            // straight edge: the round ends curved up through it and cut it
            // off.
            child: glass ? PlayerBarRoundEnds(inset: height / 2 - ends, child: child) : child,
          ),
          // Dimmed with the page under a dialog, the thumbnail's picture
          // too (see ModalDimmed.coveredInside).
          const Positioned.fill(child: ModalDimCover()),
        ],
      ),
    );
    if (glass && frosted) {
      // The page under the bar, frosted. The bar's ticking content sits in a
      // boundary of its own, which spares the UI thread repainting it; the
      // blur itself is redone with every frame that changes under or in it.
      surface = ClipRRect(
        borderRadius: radius,
        child: ChromeFrost(child: RepaintBoundary(child: surface)),
      );
    }
    // The long press is a finger's hint about the swipes; it is no stop for
    // the remote, which used to land on the whole bar before its controls.
    final bar = InkWell(
      canRequestFocus: false,
      onLongPress: onLongPress,
      borderRadius: radius,
      child: surface,
    );
    // A capsule floats: run under the side bar, its round end sat under the
    // rail (the avatar drawn over it) and its other end met the window's
    // edge. It stands clear of both, as far from either side.
    if (!glass || sideBarWidth == 0) return bar;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: sideBarWidth + 4, end: 8),
      child: bar,
    );
  }
}
