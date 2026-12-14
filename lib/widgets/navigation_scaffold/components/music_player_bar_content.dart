import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:overflow_view/overflow_view.dart';

import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/video_player/audio_player_full_screen.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/shared/clickable_text.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/theme_overwrite.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/routes/opened_from_player.dart';

class MusicFloatingPlayerBarContent extends ConsumerWidget {
  const MusicFloatingPlayerBarContent({
    super.key,
    required this.constraints,
    required this.item,
    required this.itemActions,
    required this.showExpandButton,
    required this.onShowExpandButton,
    required this.openFullScreenPlayer,
  });

  final BoxConstraints constraints;
  final AudioModel item;
  final List<ItemActionButton> itemActions;
  final bool showExpandButton;
  final ValueChanged<bool> onShowExpandButton;
  final VoidCallback openFullScreenPlayer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playbackState = ref.watch(
      mediaPlaybackProvider.select(
        (state) => (
          state: state.state,
          duration: state.duration,
          playing: state.playing,
          shuffleEnabled: state.shuffleEnabled,
          repeatMode: state.repeatMode,
        ),
      ),
    );
    final viewSize = AdaptiveLayout.viewSizeOf(context);

    final playerVolume = ref.watch(videoPlayerSettingsProvider.select((value) => value.volume));

    final pointer = AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer;

    double opacity = 1.0;
    // Glass: the capsule's own pane, its round ends and all; a tint over the
    // content between the ends drew a square-ended slab inside it.
    final glass = ButtonLookData.of(context).look == ButtonLook.glass;
    final gap = playerControlGap(context, 0);

    return ThemeOverwrite(
      image: item.getPosters?.primary?.imageProvider,
      child: (context) {
        return Container(
          color: glass ? null : Theme.of(context).colorScheme.primary.withAlpha(25),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Row(
                    spacing: 12,
                    mainAxisSize: MainAxisSize.max,
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Row(
                          spacing: 12,
                          children: [
                            if (playbackState.state == VideoPlayerState.minimized)
                              FloatingPlayerBarPreview(
                                showExpandButton: showExpandButton,
                                onShowExpandButton: onShowExpandButton,
                                openFullScreenPlayer: openFullScreenPlayer,
                                child: FladderImage(image: item.images?.primary, fit: BoxFit.cover),
                              ),
                            Expanded(
                              child: ClipRRect(
                                child: StatefulBuilder(
                                  builder: (context, setState) {
                                    return Dismissible(
                                      key: ValueKey(item.id),
                                      direction: DismissDirection.horizontal,
                                      onUpdate: (details) {
                                        final delta = details.progress;
                                        setState(() {
                                          opacity = (1.0 - (delta * 3)).clamp(0.0, 1.0);
                                        });
                                      },
                                      confirmDismiss: (direction) async {
                                        if (direction == DismissDirection.startToEnd) {
                                          ref.read(videoPlayerProvider).skipToPrevious();
                                        } else if (direction == DismissDirection.endToStart) {
                                          ref.read(videoPlayerProvider).skipToNext();
                                        }
                                        return false;
                                      },
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.max,
                                        children: [
                                          Flexible(
                                            child: ClickableText(
                                              text: item.name,
                                              opacity: opacity,
                                              style: Theme.of(context).textTheme.titleMedium,
                                              maxLines: 1,
                                              onTap: () => item.openFromPlayer(context),
                                            ),
                                          ),
                                          if (item.albumArtists.isNotEmpty)
                                            Flexible(
                                              child: ClickableText(
                                                text: item.albumArtists.map((e) => e.name).join(', '),
                                                overflow: TextOverflow.ellipsis,
                                                opacity: 0.65 * opacity,
                                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                                  color: Theme.of(
                                                    context,
                                                  ).colorScheme.onSurface.withValues(alpha: 0.65),
                                                ),
                                                maxLines: 1,
                                                onTap: () {
                                                  final artistModel = item.artistModel;
                                                  if (artistModel != null) {
                                                    artistModel.openFromPlayer(context);
                                                  }
                                                },
                                              ),
                                            ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (viewSize > ViewSize.phone)
                        Expanded(
                          child: Row(
                            spacing: 4,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Consumer(
                                builder: (context, ref, _) {
                                  // By the second: the clock shows no finer.
                                  final pos = ref.watch(
                                    mediaPlaybackProvider.select((s) => Duration(seconds: s.position.inSeconds)),
                                  );
                                  return Flexible(
                                    child: Text(
                                      "${pos.readAbleDuration} / ${playbackState.duration.readAbleDuration}",
                                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                        color: Theme.of(context).colorScheme.onSurface.withAlpha(125),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              // The video bar's transport: one capsule in glass.
                              // Its capsule as tall as the capsules beside it.
                              MinimizedControlGroup(
                                inset: 2,
                                children: [
                                  MinimizedIconButton(
                                    tooltip: audioPreviousLabel(context),
                                    onPressed: () => ref.read(videoPlayerProvider).skipToPrevious(),
                                    icon: const Icon(IconsaxPlusLinear.previous),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                    child: PlayerPlayButton(
                                      size: glass ? 40 : 44,
                                      playing: playbackState.playing,
                                      onPressed: () => ref.read(videoPlayerProvider.notifier).userPlayOrPause(),
                                    ),
                                  ),
                                  MinimizedIconButton(
                                    tooltip: audioNextLabel(context),
                                    onPressed: () => ref.read(videoPlayerProvider).skipToNext(),
                                    icon: const Icon(IconsaxPlusLinear.next),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )
                      else ...[
                        // A phone has room for play and a way to the rest:
                        // the skips, shuffle, repeat, stop and the track's
                        // menu all wait behind the ⋯, as a narrow player
                        // sheds into its own.
                        PlayerPlayButton(
                          size: 40,
                          playing: playbackState.playing,
                          // Through the group while in SyncPlay; the raw
                          // toggle used to bypass it here.
                          onPressed: () => ref.read(videoPlayerProvider.notifier).userPlayOrPause(),
                        ),
                        MinimizedIconButton(
                          tooltip: context.localized.options,
                          onPressed: () => _showPhoneMenu(
                            context,
                            ref,
                            shuffleEnabled: playbackState.shuffleEnabled,
                            repeatMode: playbackState.repeatMode,
                          ),
                          icon: const Icon(IconsaxPlusLinear.more),
                        ),
                      ],
                      if (viewSize > ViewSize.phone)
                        Expanded(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            // Glass's capsules apart, as on every row of them.
                            spacing: gap,
                            children: [
                              AudioShuffleButton(enabled: playbackState.shuffleEnabled),
                              AudioRepeatButton(mode: playbackState.repeatMode),
                              // The video player's volume on a desk: one
                              // button, the slider unrolling above it on
                              // hover, scrolling over it changes it. A touch
                              // screen keeps its mute next to the device's
                              // own keys.
                              if (pointer)
                                const VideoVolumeSlider(collapsed: true)
                              else
                                MinimizedIconButton(
                                  tooltip: context.localized.mute,
                                  onPressed: () => ref.read(videoPlayerSettingsProvider.notifier).toggleMute(),
                                  icon: Icon(volumeIcon(playerVolume)),
                                ),
                              Flexible(
                                // The ⋯ every other minimized surface has - the
                                // Iconsax glyph and a menu that opens over the
                                // router too - in place of Material's own
                                // three dots.
                                child: OverflowView.flexible(
                                  spacing: gap,
                                  builder: (context, remainingItemCount) => MinimizedOverflowButton(
                                    entries: itemActions.sublist(itemActions.length - remainingItemCount),
                                  ),
                                  children: itemActions.map(minimizedActionButton).toList(),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              FloatingPlayerBarProgress(
                // Through userSeek, as the video bar does: a raw seek never
                // reached a SyncPlay group. It resumes playing by itself.
                onSeek: (pos) => ref.read(videoPlayerProvider.notifier).userSeek(pos),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The phone bar's ⋯: what the wider bar shows as buttons, then the
  /// track's own menu - favourite, playlists and the rest - in the app's one
  /// item sheet, with stop at the end.
  void _showPhoneMenu(
    BuildContext context,
    WidgetRef ref, {
    required bool shuffleEnabled,
    required AudioRepeatMode repeatMode,
  }) {
    void updateUserData(UserData? newData) {
      if (newData == null) return;
      ref.read(playBackModel.notifier).update((state) => state?.updateUserData(newData));
    }

    showItemActionsSheet(
      context,
      ref,
      item,
      onUserDataChanged: updateUserData,
      actions: [
        ItemActionButton(
          label: Text(audioPreviousLabel(context)),
          icon: const Icon(IconsaxPlusLinear.previous),
          action: () => ref.read(videoPlayerProvider).skipToPrevious(),
        ),
        ItemActionButton(
          label: Text(audioNextLabel(context)),
          icon: const Icon(IconsaxPlusLinear.next),
          action: () => ref.read(videoPlayerProvider).skipToNext(),
        ),
        ItemActionButton(
          selected: shuffleEnabled,
          label: Text(context.localized.audioPlayerShuffle),
          icon: const Icon(IconsaxPlusLinear.shuffle),
          action: () => ref.read(videoPlayerProvider).setShuffleEnabled(!shuffleEnabled),
        ),
        ItemActionButton(
          selected: repeatMode != AudioRepeatMode.off,
          label: Text(audioRepeatLabel(context, repeatMode)),
          icon: Icon(audioRepeatIcon(repeatMode)),
          action: () => ref.read(videoPlayerProvider).setAudioRepeatMode(repeatMode.next),
        ),
        ItemActionDivider(),
        ...item.generateActions(
          context,
          ref,
          exclude: {ItemActions.play, ItemActions.refreshMetaData},
          onUserDataChanged: updateUserData,
        ),
        ItemActionDivider(),
        ItemActionButton(
          label: Text(context.localized.stop),
          icon: const Icon(Icons.close_rounded),
          action: () => ref.read(videoPlayerProvider).stop(),
        ),
      ],
    );
  }
}
