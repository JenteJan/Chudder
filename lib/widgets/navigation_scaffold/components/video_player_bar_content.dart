import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/minimized_segment_skip.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_utils.dart';
import 'package:chudder/routes/opened_from_player.dart';

class VideoFloatingPlayerBarContent extends ConsumerWidget {
  const VideoFloatingPlayerBarContent({
    super.key,
    required this.constraints,
    required this.item,
    required this.itemActions,
    required this.showExpandButton,
    required this.onShowExpandButton,
    required this.openFullScreenPlayer,
  });

  final BoxConstraints constraints;
  final ItemBaseModel? item;
  final List<ItemActionButton> itemActions;
  final bool showExpandButton;
  final ValueChanged<bool> onShowExpandButton;
  final VoidCallback openFullScreenPlayer;

  /// Room the bar keeps for the title, however much the controls would like:
  /// enough for a few letters of what is playing.
  static const _minTitleWidth = 72.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playbackState = ref.watch(
      mediaPlaybackProvider.select((state) => (state: state.state, duration: state.duration, playing: state.playing)),
    );
    final player = ref.read(videoPlayerProvider);
    final nextVideo = ref.watchEveryCopy(playBackModel, (value) => value?.nextVideo);
    // Same window the fullscreen next-up card uses as its fallback rule; a
    // boolean select so the bar doesn't rebuild on every position tick.
    final inNextUpWindow =
        nextVideo != null &&
        ref.watch(
          mediaPlaybackProvider.select(
            (s) => s.duration > const Duration(seconds: 40) && (s.duration - s.position) < const Duration(seconds: 32),
          ),
        );

    final minimized = playbackState.state == VideoPlayerState.minimized;
    // The row's height, less the progress strip, the padding and the card's
    // margins around the thumbnail - which sets the thumbnail's width.
    final rowHeight = math.max(0.0, constraints.maxHeight - 12 - 12);
    final previewWidth = minimized ? math.max(0.0, rowHeight - 8) * 16 / 9 + 8 : 0.0;
    final free = math.max(0.0, constraints.maxWidth - 12 - previewWidth - (minimized ? 24 : 12));
    // The title keeps a share of the row and the controls take the rest -
    // at least half, as before. A title rarely needs more than a third of a
    // wide bar, and the controls shed whatever the row leaves them no room
    // for; on a phone the title keeps only a few letters, or play and its
    // menu would not both fit.
    final controlsWidth = math
        .max(free * 0.5, free - math.max(_minTitleWidth, free * 0.35))
        .clamp(0.0, free)
        .toDouble();

    return Column(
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
                if (minimized)
                  FloatingPlayerBarPreview(
                    ratio: 16 / 9,
                    showExpandButton: showExpandButton,
                    onShowExpandButton: onShowExpandButton,
                    openFullScreenPlayer: openFullScreenPlayer,
                    child:
                        player.videoWidget(const ValueKey("mini_player_video"), BoxFit.fitHeight) ??
                        const SizedBox.shrink(),
                  ),
                Expanded(
                  child: FloatingPlayerBarTitle(
                    title: item?.title ?? "",
                    subtitle: inNextUpWindow
                        ? "${context.localized.upNext}: ${nextVideo.detailedName(context.localized) ?? nextVideo.title}"
                        : item?.detailedName(context.localized) ?? "",
                    onTap: () => item?.openFromPlayer(context),
                  ),
                ),
                // At most their share, and no wider than what they keep:
                // the room a narrow bar's controls shed goes back to the
                // title, which was cut to a few letters beside empty space.
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: controlsWidth),
                  child: VideoPlayerBarControls(
                    width: controlsWidth,
                    wide: constraints.maxWidth > 640,
                    playing: playbackState.playing,
                    duration: playbackState.duration,
                    inNextUpWindow: inNextUpWindow,
                    itemActions: itemActions,
                  ),
                ),
              ],
            ),
          ),
        ),
        FloatingPlayerBarProgress(
          // Through userSeek, not the raw player: while in a SyncPlay group
          // the raw path never told the server, so a scrub here silently got
          // reverted by the next group command. userSeek also resumes
          // playback itself when it was playing.
          onSeek: (pos) => ref.read(videoPlayerProvider.notifier).userSeek(pos),
        ),
      ],
    );
  }
}

/// The bar's controls: the full player's pieces at the bar's size, in the
/// full player's order - previous, -10, play, +30, next - with volume,
/// SyncPlay, cast and the way into the floating window around them.
///
/// What does not fit is shed the way a narrow full player sheds, rarest
/// first, into the ⋯ at the end: the time first, then the idle SyncPlay and
/// cast, previous/next, volume, stop, and -10/+30 last of all. Play never
/// goes, nor does a skip-intro on offer. During the credits next moves up to
/// stay in view, lit, as the full player's card does.
class VideoPlayerBarControls extends ConsumerWidget {
  const VideoPlayerBarControls({
    required this.width,
    required this.wide,
    required this.playing,
    required this.duration,
    required this.inNextUpWindow,
    required this.itemActions,
    super.key,
  });

  final double width;

  /// The whole bar is wide: the skip button spells out what it skips.
  final bool wide;
  final bool playing;
  final Duration duration;
  final bool inNextUpWindow;

  /// The bar's own actions (favourite, stop), last in the row.
  final List<ItemActionButton> itemActions;

  /// Between the bare controls in glass's second capsule: none, as in the
  /// transport's capsule - the squares already keep room round the glyphs.
  static const double _groupSpacing = 0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handheld = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final glass = ButtonLookData.of(context).look == ButtonLook.glass;
    // In glass the transport's capsule stands as tall as the capsules beside
    // it: play a little smaller, the capsule close round it.
    final playSize = handheld || glass ? 40.0 : 44.0;
    const groupInset = 2.0;
    // What an icon control takes in the row: its square and the room after it.
    // Glass groups the controls after the transport in a capsule of their own
    // (below), bare inside it: a capsule each made glass's row the widest, and
    // it shed the heart and volume the other looks keep at the same width.
    final icon = glass ? minimizedButtonSize + _groupSpacing : minimizedBarStride(context);
    final gap = playerControlGap(context, 0);
    final canFloat = canUseFloatingVideoWindow(context, ref);
    final hasPrevious = ref.watch(playBackModel.select((value) => value?.previousVideo != null));
    final hasNext = ref.watch(playBackModel.select((value) => value?.nextVideo != null));
    final syncPlayActive = ref.watch(isSyncPlayActiveProvider);
    final casting = ref.watch(castProvider.select((value) => value.isConnected));
    final skipOffered = minimizedSegmentSkipOffered(ref);
    final volume = ref.watch(videoPlayerSettingsProvider.select((value) => value.internalVolume));
    final notifier = ref.read(videoPlayerProvider.notifier);
    final timeText = "${duration.readAbleDuration} / ${duration.readAbleDuration}";

    // Previous and next come as a pair, the one there is nothing for
    // disabled (and left out of the ⋯), as in the player.
    final steps = hasPrevious || hasNext;
    final previous = steps
        ? ShedControl(
            width: icon,
            priority: 12,
            group: #steps,
            child: const MinimizedStepButton(next: false),
            menuEntry: hasPrevious
                ? ItemActionButton(
                    label: Text(context.localized.prevVideo),
                    icon: const Icon(IconsaxPlusLinear.previous),
                    action: () => ref.read(videoPlayerProvider).loadPreviousVideo(),
                  )
                : null,
          )
        : null;
    final seekBack = ShedControl(
      width: icon,
      priority: 6,
      group: #seek,
      child: const MinimizedSeekButton(forward: false),
      menuEntry: ItemActionButton(
        label: Text(context.localized.seekBack),
        icon: const Icon(IconsaxPlusBroken.refresh),
        action: () => seekMinimized(ref, -playerSkipSeconds(ref, forward: false)),
      ),
    );
    final play = ShedControl(
      // Glass's capsule round the transport rides on play, which never goes.
      width: playSize + 8 + MinimizedControlGroup.extraWidth(context, inset: groupInset) + gap,
      priority: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: PlayerPlayButton(size: playSize, playing: playing, onPressed: () => notifier.userPlayOrPause()),
      ),
    );
    final seekForward = ShedControl(
      width: icon,
      priority: 6,
      group: #seek,
      child: const MinimizedSeekButton(forward: true),
      menuEntry: ItemActionButton(
        label: Text(context.localized.seekForward),
        icon: Transform.flip(flipX: true, child: const Icon(IconsaxPlusBroken.refresh)),
        action: () => seekMinimized(ref, playerSkipSeconds(ref, forward: true)),
      ),
    );
    final next = steps
        ? ShedControl(
            width: icon,
            // Lights up during the credits so the bar gets the same "next
            // episode is ready" cue the fullscreen card gives - and stays in
            // view for it.
            priority: inNextUpWindow ? 2 : 12,
            group: inNextUpWindow ? null : #steps,
            child: MinimizedStepButton(next: true, highlight: inNextUpWindow),
            menuEntry: hasNext
                ? ItemActionButton(
                    label: Text(context.localized.nextVideo),
                    icon: const Icon(IconsaxPlusLinear.next),
                    action: () => ref.read(videoPlayerProvider).loadNextVideo(),
                  )
                : null,
          )
        : null;

    final controls = <ShedControl>[
      ShedControl(
        width: timeText.length * 7.0 + 8,
        priority: 20,
        child: Consumer(
          builder: (context, ref, _) {
            // By the second: the clock shows no finer.
            final pos = ref.watch(mediaPlaybackProvider.select((s) => Duration(seconds: s.position.inSeconds)));
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                "${pos.readAbleDuration} / ${duration.readAbleDuration}",
                maxLines: 1,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurface.withAlpha(125)),
              ),
            );
          },
        ),
      ),
      // Intro/recap/commercial skip: the fullscreen controls that normally
      // offer it are gone while minimized.
      if (skipOffered)
        ShedControl(
          width: MinimizedSkipButton.widthFor(compact: !wide) + 8,
          priority: 0,
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: MinimizedSegmentSkip(
              builder: (context, segment, skip, dimmed) =>
                  MinimizedSkipButton(segment: segment, onSkip: skip, dimmed: dimmed, compact: !wide, maxWidth: 220),
            ),
          ),
        ),
      ?previous,
      seekBack,
      play,
      seekForward,
      ?next,
      // The full player's volume button: hovering unrolls the slider above
      // it, scrolling over either changes it, a click mutes. On a phone and
      // a TV there is no hover, and it is the mute the bar always had.
      // Not for a cast device whose volume is fixed.
      if (!ref.watch(castVolumeFixedProvider))
        ShedControl(
          width: icon + 4,
          priority: 10,
          child: const VideoVolumeSlider(collapsed: true),
          // Folded away it still sets a level, not only a mute.
          menuEntry: minimizedVolumeEntry(context, volume),
        ),
      // In a group it says what the group is doing, which is worth the room;
      // outside one it is only a way in, and among the first to fold away.
      ShedControl(
        width: syncPlayActive ? 112 + gap : icon,
        priority: syncPlayActive ? 3 : 16,
        // The height of the buttons beside it: a value button stands a little
        // taller, and in glass its capsule was the one odd size in the row.
        child: SizedBox(height: minimizedBarButtonSize(context), child: const SyncPlayButton(inPlayer: true)),
        menuEntry: syncPlayMenuAction(context),
      ),
      if (castSupported)
        ShedControl(
          width: icon,
          // While casting the bar is the remote, and this is the way to the
          // device: stop casting, or switch.
          priority: casting ? 4 : 16,
          child: const CastButton(),
          menuEntry: castMenuAction(context, ref),
        ),
      // Only offered for playback the window can actually show; the bar is
      // the only option for audio and casting. Kept in view ahead of almost
      // everything: it used to be one of the actions, and the first to vanish
      // into the menu.
      if (canFloat)
        ShedControl(
          width: icon,
          priority: 1,
          child: MinimizedIconButton(
            tooltip: context.localized.playerFloatingWindow,
            onPressed: () => ref.read(floatingVideoWindowOverrideProvider.notifier).state = true,
            icon: const Icon(Icons.picture_in_picture_alt_rounded),
          ),
          menuEntry: ItemActionButton(
            label: Text(context.localized.playerFloatingWindow),
            icon: const Icon(Icons.picture_in_picture_alt_rounded),
            action: () => ref.read(floatingVideoWindowOverrideProvider.notifier).state = true,
          ),
        ),
      for (final (index, action) in itemActions.indexed)
        ShedControl(
          width: icon,
          // The last of them is stop, which outlasts the rest.
          priority: index == itemActions.length - 1 ? 8 : 14,
          child: minimizedActionButton(action),
          menuEntry: action,
        ),
    ];

    // Glass: the two capsules' room round their rows and the gap between.
    final groups = glass ? MinimizedControlGroup.extraWidth(context, inset: groupInset) + gap : 0.0;
    final shed = shedControls(controls, width - groups, overflowWidth: icon);
    final transport = {
      ?previous?.child,
      seekBack.child,
      play.child,
      seekForward.child,
      ?next?.child,
    };
    final overflow = shed.menu.isEmpty ? null : MinimizedOverflowButton(entries: shed.menu);
    final List<Widget> row;
    final lastTransport = shed.kept.lastIndexWhere(transport.contains);
    if (glass && lastTransport >= 0 && (lastTransport < shed.kept.length - 1 || overflow != null)) {
      // The rest after the transport - volume, SyncPlay, cast, the window,
      // the heart, stop and the ⋯ - share the second capsule.
      row = [
        ...groupTransport(inset: groupInset, shed.kept.take(lastTransport + 1).toList(), transport),
        MinimizedControlGroup(
          inset: groupInset,
          spacing: _groupSpacing,
          children: [...shed.kept.skip(lastTransport + 1), ?overflow],
        ),
      ];
    } else {
      row = [
        // Grouped as the full player's transport: one capsule in glass.
        ...groupTransport(inset: groupInset, shed.kept, transport),
        // The colour of its neighbours: it had a dimmer one of its own.
        ?overflow,
      ];
    }
    return Align(
      alignment: Alignment.centerRight,
      widthFactor: 1,
      // Widths above are what the controls usually take; should one come out
      // wider (a long SyncPlay word, a large text scale) the row gives a
      // little rather than spilling over the title.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          // Glass's capsules apart, as on every row of them.
          spacing: gap,
          children: row,
        ),
      ),
    );
  }
}
