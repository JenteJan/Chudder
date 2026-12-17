import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/screens/video_player/components/flying_video.dart';
import 'package:chudder/screens/video_player/components/portrait_player_layout.dart';
import 'package:chudder/screens/video_player/components/video_player_guide_wrapper.dart';
import 'package:chudder/screens/video_player/components/video_player_next_wrapper.dart';
import 'package:chudder/screens/video_player/video_player_controls.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/app_in_use.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/themes_data.dart';
import 'package:chudder/widgets/shared/ambient_blur.dart';
import 'package:chudder/widgets/shared/back_intent_dpad.dart';
import 'package:chudder/widgets/shared/fade_and_drop.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/screens/shared/default_title_bar.dart';


/// How the picture fits the screen.
///
/// Portrait is always Contain: a film is wider than a phone is tall, so Cover
/// or Fill there crops it to a thin slice or stretches it, whatever was saved
/// (a setting made on a tablet, or synced from another device, then follows
/// the phone into portrait). Landscape follows the saved fit, and the
/// "fill screen" switch fills it.
///
/// One exception upright: a film wider than 16:9 in the upright player's
/// band ([widerThanBand]) is letterboxed in it, and the pinch that fills a
/// landscape screen fills the band - a 2.39:1 film cropped to 16:9, never a
/// thin slice.
BoxFit playerFit({
  required bool portrait,
  required bool fillScreen,
  required BoxFit saved,
  bool widerThanBand = false,
}) {
  if (portrait) return widerThanBand && fillScreen ? BoxFit.cover : BoxFit.contain;
  return fillScreen ? BoxFit.cover : saved;
}

/// Whether a picture of [video] laid in [area] by [fit] covers all of it -
/// no bars at the sides or top and bottom, within a pixel.
bool pictureFillsArea(BoxFit fit, Size video, Size area) {
  if (video.isEmpty || area.isEmpty) return false;
  final shown = applyBoxFit(fit, video, area).destination;
  return shown.width >= area.width - 1 && shown.height >= area.height - 1;
}

/// The glow of the picture in the bars around it ([AmbientBlur]).
///
/// None at all when the picture fills the area - no bars, nothing of it
/// would show, but its hidden copy of the video was drawn every frame and
/// captured every few seconds all film long. While the film is paused or
/// nobody looks at the app it takes no new captures; a seek while paused
/// takes one. [fit] null (the upright band) always glows.
class _PlayerAmbience extends ConsumerWidget {
  const _PlayerAmbience({
    required this.controller,
    required this.fit,
    required this.serverSize,
    required this.sidePadding,
  });

  final MediaControlsWrapper controller;
  final BoxFit? fit;
  final Size? serverSize;
  final double sidePadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(mediaPlaybackProvider.select((value) => value.playing));
    // Only changes while paused, and then only by a seek.
    final pausedAt = ref.watch(mediaPlaybackProvider.select((value) => value.playing ? null : value.position));
    Widget glow(Size? videoSize) => LayoutBuilder(builder: (context, constraints) {
          final fit = this.fit;
          if (fit != null &&
              videoSize != null &&
              sidePadding == 0 &&
              pictureFillsArea(fit, videoSize, constraints.biggest)) {
            return const SizedBox.shrink();
          }
          return ValueListenableBuilder<bool>(
            valueListenable: appInUse,
            builder: (context, inUse, _) => AmbientBlur(
              live: playing && inUse,
              frameKey: pausedAt,
              child: controller.videoWidget(const Key("VideoPlayerBlur"), BoxFit.cover) ?? const SizedBox.shrink(),
            ),
          );
        });
    final shown = controller.shownVideoSize;
    if (shown == null) return glow(serverSize);
    return ValueListenableBuilder<Size?>(
      valueListenable: shown,
      builder: (context, size, _) => glow(size ?? serverSize),
    );
  }
}

class VideoPlayer extends ConsumerStatefulWidget {
  const VideoPlayer({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoPlayerState();
}

class _VideoPlayerState extends ConsumerState<VideoPlayer> with WidgetsBindingObserver {
  double lastScale = 0.0;

  bool errorPlaying = false;

  late PlaybackModel? currentPlaybackModel = ref.read(playBackModel);

  /// The route this is on, when it is one that flies (see [VideoPlayerRoute]).
  VideoPlayerRoute? _route;

  /// Whether the opening is over: the picture has landed, and the controls
  /// and the ambient glow may come up over it. False again from the moment
  /// the route starts closing, so they get out of the way of the picture
  /// shrinking back into its window.
  bool _settled = true;

  /// The black behind the picture: up over the page as the picture grows,
  /// and down again as it shrinks - earlier on the way back, so the page is
  /// there to land on.
  Animation<double> _backdrop = kAlwaysCompleteAnimation;

  /// Whether the page shows the opening rather than the player (see
  /// [playerWaitingProvider]). Held as it was while the page closes: left
  /// before its video came, the opening ended under the closing page, and the
  /// film playing on before it came up in it with its controls on the way out.
  bool _showsOpening = false;

  /// Everything at once, for an opening with nothing to grow out of.
  Animation<double> _entrance = kAlwaysCompleteAnimation;

  /// The controls: up over the last stretch of the flight, so they are there
  /// the moment the picture lands rather than a beat after it - a bare
  /// picture with nothing on it read as a gap - and gone in the first
  /// stretch of the way back.
  Animation<double> _controls = kAlwaysCompleteAnimation;

  /// Empty-player guard: when playback fully ends underneath the open route
  /// (e.g. leaving a SyncPlay group stops and clears everything), the screen
  /// would linger as an empty player. If the emptiness persists — item
  /// switches and SyncPlay reloads null the model only briefly — close
  /// ourselves.
  Timer? _emptyCloseTimer;

  void _guardEmptyPlayer() {
    final model = ref.read(playBackModel);
    final playerState = ref.read(mediaPlaybackProvider).state;
    final switching = ref.read(syncPlayStartPlaybackInProgressProvider) || ref.read(playerOpeningProvider) != null;
    final empty = model == null && playerState == VideoPlayerState.disposed && !switching;
    if (!empty) {
      _emptyCloseTimer?.cancel();
      _emptyCloseTimer = null;
      return;
    }
    _emptyCloseTimer ??= Timer(const Duration(milliseconds: 1200), () {
      _emptyCloseTimer = null;
      if (!mounted) return;
      final stillEmpty = ref.read(playBackModel) == null &&
          ref.read(mediaPlaybackProvider).state == VideoPlayerState.disposed &&
          !ref.read(syncPlayStartPlaybackInProgressProvider) &&
          ref.read(playerOpeningProvider) == null;
      if (stillEmpty && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    //Don't manage the wakelock on desktop focus loss
    if (!(AdaptiveLayout.of(context).isDesktop || kIsWeb)) {
      if (state == AppLifecycleState.resumed) {
        // Android drops the keep-screen-on flag on resume; re-apply it.
        ref.read(videoPlayerProvider).reassertWakelock();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = VideoPlayerRoute.of(context);
    if (route == _route) return;
    _detachRoute();
    _route = route;
    if (route == null) {
      _settled = true;
      return;
    }
    final animation = route.animation!;
    animation.addStatusListener(_onFlightStatus);
    // Offstage - the route's first frame - the animation stands in as
    // completed; taking that at its word had the controls up for that frame
    // and fading out over the start of the flight.
    _settled = !route.offstage && animation.isCompleted;
    _backdrop = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, 0.6, curve: Curves.easeOut),
      reverseCurve: const Interval(0.35, 1, curve: Curves.easeIn),
    );
    _entrance = route.from == null ? _ForwardFade(animation) : kAlwaysCompleteAnimation;
    _controls = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.55, 1, curve: Curves.easeOut),
      reverseCurve: const Interval(0.8, 1, curve: Curves.easeIn),
    );
  }

  void _detachRoute() {
    _route?.animation?.removeStatusListener(_onFlightStatus);
    for (final animation in [_backdrop, _controls]) {
      if (animation is CurvedAnimation) animation.dispose();
    }
    _backdrop = kAlwaysCompleteAnimation;
    _entrance = kAlwaysCompleteAnimation;
    _controls = kAlwaysCompleteAnimation;
  }

  void _onFlightStatus(AnimationStatus status) {
    final settled = status == AnimationStatus.completed;
    if (settled != _settled && mounted) setState(() => _settled = settled);
  }

  @override
  void deactivate() {
    // Capture the notifier synchronously while the consumer element is
    // still alive, then defer the mutation to the next microtask to
    // avoid "Tried to modify a provider while the widget tree was
    // building" when deactivate runs inside a parent rebuild.
    try {
      final notifier = ref.read(mediaPlaybackProvider.notifier);
      // The route is gone however it was popped. The controls' minimize
      // button already clears this, but a system back gesture only lands
      // here - and a stale "route open" made the next-episode load think it
      // could go fullScreen, which vanished every minimized surface.
      final routeOpenNotifier = ref.read(isVideoPlayerRouteOpenProvider.notifier);
      final currentPlaybackState = ref.read(mediaPlaybackProvider).state;
      if (currentPlaybackState == VideoPlayerState.fullScreen) {
        Future.microtask(() {
          try {
            routeOpenNotifier.state = false;
            notifier.update(
              (state) => state.copyWith(state: VideoPlayerState.minimized),
            );
          } catch (_) {
            // ProviderContainer may already be torn down.
          }
        });
      } else {
        Future.microtask(() {
          try {
            routeOpenNotifier.state = false;
          } catch (_) {}
        });
      }
    } catch (_) {
      // ProviderContainer may already be torn down (app shutdown).
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _detachRoute();
    _emptyCloseTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() {
      // A pull that minimized the last player is not where this one starts.
      ref.read(portraitPullProvider.notifier).state = 0;
      ref.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
      ref.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.fullScreen));
      final orientations = ref.read(videoPlayerSettingsProvider.select((value) => value.allowedOrientations));
      SystemChrome.setPreferredOrientations(
          orientations?.isNotEmpty == true ? orientations!.toList() : DeviceOrientation.values);
      // The player no longer sets the screen's brightness, so a level saved
      // back when it did is not put on either: it would dim the screen with
      // nothing left in the player to undo it.
    });
  }

  @override
  Widget build(BuildContext context) {
    // Close the route if playback ends for good underneath it (SyncPlay
    // leave, external stop) — listeners fire outside build, and the guard
    // itself debounces transient empty states during reloads.
    ref.listen(playBackModel, (_, _) => _guardEmptyPlayer());
    ref.listen(playerOpeningProvider, (_, _) => _guardEmptyPlayer());
    // Opened ahead of its video: nothing on the page knows what to show yet,
    // and what played before, still there, is not to be shown.
    final waitingNow = ref.watch(playerWaitingProvider);
    if (_route?.animation?.status != AnimationStatus.reverse) _showsOpening = waitingNow;
    final waiting = _showsOpening;
    ref.listen(mediaPlaybackProvider.select((s) => s.state), (_, _) => _guardEmptyPlayer());

    final fillScreen = ref.watch(videoPlayerSettingsProvider.select((value) => value.fillsScreen));
    final videoFit = ref.watch(videoPlayerSettingsProvider.select((value) => value.videoFit));
    // The padding alone: the whole MediaQuery rebuilt the player - the video
    // widget with it - for every change to any of it.
    final padding = MediaQuery.paddingOf(context);

    final playerController = ref.watch(videoPlayerProvider.select((value) => value));

    // The wrapper keeps its identity when the underlying player is swapped for
    // casting, so videoPlayerProvider alone never triggers a rebuild — watch
    // the cast status too so the video/placeholder swaps on connect/disconnect
    // instead of on the next touch.
    ref.watch(castProvider.select((value) => value.status));

    // Watch playbackModel type changes to switch between normal
    // players. Guard with `mounted`: this listener can fire from an
    // async callback (e.g. media-kit's loadVideo Future) that resolves
    // after the player route has been popped/disposed - calling
    // setState then triggers a "_lifecycleState != defunct" assertion.
    ref.listen(
      playBackModel,
      (previous, next) {
        if (!mounted || next == null) {
          return;
        }
        if (previous.runtimeType != next.runtimeType) {
          setState(() {
            currentPlaybackModel = next;
            errorPlaying = false;
          });
        }
      },
    );

    ref.listen(
      videoPlayerSettingsProvider.select((value) => value.allowedOrientations),
      (previous, next) {
        if (!mounted || previous == next) {
          return;
        }
        SystemChrome.setPreferredOrientations(
          next?.isNotEmpty == true ? next!.toList() : DeviceOrientation.values,
        );
      },
    );

    // The picture's own shape, so the flight can end on exactly the rect the
    // fit puts it in - the same shape the floating window takes. The server's
    // word for it only until the player shows the picture: the two differ on
    // a film whose stream says 16:9 around a wider picture, or whose pixels
    // are not square, and the server's shape laid out with the fill the
    // picture uses cropped or stretched it whatever the fit said.
    final serverSize = ref.watch(playBackModel.select((value) {
      final video = value?.mediaStreams?.videoStreams.firstOrNull;
      if (video == null || video.width <= 0 || video.height <= 0) return null;
      return Size(video.width.toDouble(), video.height.toDouble());
    }));
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final split = portraitSplitFor(context, ref);
    // What a pull moves: the upright video, or the cast remote held upright.
    final pullable = split || castPullable(context, ref);

    Widget picture(Size? videoSize) {
      final fit = playerFit(
        portrait: portrait,
        fillScreen: fillScreen,
        saved: videoFit,
        widerThanBand: split && videoSize != null && videoSize.width / videoSize.height > portraitBandMinAspect + 0.01,
      );
      return FlyingVideo(
        videoSize: videoSize,
        fit: fit,
        band: split ? (area) => portraitVideoRect(area, padding, videoSize) : null,
        padding: fillScreen ? EdgeInsets.zero : EdgeInsets.only(left: padding.left, right: padding.right),
        inLayer: playerController.pictureInLayer,
        child: playerController.videoWidget(const Key("VideoPlayer"), FlyingVideo.textureFit(fit)) ??
            const SizedBox.shrink(),
      );
    }

    final shownSize = playerController.shownVideoSize;
    final player = shownSize == null
        ? picture(serverSize)
        : ValueListenableBuilder<Size?>(
            valueListenable: shownSize,
            builder: (context, size, _) => picture(size ?? serverSize),
          );

    return PopScope(
      // Runs at the very START of the pop, unlike deactivate (which fires
      // after the transition ends): flipping to minimized here mounts the
      // floating window / mini bar while the route is still animating out,
      // so the picture has somewhere to shrink into. A back-gesture minimize
      // used to just jump-cut for exactly this reason.
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) return;
        ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
        if (ref.read(mediaPlaybackProvider).state == VideoPlayerState.fullScreen) {
          ref.read(mediaPlaybackProvider.notifier).update(
                (state) => state.copyWith(state: VideoPlayerState.minimized),
              );
        }
      },
      child: BackIntentDpad(
        child: Material(
          type: MaterialType.transparency,
          // The app's theme is kept for the panel under the picture on a phone
          // held upright, which is a page of the app and follows its theme.
          child: PlayerAppTheme(
            theme: Theme.of(context),
            child: Theme(
              data: ThemesData.of(context).dark,
              child: FadeTransition(
                opacity: _entrance,
                child: GestureDetector(
                  onScaleUpdate: (details) {
                    lastScale = details.scale;
                  },
                  onScaleEnd: (details) {
                    if (lastScale < 1.0) {
                      ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(false, context: context);
                    } else if (lastScale > 1.0) {
                      ref.read(videoPlayerSettingsProvider.notifier).setFillScreen(true, context: context);
                    }
                    lastScale = 0.0;
                  },
                  child: Stack(children: [
                    Positioned.fill(
                      child: FadeTransition(
                        opacity: _backdrop,
                        child: _PullBackdrop(split: pullable),
                      ),
                    ),
                    Positioned.fill(
                      child: _PullShift(
                        split: pullable,
                        child: Stack(children: [
                          // What is about to play, while a group's load has nothing
                          // to show yet: joining a group that is playing was a black
                          // screen for as long as the file took to open.
                          const Positioned.fill(child: _LoadingBackdrop()),
                          if (waiting) const Positioned.fill(child: _OpeningOverlay()),
                          // Only once the picture has landed: it is a second copy of
                          // the texture with a blur over it, and it would be paid for
                          // under a flight that covers it anyway. Not with a layer:
                          // the picture there is not in the texture to be copied.
                          if (!kIsWeb &&
                              !waiting &&
                              _settled &&
                              !playerController.pictureInLayer &&
                              ref.watch(videoPlayerSettingsProvider.select((value) => value.ambientBlur)))
                            _PlayerAmbience(
                              controller: playerController,
                              fit: split ? null : playerFit(portrait: portrait, fillScreen: fillScreen, saved: videoFit),
                              serverSize: serverSize,
                              sidePadding: fillScreen ? 0 : padding.left + padding.right,
                            ),
                          if (!waiting)
                            switch (currentPlaybackModel) {
                              // Live TV's guide and its dialogs are over the
                              // picture too: nothing opened from them frosts.
                              TvPlaybackModel _ => LookPanelBlur(
                                  blur: false,
                                  child: VideoPlayerGuideWrapper(
                                    key: const Key("VideoPlayerGuideWrapper"),
                                    child: player,
                                  ),
                                ),
                              _ => VideoPlayerNextWrapper(
                                  video: player,
                                  controls: _WithThePicture(
                                    reveal: _controls,
                                    settled: _settled,
                                    child: const PlayerControlsTheme(child: DesktopControls()),
                                  ),
                                  overlays: [
                                    if (errorPlaying)
                                      _WithThePicture(
                                        reveal: _controls,
                                        settled: _settled,
                                        child: const _VideoErrorWidget(),
                                      ),
                                  ],
                                ),
                            }
                        ]),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The black behind the picture, thinning as a phone held upright pulls the
/// player down towards its floating window. Its own small widget, so a drag
/// repaints one box rather than rebuilding the whole player every frame; an
/// alpha colour, not an Opacity over a full-screen box.
class _PullBackdrop extends ConsumerWidget {
  const _PullBackdrop({required this.split});

  final bool split;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pull = split ? ref.watch(portraitPullProvider) : 0.0;
    // Thins quickly, so the page the player goes back to shows through as it
    // comes down; dimmed still, so the player stays the thing in front. A
    // picture in the layer under the app clears its own hole through this.
    final alpha = (1 - pull / (portraitPullToMinimize * 1.5)).clamp(0.35, 1.0);
    return ColoredBox(color: Colors.black.withValues(alpha: alpha));
  }
}

/// The player moved down by the pull; [child] is built once, outside it.
class _PullShift extends ConsumerWidget {
  const _PullShift({required this.split, required this.child});

  final bool split;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pull = split ? ref.watch(portraitPullProvider) : 0.0;
    return Transform.translate(offset: Offset(0, pull), child: child);
  }
}

/// What lies over the picture: faded in as it comes in to land ([reveal]),
/// out again as it takes off, and only there to be pressed while it is down.
class _WithThePicture extends StatelessWidget {
  const _WithThePicture({required this.reveal, required this.settled, required this.child});

  final Animation<double> reveal;
  final bool settled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !settled,
      child: FadeTransition(opacity: reveal, child: child),
    );
  }
}

/// A fade in on the way forward, and nothing on the way back: an opening
/// with nowhere to grow out of fades up as a whole, but closing is the
/// picture shrinking into its window, which must not fade out from under it.
class _ForwardFade extends Animation<double> with AnimationWithParentMixin<double> {
  const _ForwardFade(this.parent);

  @override
  final Animation<double> parent;

  @override
  double get value => switch (parent.status) {
        AnimationStatus.forward || AnimationStatus.dismissed => Curves.easeOut.transform(parent.value),
        AnimationStatus.reverse || AnimationStatus.completed => 1,
      };
}

class _VideoErrorWidget extends StatelessWidget {
  const _VideoErrorWidget();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_rounded,
            size: 46,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 8),
          Text(
            context.localized.playerErrorPlaying,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
        ],
      ),
    );
  }
}

class _LoadingBackdrop extends ConsumerWidget {
  const _LoadingBackdrop();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final opening = ref.watch(playerOpeningProvider);
    final loading = ref.watch(syncPlayStartPlaybackInProgressProvider) || opening != null;
    final coming = opening?.item?.images;
    final comingImage = coming?.backDrop?.firstOrNull ?? coming?.primary;
    // Waiting, what plays is what is being replaced: its artwork is not what
    // is coming.
    final image = ref.watch(playerWaitingProvider)
        ? comingImage
        : ref.watch(playBackModel.select((model) {
              final images = model?.item.images;
              return images?.backDrop?.firstOrNull ?? images?.primary;
            })) ??
            comingImage;
    // The artwork only while a load is showing it: at rest it was a whole
    // backdrop decoded under the picture at opacity 0 for the length of the film.
    return IgnorePointer(
      child: FadeAndDrop(
        visible: loading && image != null,
        opacity: 0.6,
        duration: const Duration(milliseconds: 200),
        builder: (context) => image == null
            ? const SizedBox.shrink()
            : FladderImage(image: image, fit: BoxFit.cover, decodeToLayout: true),
      ),
    );
  }
}

/// Over a player page opened ahead of its video: a spinner, what is coming,
/// and a close that cancels it - for a mouse or a finger, which have no back
/// key, and on a remote, where it holds the selection until the controls
/// come (they take the remote's keys from wherever the selection is). The
/// window's own title bar too: the player's comes with its controls.
class _OpeningOverlay extends ConsumerWidget {
  const _OpeningOverlay();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watchEveryCopy(playerOpeningProvider, (opening) => opening?.item);
    // The controls' own title-safe inset - a television's, not a wide window's.
    final television = AdaptiveLayout.televisionOf(context);
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final padding = MediaQuery.paddingOf(context);
    // Without a remote nothing on the page takes the selection, and a
    // keyboard's Escape went to the page underneath: this holds it, so back
    // reaches the page's own.
    return Focus(
      autofocus: !remote,
      child: Stack(
        children: [
          IgnorePointer(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 16,
                children: [
                  const LookSpinner(size: 48),
                  if (item != null)
                    Text(
                      item.title,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white),
                    ),
                ],
              ),
            ),
          ),
          Align(
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const DefaultTitleBar(),
                Padding(
                  padding: television
                      ? const EdgeInsets.only(right: 48, top: 27)
                      : EdgeInsets.only(right: 12 + padding.right, top: 6 + padding.top),
                  child: PlayerControlsTheme(
                    child: PlayerIconButton(
                      key: const Key('PlayerOpeningCancel'),
                      overMedia: true,
                      tooltip: context.localized.cancel,
                      autofocus: remote,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(LookCloseButton.glyph),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
