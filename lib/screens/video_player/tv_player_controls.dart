import 'dart:async';

import 'package:async/async.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/providers/player_controls_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/default_title_bar.dart';
import 'package:chudder/screens/shared/media/components/item_logo.dart';
import 'package:chudder/screens/video_player/components/subtitle_timing_notice.dart';
import 'package:chudder/screens/video_player/components/syncplay_command_indicator.dart';
import 'package:chudder/screens/video_player/components/video_playback_information.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/routes/opened_from_player.dart';
import 'package:chudder/screens/video_player/components/video_player_quality_controls.dart';
import 'package:chudder/screens/video_player/components/video_player_scaling_indicator.dart';
import 'package:chudder/screens/video_player/components/video_player_screenshot_indicator.dart';
import 'package:chudder/screens/video_player/components/video_player_seek_indicator.dart';
import 'package:chudder/screens/video_player/components/video_player_speed_indicator.dart';
import 'package:chudder/screens/video_player/components/video_player_volume_indicator.dart';
import 'package:chudder/screens/video_player/components/video_progress_bar.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/util/media_keys.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/input_handler.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/fade_and_drop.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';
import 'package:chudder/screens/video_player/components/media_info_tag.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/playback_play_button.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

class TvPlayerControls extends ConsumerStatefulWidget {
  final Function(bool value) showGuide;

  const TvPlayerControls({
    required this.showGuide,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _TvPlayerControlsState();
}

class _TvPlayerControlsState extends ConsumerState<TvPlayerControls> {
  final GlobalKey _bottomControlsKey = GlobalKey();

  late final initInputDevice = AdaptiveLayout.inputDeviceOf(context);

  late RestartableTimer timer = RestartableTimer(
    const Duration(seconds: 5),
    () => mounted ? toggleOverlay(value: false) : null,
  );

  final fadeDuration = const Duration(milliseconds: 350);
  bool showOverlay = true;
  bool wasPlaying = false;
  SystemUiMode? _currentSystemUiMode;

  /// Play, pause, stop, next and the rest, from a remote or from the
  /// television itself over HDMI-CEC.
  late final PlayerMediaKeys _mediaKeys = PlayerMediaKeys((command) {
    if (mounted) ref.read(videoPlayerProvider.notifier).mediaCommand(command, MediaCommandSource.keyEvent);
  });

  @override
  void initState() {
    super.initState();
    timer.reset();
    _mediaKeys.attach();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page opened from the player leaves it as Back does.
    bindPlayerExit(this, context, () => leavePlayer(context));
  }

  @override
  void dispose() {
    unbindPlayerExit(this);
    _mediaKeys.detach();
    // The fade-out timer outlived the controls and fired on a dead state.
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The next channel opening brings the controls up; they stay until it
    // plays (see [toggleOverlay]), then hide as usual.
    ref.listen(mediaPlaybackProvider.select((value) => value.awaitingFirstFrame), (previous, opening) {
      if (opening) {
        toggleOverlay(value: true);
      } else {
        timer.reset();
      }
    });
    return Listener(
      onPointerSignal: setVolume,
      child: InputHandler(
        autoFocus: true,
        keyMap: ref.watch(videoPlayerSettingsProvider.select((value) => value.currentShortcuts)),
        keyMapResult: _onKey,
        onKeyEvent: _wakeControls,
        child: PopScope(
          canPop: false,
          // Back, backspace and the mouse's back button leave the player,
          // not the film: it drops to the minimized surfaces and plays on.
          // Stopping is the close button's job.
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            // The subtitle timing open over the picture goes first.
            if (ref.read(subtitleTimingProvider.notifier).back()) return;
            leavePlayer(context);
          },
          // On the picture, whatever the app's theme: white controls with
          // the look's marks made for video. The icon buttons here used to
          // take the app's tinted grey, the SyncPlay one beside them white.
          child: MediaControlsTheme(
            child: MouseRegion(
              cursor: showOverlay ? SystemMouseCursors.basic : SystemMouseCursors.none,
              // Not when a pad takes over: the app shuts the pointer out then
              // (see InputDetector), which reads here as the mouse leaving.
              onExit: (event) {
                if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) return;
                toggleOverlay(value: false);
              },
              onEnter: (event) => toggleOverlay(value: true),
              onHover: AdaptiveLayout.of(context).isDesktop || kIsWeb ? (event) => toggleOverlay(value: true) : null,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: initInputDevice == InputDevice.pointer
                          ? () => ref.read(videoPlayerProvider.notifier).userPlayOrPause()
                          : () => toggleOverlay(),
                      onDoubleTap:
                          initInputDevice == InputDevice.pointer ? () => fullScreenHelper.toggleFullScreen(ref.read) : null,
                    ),
                  ),
                  if (AdaptiveLayout.of(context).isDesktop)
                    Consumer(builder: (context, ref, child) {
                      final playing = ref.watch(mediaPlaybackProvider.select((value) => value.playing));
                      // Not over a wait either: play is the play button's spinner then.
                      final buffering = ref.watch(mediaPlaybackProvider.select((value) => value.buffering)) ||
                          ref.watch(playbackLoadingProvider);
                      return playButton(playing, buffering);
                    }),
                  IgnorePointer(
                    ignoring: !showOverlay,
                    // Gone once faded out, rather than rebuilding the hidden
                    // bar with every position tick.
                    child: FadeAndDrop(
                      duration: fadeDuration,
                      visible: showOverlay,
                      child: Column(
                        children: [
                          topButtons(context),
                          const Spacer(),
                          bottomButtons(context),
                        ],
                      ),
                    ),
                  ),
                  const VideoPlayerSeekIndicator(),
                  const VideoPlayerVolumeIndicator(),
                  const VideoPlayerSpeedIndicator(),
                  const VideoPlayerScreenshotIndicator(),
                  // A computer started as a media centre (--htpc) plays here.
                  if (VideoHotKeys.cycleUpscaling.appliesHere) const VideoPlayerScalingIndicator(),
                  SubtitleTimingBar(controlsVisible: showOverlay),
                  const SubtitleTimingNoticeLayer(),
                  const SyncPlayCommandIndicator(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget playButton(bool playing, bool buffering) {
    return Align(
      alignment: Alignment.center,
      child: AnimatedScale(
        curve: Curves.easeInOutCubicEmphasized,
        scale: playing
            ? 0
            : buffering
                ? 0
                : 1,
        duration: const Duration(milliseconds: 250),
        // The player's play button, and through userPlayOrPause: the raw
        // play() it called resumed only this screen and never told a
        // SyncPlay group, whose next command paused it again.
        child: PlayerPlayButton(
          size: 88,
          playing: false,
          onPressed: playing || buffering ? null : () => ref.read(videoPlayerProvider.notifier).userPlayOrPause(),
        ),
      ),
    );
  }

  Widget topButtons(BuildContext context) {
    final channel = ref.watchEveryCopy(playBackModel, (value) => value is TvPlaybackModel ? value.channel : null);
    final maxHeight = 150.clamp(50, (MediaQuery.sizeOf(context).height * 0.25).clamp(51, double.maxFinite)).toDouble();
    return Container(
      decoration: BoxDecoration(
          gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.black.withValues(alpha: 0.8),
          Colors.black.withValues(alpha: 0),
        ],
      )),
      child: Padding(
        padding: MediaQuery.paddingOf(context).copyWith(bottom: 0, top: 0),
        child: Container(
          alignment: Alignment.topCenter,
          child: Column(
            children: [
              const Align(
                alignment: Alignment.topRight,
                child: DefaultTitleBar(),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  spacing: 16,
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (channel != null)
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: maxHeight,
                                ),
                                child: ItemLogo(
                                  item: channel,
                                  imageAlignment: Alignment.topLeft,
                                  textStyle: Theme.of(context).textTheme.headlineLarge,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    // In-player access to the SyncPlay sheet (join/leave, state,
                    // playback-offset trim).
                    const SyncPlayButton(),
                    if (initInputDevice == InputDevice.touch)
                      Align(
                        alignment: Alignment.centerRight,
                        child: MinimizedIconButton(
                          tooltip: context.localized.stop,
                          overMedia: true,
                          onPressed: () => closePlayer(),
                          icon: const Icon(LookCloseButton.glyph),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget bottomButtons(BuildContext context) {
    return Consumer(builder: (context, ref, child) {
      final bitRateOptions = ref.watch(playBackModel.select((value) => value?.bitRateOptions));
      final isTvModel = ref.watch(playBackModel.select((value) => value.runtimeType == TvPlaybackModel));
      return Container(
        key: _bottomControlsKey, // Add key to measure height
        decoration: BoxDecoration(
            gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withValues(alpha: 0.8),
            Colors.black.withValues(alpha: 0),
          ],
        )),
        child: Padding(
          padding: MediaQuery.paddingOf(context).add(
            const EdgeInsets.symmetric(horizontal: 16).copyWith(bottom: 12),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                // The bar alone follows the position; the buttons under it
                // do not rebuild with every tick.
                child: RepaintBoundary(
                  child: Consumer(builder: (context, ref, _) {
                    ref.watch(mediaPlaybackProvider.select((value) => (value.position, value.duration, value.buffer)));
                    return progressBar(ref.read(mediaPlaybackProvider));
                  }),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 6,
                children: [
                  Flexible(
                    flex: 2,
                    child: Row(
                      spacing: 4,
                      children: <Widget>[
                        MinimizedIconButton(
                          tooltip: context.localized.options,
                          overMedia: true,
                          onPressed: () => showVideoPlayerOptions(context),
                          icon: const Icon(IconsaxPlusLinear.more),
                        ),
                        MinimizedIconButton(
                          tooltip: context.localized.playerOpenGuide,
                          overMedia: true,
                          onPressed: () => widget.showGuide(true),
                          icon: const Icon(IconsaxPlusBold.slider_vertical),
                        ),
                      ],
                    ),
                  ),
                  if (!isTvModel) ...[
                    previousButton,
                    seekBackwardButton(ref),
                  ],
                  // The player's play button, round, as on every other player.
                  const PlaybackPlayButton(size: 54),
                  if (!isTvModel) ...[
                    seekForwardButton(ref),
                    nextVideoButton,
                  ],
                  Flexible(
                    flex: 2,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: 8,
                      children: [
                        if (initInputDevice == InputDevice.pointer || AdaptiveLayout.of(context).isDesktop)
                          MinimizedIconButton(
                            tooltip: context.localized.stop,
                            overMedia: true,
                            onPressed: () => closePlayer(),
                            icon: const Icon(LookCloseButton.glyph),
                          ),
                        const Spacer(),
                        if (AdaptiveLayout.viewSizeOf(context) >= ViewSize.tablet &&
                            ref.read(videoPlayerProvider).hasPlayer) ...{
                          if (bitRateOptions?.isNotEmpty == true)
                            MinimizedIconButton(
                              tooltip: context.localized.qualityOptionsTitle,
                              overMedia: true,
                              onPressed: () => openQualityOptions(context),
                              icon: const Icon(IconsaxPlusLinear.speedometer),
                            ),
                        },
                        if ((initInputDevice == InputDevice.pointer || AdaptiveLayout.of(context).isDesktop) &&
                            AdaptiveLayout.viewSizeOf(context) > ViewSize.phone) ...[
                          // Full screen before the volume: the slider keeps
                          // left and right for itself, and a remote could not
                          // get past it to a button after it.
                          const FullScreenButton(),
                          VideoVolumeSlider(
                            onChanged: () => resetTimer(),
                          ),
                        ]
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget progressBar(MediaPlaybackModel mediaPlayback) {
    return Consumer(
      builder: (context, ref, child) {
        final tvModel = ref.watch(playBackModel.select((value) => value is TvPlaybackModel ? value : null));
        final tvChannel = tvModel;
        final currentProgram = tvChannel?.playingProgram;
        // Once a second while live TV plays: the programme's clock moves on.
        final liveProgress = ref.watch(liveProgrammeProgressProvider);
        final playbackModel = ref.watch(playBackModel);
        final item = playbackModel?.item;
        final subLabel = currentProgram?.subLabel(context.localized);

        // Calculate duration and position based on program times if available
        late Duration displayDuration;
        late Duration displayPosition;

        if (currentProgram != null) {
          final now = DateTime.now();
          final start = currentProgram.startDate;
          final end = currentProgram.endDate;
          displayDuration = end.difference(start);
          displayPosition = now.isBefore(start) ? Duration.zero : now.difference(start);
        } else {
          displayDuration = (tvModel != null ? liveProgress?.duration : null) ?? tvModel?.duration ?? mediaPlayback.duration;
          displayPosition = (tvModel != null ? liveProgress?.position : null) ?? tvModel?.position ?? mediaPlayback.position;
        }

        final List<String?> details = currentProgram != null
            ? [
                currentProgram.name,
                if (subLabel != currentProgram.name) currentProgram.subLabel(context.localized),
                context.localized.endsAt(currentProgram.endDate),
              ]
            : [
                if (AdaptiveLayout.of(context).isDesktop) item?.label(context.localized),
                displayDuration.inMinutes < displayPosition.inMinutes
                    ? context.localized.endsAt(DateTime.now().add(Duration(
                        milliseconds: (displayDuration.inMilliseconds - displayPosition.inMilliseconds) ~/
                            ref.read(playbackRateProvider),
                      )))
                    : null
              ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: 4,
          children: [
            Row(
              spacing: 4,
              children: [
                Expanded(
                  child: Text(
                    details.nonNulls.join(' - '),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                    maxLines: 2,
                  ),
                ),
                if (playbackModel.labelWhileCasting(context, ref.read(videoPlayerProvider).castTranscoding) != null)
                  LookButton(
                    role: LookRole.secondary,
                    overMedia: true,
                    height: null,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    onTap: () => showVideoPlaybackInformation(context),
                    child: Text(
                      playbackModel.labelWhileCasting(context, ref.read(videoPlayerProvider).castTranscoding) ?? "",
                    ),
                  ),
                if (MediaInfoTag.textOf(playbackModel?.playingStreams) != null) ...{
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: MediaInfoTag(streams: playbackModel!.playingStreams!),
                    ),
                  ),
                },
              ],
            ),
            SizedBox(
              height: 25,
              child: VideoProgressBar(
                wasPlayingChanged: (value) => wasPlaying = value,
                wasPlaying: wasPlaying,
                duration: displayDuration,
                position: displayPosition,
                buffer: mediaPlayback.buffer,
                buffering: ref.watch(playbackLoadingProvider),
                timerReset: () => timer.reset(),
                onPositionChanged: (position) {
                  //Disable seeking for live TV for now
                  return;
                  // if (position.inMilliseconds > displayPosition.inMilliseconds) {
                  //   return null;
                  // }
                  // final maxSeekBackDuration = displayDuration;
                  // final seekDifference = displayPosition - position;
                  // if (maxSeekBackDuration.inMilliseconds < seekDifference.inMilliseconds) {
                  //   return null;
                  // }
                  // final newPos = position.clamp(seekDifference, displayPosition);
                  // return ref.read(videoPlayerProvider).seek(newPos);
                },
              ),
            ),
            if (currentProgram != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayPosition.readAbleDuration,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  Text(
                    "-${(displayDuration - displayPosition).readAbleDuration}",
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              )
          ],
        );
      },
    );
  }

  Widget get previousButton {
    return Consumer(
      builder: (context, ref, child) {
        final previousVideo = ref.watchEveryCopy(playBackModel, (value) => value?.previousVideo);
        return MinimizedIconButton(
          tooltip: previousVideo?.detailedName(context.localized) ?? context.localized.prevVideo,
          overMedia: true,
          size: 46,
          iconSize: 30,
          onPressed: loadPreviousVideo(ref, video: previousVideo),
          icon: const Icon(IconsaxPlusLinear.backward),
        );
      },
    );
  }

  Function()? loadPreviousVideo(WidgetRef ref, {ItemBaseModel? video}) {
    final previousVideo = video ?? ref.read(playBackModel.select((value) => value?.previousVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    return previousVideo != null && !buffering ? () => ref.read(playbackModelHelper).loadNewVideo(previousVideo) : null;
  }

  Widget get nextVideoButton {
    return Consumer(
      builder: (context, ref, child) {
        final nextVideo = ref.watchEveryCopy(playBackModel, (value) => value?.nextVideo);
        return MinimizedIconButton(
          tooltip: nextVideo?.detailedName(context.localized) ?? context.localized.nextVideo,
          overMedia: true,
          size: 46,
          iconSize: 30,
          onPressed: loadNextVideo(ref, video: nextVideo),
          icon: const Icon(IconsaxPlusLinear.forward),
        );
      },
    );
  }

  Function()? loadNextVideo(WidgetRef ref, {ItemBaseModel? video}) {
    final nextVideo = video ?? ref.read(playBackModel.select((value) => value?.nextVideo));
    final buffering = ref.read(mediaPlaybackProvider.select((value) => value.buffering));
    return nextVideo != null && !buffering ? () => ref.read(playbackModelHelper).loadNewVideo(nextVideo) : null;
  }

  Widget seekBackwardButton(WidgetRef ref) {
    final backwardSpeed = playerSkipSeconds(ref, forward: false);
    return MinimizedIconButton(
      onPressed: () => seekBack(ref, seconds: backwardSpeed),
      tooltip: "-$backwardSpeed",
      overMedia: true,
      size: 56,
      icon: Stack(
        alignment: Alignment.center,
        children: [
          const Icon(
            IconsaxPlusBroken.refresh,
            size: 42,
          ),
          Transform.translate(
            offset: const Offset(0, 1),
            child: Text(
              "-$backwardSpeed",
              style: TextStyle(fontSize: Theme.of(context).textTheme.bodySmall?.fontSize),
            ),
          ),
        ],
      ),
    );
  }

  Widget seekForwardButton(WidgetRef ref) {
    final forwardSpeed = playerSkipSeconds(ref, forward: true);
    return MinimizedIconButton(
      onPressed: () => seekForward(ref, seconds: forwardSpeed),
      tooltip: forwardSpeed.toString(),
      overMedia: true,
      size: 56,
      icon: Stack(
        alignment: Alignment.center,
        children: [
          Transform.flip(
            flipX: true,
            child: const Icon(
              IconsaxPlusBroken.refresh,
              size: 42,
            ),
          ),
          Transform.translate(
            offset: const Offset(0, 1),
            child: Text(
              forwardSpeed.toString(),
              style: TextStyle(fontSize: Theme.of(context).textTheme.bodySmall?.fontSize),
            ),
          ),
        ],
      ),
    );
  }

  void skipToSegmentEnd(MediaSegment? mediaSegment, String? segmentId) {
    final end = mediaSegment?.end;
    if (end != null) {
      resetTimer();
      ref.read(videoPlayerProvider).seek(end);

      if (segmentId != null) {
        Future(() {
          final currentSkipped = ref.read(mediaPlaybackProvider).skippedSegments;
          ref.read(mediaPlaybackProvider.notifier).update(
                (state) => state.copyWith(
                  skippedSegments: {...currentSkipped, segmentId},
                ),
              );
        });
      }
    }
  }

  void seekBack(WidgetRef ref, {int seconds = 15}) => _skip(ref, -seconds);

  void seekForward(WidgetRef ref, {int seconds = 15}) => _skip(ref, seconds);

  /// Pressed again and again, the skips are a run of seeks the player paces,
  /// each counted from where the run is heading.
  void _skip(WidgetRef ref, int seconds) {
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    resetTimer();
    final player = ref.read(videoPlayerProvider);
    final from = player.scrubTarget ?? mediaPlayback.position;
    final newPosition = (from.inSeconds + seconds).clamp(0, mediaPlayback.duration.inSeconds);
    player.scrubTo(Duration(seconds: newPosition));
  }

  void toggleOverlay({bool? value}) {
    // Up while the channel is still opening, as the film player's are.
    if (showOverlay && value != true && ref.read(mediaPlaybackProvider).awaitingFirstFrame) {
      resetTimer();
      return;
    }
    if (showOverlay == (value ?? !showOverlay)) return;
    setState(() => showOverlay = (value ?? !showOverlay));
    resetTimer();
    // Said out loud, as the main player does: the floating SyncPlay word keeps
    // out of the way of the controls only when it knows they are up.
    Future.microtask(() {
      if (mounted) ref.read(playerControlsVisibleProvider.notifier).state = showOverlay;
    });

    final desiredMode = showOverlay ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky;

    if (_currentSystemUiMode != desiredMode) {
      _currentSystemUiMode = desiredMode;
      SystemChrome.setEnabledSystemUIMode(desiredMode, overlays: []);
    }

    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    ));
  }

  /// The controls faded out on a remote: the first arrow or OK brings them
  /// back, as in the film player. Faded, they leave the tree, and nothing
  /// else a remote sent did that: the guide, stop and the options were out
  /// of reach for the rest of the channel.
  KeyEventResult _wakeControls(FocusNode node, KeyEvent event) {
    if (showOverlay || initInputDevice == InputDevice.pointer || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (!_wakers.contains(event.logicalKey)) return KeyEventResult.ignored;
    toggleOverlay(value: true);
    return KeyEventResult.handled;
  }

  static final _wakers = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  /// Back and the exit key. A desk keeps the channel going in a small player;
  /// a television has nowhere to put one - the remote cannot reach the bar
  /// or the floating window - so leaving stops it there, as the film player
  /// does.
  void leavePlayer(BuildContext context) {
    if (AdaptiveLayout.televisionOf(context)) {
      closePlayer();
    } else {
      minimizePlayer(context);
    }
  }

  void minimizePlayer(BuildContext context) {
    clearOverlaySettings();
    ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
    ref.read(mediaPlaybackProvider.notifier).update(
          (state) => state.copyWith(state: VideoPlayerState.minimized),
        );
    Navigator.of(context).pop();
  }

  void resetTimer() => timer.reset();

  Future<void> closePlayer() async {
    clearOverlaySettings();
    ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
    ref.read(videoPlayerProvider).stop();
    Navigator.of(context).pop();
  }

  Future<void> clearOverlaySettings() async {
    toggleOverlay(value: true);
    if (initInputDevice == InputDevice.pointer) {
      disableFullScreen();
    }

    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: ref.read(clientSettingsProvider.select((value) => value.statusBarBrightness(context))),
    ));

    timer.cancel();
  }

  Future<void> disableFullScreen() async {
    resetTimer();
    if (AdaptiveLayout.of(context).isDesktop && defaultTargetPlatform != TargetPlatform.macOS) {
      fullScreenHelper.closeFullScreen(ref.read);
    }
  }

  void setVolume(PointerEvent event) {
    if (event is PointerScrollEvent) {
      if (event.scrollDelta.dy > 0) {
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(-5);
      } else {
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(5);
      }
    }
  }

  bool _onKey(VideoHotKeys value) {
    final mediaSegments = ref.read(playBackModel.select((value) => value?.mediaSegments));
    final position = ref.read(mediaPlaybackProvider).position;

    MediaSegment? segment = mediaSegments?.atPosition(position);

    // With the controls up on a remote, up and down walk between their rows
    // (the channel, SyncPlay, the buttons along the bottom) instead of
    // turning the volume: the top row could not be reached at all. The
    // remote has volume keys of its own, and hidden controls still take them.
    // The pad in hand now, not the one the channel was opened with: a desk
    // that started with the mouse could never walk up to the top row.
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad &&
        showOverlay &&
        (value == VideoHotKeys.volumeUp || value == VideoHotKeys.volumeDown)) {
      resetTimer();
      return false;
    }

    switch (value) {
      case VideoHotKeys.playPause:
        ref.read(videoPlayerProvider.notifier).userPlayOrPause();
        return true;
      case VideoHotKeys.volumeUp:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(5);
        return true;
      case VideoHotKeys.volumeDown:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(-5);
        return true;
      case VideoHotKeys.speedUp:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedSpeed(0.1);
        return true;
      case VideoHotKeys.speedDown:
        resetTimer();
        ref.read(videoPlayerSettingsProvider.notifier).steppedSpeed(-0.1);
        return true;
      case VideoHotKeys.fullScreen:
        fullScreenHelper.toggleFullScreen(ref.read);
        return true;
      case VideoHotKeys.skipMediaSegment:
        if (segment != null) {
          skipToSegmentEnd(segment, null);
        }
        return true;
      case VideoHotKeys.exit:
        if (ModalRoute.of(context)?.isCurrent == true) {
          leavePlayer(context);
          return true;
        }
        return false;

      case VideoHotKeys.mute:
        // The app's one mute, which remembers the level to come back to.
        ref.read(videoPlayerSettingsProvider.notifier).toggleMute();
        return true;
      case VideoHotKeys.nextVideo:
        loadNextVideo(ref)?.call();
        return true;
      case VideoHotKeys.prevVideo:
        loadPreviousVideo(ref)?.call();
        return true;
      case VideoHotKeys.nextChapter:
        ref.read(videoPlayerSettingsProvider.notifier).nextChapter();
        return true;
      case VideoHotKeys.prevChapter:
        ref.read(videoPlayerSettingsProvider.notifier).prevChapter();
        return true;
      case VideoHotKeys.seekForwardInstant:
        seekForward(ref, seconds: playerSkipSeconds(ref, forward: true));
        return true;
      case VideoHotKeys.seekBackInstant:
        seekBack(ref, seconds: playerSkipSeconds(ref, forward: false));
        return true;
      case VideoHotKeys.subtitlesEarlier:
        ref.read(subtitleTimingProvider.notifier).nudge(-1);
        return true;
      case VideoHotKeys.subtitlesLater:
        ref.read(subtitleTimingProvider.notifier).nudge(1);
        return true;
      default:
        return false;
    }
  }
}
