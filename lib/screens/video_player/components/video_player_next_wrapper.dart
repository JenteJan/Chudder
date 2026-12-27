import 'dart:async';

import 'package:logging/logging.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/sleep_timer_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/player_controls_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/shared/default_title_bar.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/playback_play_button.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/screens/video_player/components/video_progress_bar.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:chudder/widgets/shared/fade_and_drop.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/pip_next_up_strip.dart';
import 'package:chudder/widgets/shared/progress_floating_button.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/safe_html.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

class VideoPlayerNextWrapper extends ConsumerStatefulWidget {
  final Widget video;
  final Widget controls;
  final List<Widget> overlays;

  const VideoPlayerNextWrapper({
    required this.video,
    required this.controls,
    this.overlays = const [],
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoPlayerNextWrapperState();
}

class _VideoPlayerNextWrapperState extends ConsumerState<VideoPlayerNextWrapper> {
  bool show = false;
  bool showOverwrite = false;

  /// The next-up card's own focus scope.
  ///
  /// The card's autofocus is not to be relied on: it was once kept in the tree
  /// faded out, where its play button's autofocus fired at player start while
  /// the card was invisible. It now leaves the tree once faded, but focus is
  /// still put there by hand each time it comes up (see [_landFocusOnCard]).
  ///
  /// A group, not a scope: a scope keeps the pad's arrows inside it, and the
  /// card's one button left the selection nowhere to go - the pad died the
  /// moment the card came up.
  final FocusNode _nextUpScope = FocusNode(debugLabel: 'nextUp', skipTraversal: true);

  /// The card's play button, where the selection lands.
  final FocusNode _playNextFocus = FocusNode(debugLabel: 'nextUpPlay');

  /// The row under the shrunken player (options, previous, play, ...): where
  /// the selection goes when there is no card to go to.
  final FocusNode _nextUpControlsScope = FocusNode(debugLabel: 'nextUpControls', skipTraversal: true);

  /// The item the card last took the selection for: a recommendation that
  /// arrives after the card came up takes it then, once.
  String? _cardFocusedFor;
  late RestartableTimerController timerController = RestartableTimerController(
    const Duration(seconds: 30),
    keepsScreenOn: false,
    onTimeout: () {
      if (!inGroup) unawaited(goOnByItself());
    },
  );

  /// The countdown ran out: on to the next item - unless the sleep timer ends
  /// playback here, or nobody answers "Are you still watching?".
  Future<void> goOnByItself() async {
    timerController.cancel();
    if (showOverwrite || nextItem == null) return onTimeOut();
    final goOn = await ref.read(autoAdvanceGateProvider).mayGoOn();
    if (disposed) return;
    if (goOn) {
      onTimeOut();
    } else {
      hideNextUp();
    }
  }

  bool _wasPlaying = false;

  /// Whether the countdown stands still because the film was paused.
  bool _countdownHeld = false;

  /// Paused with the card up, the countdown waits, and goes on with the film:
  /// it used to start the next one in an empty room. Not at the end of the
  /// file, which stops playing by itself: the player may say so a moment after
  /// it stopped, and the position shown is up to a second behind, in a file
  /// that can be shorter than it says. Held by its own button, it stays so.
  void _followPause(MediaPlaybackModel model) {
    final changed = _wasPlaying != model.playing;
    _wasPlaying = model.playing;
    if (!show || inGroup) {
      _countdownHeld = false;
      return;
    }
    if (_countdownHeld && (model.playing || model.completed)) {
      timerController.play();
      _countdownHeld = false;
    } else if (changed && !model.playing && !model.completed && timerController.timerIsActive) {
      timerController.cancel();
      _countdownHeld = true;
    }
  }

  /// In a group the card is an offer and never counts down by itself: every
  /// member has its own countdown and settings, and any one of them running
  /// out moved everybody on, in the middle of the credits, or while the group
  /// sat paused. The group moves on at the end of the file, or when someone
  /// presses the card.
  bool get inGroup => ref.read(isSyncPlayActiveProvider);

  // Resolved in [initState] rather than lazily: [dispose] reads it, and a
  // lazy initializer firing there would touch `ref` after the widget is gone.
  late final StateController<VoidCallback?> nextUpAction;
  bool mediaButtonActionPublished = false;

  /// Marks the next-up thumbnail so the new episode can be animated out of it.
  final GlobalKey nextUpPosterKey = GlobalKey();

  /// Set while the new episode's artwork expands from the thumbnail to fill
  /// the player, covering the outgoing episode until it has been swapped out.
  _PopOut? popOut;

  /// [determineShow] runs from a provider listener that keeps firing after the
  /// player is gone, and `mounted` still reads true while riverpod's element is
  /// already disposed - so track it ourselves rather than throwing once per
  /// position tick and drowning the crash log.
  bool disposed = false;

  /// A similar film or show nobody has seen yet, offered in the next-up slot
  /// when nothing is queued behind the item - the end of a film, or of a
  /// show's last episode. Fetched once per item, from half way through.
  ItemBaseModel? recommended;
  String? recommendedFor;

  /// What the card offers: the queue's next item, else the recommendation
  /// made for the item that is playing. Never to a group: a recommendation is
  /// one account's pick, and the others are not asked.
  ItemBaseModel? get nextItem {
    final model = ref.read(playBackModel);
    if (model == null) return null;
    return model.nextVideo ?? (recommendedFor == model.item.id && !inGroup ? recommended : null);
  }

  Future<void> fetchRecommendation(ItemBaseModel current) async {
    recommendedFor = current.id;
    recommended = null;
    // An episode stands for its show: what is similar to the show is what
    // someone who just finished it wants next.
    final sourceId = current is EpisodeModel ? (current.parentId ?? current.id) : current.id;
    try {
      final response = await ref.read(relatedUtilityProvider).relatedContent(sourceId);
      if (disposed || recommendedFor != current.id) return;
      final pick = (response.body ?? const <ItemBaseModel>[])
          .where((item) => item is MovieModel || item is SeriesModel)
          .where((item) => item.id != current.id && item.id != sourceId && !item.watched)
          .firstOrNull;
      if (pick == null) return;
      setState(() => recommended = pick);
    } catch (_) {
      // Offline or the server said no: there is simply nothing to offer.
    }
  }

  /// Offers `onTimeOut` to the hardware media button while the card is up, so
  /// a headphone/keyboard play press starts the next item.
  ///
  /// Written straight through rather than deferred: [determineShow] runs from
  /// a provider listener, so there is no build in progress, and a deferred
  /// write can be overtaken by the button press it exists to serve.
  void publishMediaButtonAction(bool visible) {
    if (visible == mediaButtonActionPublished) return;
    mediaButtonActionPublished = visible;
    try {
      nextUpAction.state = visible ? onTimeOut : null;
      // With the reason for its timing: credits that stop well short of the
      // end have a scene after them, and the card then waits for the last half
      // minute instead of coming up with the credits.
      final outro = ref.read(playBackModel)?.mediaSegments?.outro;
      final now = ref.read(mediaPlaybackProvider);
      Logger('Playback').info('next-up card ${visible ? 'up' : 'down'} at ${now.position.inSeconds}s of '
          '${now.duration.inSeconds}s; credits ${outro == null ? 'unknown' : '${outro.start.inSeconds}s-${outro.end.inSeconds}s'}');
    } catch (_) {
      // ProviderContainer may already be torn down.
    }
  }

  void onTimeOut() {
    timerController.cancel();
    if (showOverwrite == true) return;
    final nextUp = nextItem;
    if (nextUp != null) {
      startPopOut(nextUp);
      ref.read(playbackModelHelper).loadNewVideo(nextUp, finishedCurrent: true);
    }
    hideNextUp();
  }

  /// Measures the next-up thumbnail and hands it to the pop-out overlay.
  ///
  /// Without this the shrunken player simply grows back, which reads as the
  /// episode that just finished carrying on rather than a new one starting.
  void startPopOut(ItemBaseModel nextUp) {
    final poster = nextUpPosterKey.currentContext?.findRenderObject() as RenderBox?;
    final self = context.findRenderObject() as RenderBox?;
    if (poster == null || self == null || !poster.hasSize || !self.hasSize) return;

    final origin = self.globalToLocal(poster.localToGlobal(Offset.zero));
    setState(() => popOut = _PopOut(rect: origin & poster.size, item: nextUp));
  }

  void showNextScreen(MediaPlaybackModel model) {
    final nextUp = nextItem;
    if (nextUp == null) return;
    if (show) return;
    if (showOverwrite) return;
    if (!model.playing) return;
    if (model.buffering) return;

    setState(() {
      show = true;
      timerController.reset();
      if (!inGroup) timerController.play();
    });
    publishMediaButtonAction(true);
    _landFocusOnCard();
  }

  /// Moves the selection onto the card once it is on screen and focusable.
  ///
  /// Deferred a frame: until the rebuild lands the card is still excluded from
  /// traversal, and asking an excluded scope for its next node finds nothing.
  void _landFocusOnCard() {
    if (!ref.read(televisionProvider)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !show) return;
      if (_holdsFocus(_nextUpScope)) return;
      // Its play button, not the first in reading order: that is the
      // countdown's, up in the card's corner.
      if (_playNextFocus.context != null && _playNextFocus.canRequestFocus) return _playNextFocus.requestFocus();
      if (_focusFirstIn(_nextUpScope)) return;
      // No card - nothing after this, or its recommendation still on the way.
      // The controls behind are out of the focus order, and the selection
      // stayed on their hidden play button, where every press went nowhere.
      if (_holdsFocus(_nextUpControlsScope)) return;
      _focusFirstIn(_nextUpControlsScope);
    });
  }

  static bool _holdsFocus(FocusNode group) {
    final primary = FocusManager.instance.primaryFocus;
    return primary != null && (primary == group || primary.ancestors.contains(group));
  }

  /// The first thing in [group] a remote can select, in reading order.
  static bool _focusFirstIn(FocusNode group) {
    final context = group.context;
    if (context == null) return false;
    final candidates = group.traversalDescendants.where((node) => node.canRequestFocus && node.context != null);
    if (candidates.isEmpty) return false;
    final ordered = ReadingOrderTraversalPolicy().sortDescendants(candidates, group);
    ordered.first.requestFocus();
    return true;
  }

  void determineShow(MediaPlaybackModel model) {
    // Runs from a provider listener, not from build, so `ref` is off limits -
    // watching here threw on every position tick once the player was gone,
    // filling the crash log. The state wanted is already on the model the
    // listener was handed.
    if (disposed || !mounted) return;
    _followPause(model);
    final playerState = model.state;
    // The full next-up card in a picture-in-picture window is a postage
    // stamp of unusable UI; the PiP next action (and the compact strip)
    // cover it there.
    final inPip = ref.read(pipStateProvider).asData?.value ?? false;
    if (playerState != VideoPlayerState.fullScreen || inPip) {
      // setState, not bare assignment: entering PiP triggers no other
      // rebuild, so a card that was already up stayed painted in the
      // tiny window.
      if (show || showOverwrite) {
        setState(() {
          showOverwrite = false;
          show = false;
        });
      }
      publishMediaButtonAction(false);
      return;
    }

    final nextType = ref.read(videoPlayerSettingsProvider.select((value) => value.nextVideoType));
    if (nextType == AutoNextType.off || model.duration < const Duration(seconds: 40)) {
      showOverwrite = false;
      show = false;
      publishMediaButtonAction(false);
      return;
    }

    final playback = ref.read(playBackModel);
    if (playback != null &&
        playback.nextVideo == null &&
        recommendedFor != playback.item.id &&
        model.position > model.duration * 0.5 &&
        ref.read(videoPlayerSettingsProvider.select((value) => value.recommendNextItem))) {
      fetchRecommendation(playback.item);
    }

    final credits = playback?.mediaSegments?.outro;

    if (nextType == AutoNextType.static || credits == null) {
      if ((model.duration - model.position).abs() < const Duration(seconds: 32)) {
        showNextScreen(model);
        return;
      }
    } else if (nextType == AutoNextType.smart) {
      final maxTime = ref.read(userProvider.select((value) => value?.serverConfiguration?.maxResumePct ?? 90));
      final resumeDuration = model.duration * (maxTime / 100);
      final timeLeft = model.duration - credits.end;
      if (credits.end > resumeDuration && timeLeft < const Duration(seconds: 30)) {
        if (model.position >= credits.start) {
          showNextScreen(model);
          return;
        }
      } else if ((model.duration - model.position).abs() < const Duration(seconds: 32)) {
        showNextScreen(model);
        return;
      }
    }
    // Only when there is something to take down. This runs on every position
    // tick, and an unconditional setState here rebuilt the video and the
    // controls a few times a second for the whole of an episode. The same for
    // the countdown: cancelling one that is not running still told its button
    // so, which rebuilt it with every tick.
    if (timerController.timerIsActive) timerController.cancel();
    if (show || showOverwrite) {
      setState(() {
        show = false;
        showOverwrite = false;
      });
    }
    publishMediaButtonAction(false);
  }

  void hideNextUp() {
    timerController.cancel();
    setState(() {
      show = false;
      showOverwrite = true;
    });
    publishMediaButtonAction(false);
  }

  /// Starts an item other than the one the countdown is offering - the
  /// previous episode, from the retained controls.
  ///
  /// No pop-out: that animation grows the artwork out of the next-up
  /// thumbnail, and the thumbnail is showing a different episode than the one
  /// about to start.
  void playItem(ItemBaseModel item) {
    hideNextUp();
    ref.read(playbackModelHelper).loadNewVideo(item);
  }

  /// Drops the player to the bottom bar. Same steps as the full controls'
  /// minimize, which the card used to cover up.
  void minimizePlayer() {
    clearOverlaySettings();
    ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
    ref.read(mediaPlaybackProvider.notifier).update(
          (state) => state.copyWith(state: VideoPlayerState.minimized),
        );
    Navigator.of(context).pop();
  }

  Future<void> closePlayer() async {
    clearOverlaySettings();
    ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
    ref.read(videoPlayerProvider).stop();
    Navigator.of(context).pop();
  }

  Future<void> clearOverlaySettings() async {
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer) {
      fullScreenHelper.closeFullScreen(ref.read);
    }

    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarIconBrightness: ref.read(clientSettingsProvider.select((value) => value.statusBarBrightness(context))),
    ));
  }

  /// Resolved in [initState] for the same reason as [nextUpAction]: `ref` is
  /// already unusable by the time [dispose] runs, and a throw from inside
  /// dispose leaves Flutter's unmount half done.
  late final StateController<bool> nextUpVisible;

  @override
  void initState() {
    super.initState();
    nextUpAction = ref.read(nextUpPlayNowProvider.notifier);
    nextUpVisible = ref.read(nextUpVisibleProvider.notifier);
  }

  @override
  void dispose() {
    _nextUpScope.dispose();
    _nextUpControlsScope.dispose();
    _playNextFocus.dispose();
    // The card goes with the player; leaving this set would leave the next
    // player standing down for a card that is not there.
    final visible = nextUpVisible;
    // Unless the app (or a test's scope) is gone by then.
    Future.microtask(() {
      if (visible.mounted) visible.state = false;
    });
    disposed = true;
    timerController.cancel();
    // Unlike the show/hide path this one has to be deferred: dispose runs
    // inside the build phase, where providers can't be modified. Only clears
    // our own action, in case a new player registered in the meantime.
    mediaButtonActionPublished = false;
    final action = onTimeOut;
    final controller = nextUpAction;
    Future.microtask(() {
      try {
        if (controller.state == action) controller.state = null;
      } catch (_) {
        // ProviderContainer may already be torn down.
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A remote has nowhere else to be once the controls step out of the
    // focus order behind the card, so the card takes focus itself.
    final onTelevision = AdaptiveLayout.televisionOf(context);

    // Published from here rather than from each of the half-dozen places that
    // flip `show`, so it cannot drift out of step with what is on screen. The
    // player reads it to know to keep its hands off the pad.
    if (ref.read(nextUpVisibleProvider) != show) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(nextUpVisibleProvider.notifier).state = show;
      });
    }

    const animSpeed = Duration(milliseconds: 250);
    final queuedNext = ref.watchEveryCopy(playBackModel, (value) => value?.nextVideo);
    final currentItem = ref.watchEveryCopy(playBackModel, (value) => value?.item);
    final recommendNext = ref.watch(videoPlayerSettingsProvider.select((value) => value.recommendNextItem));
    final nextUp =
        queuedNext ?? (recommendNext && currentItem != null && recommendedFor == currentItem.id ? recommended : null);
    // The orientation alone: read as the size, the whole player under this
    // was built again on every step of a window resize.
    final portraitMode = MediaQuery.orientationOf(context) == Orientation.portrait;
    if (!show) {
      _cardFocusedFor = null;
    } else if (nextUp != null && nextUp.id != _cardFocusedFor) {
      _cardFocusedFor = nextUp.id;
      _landFocusOnCard();
    }

    double padding = show ? 16 : 0;

    ref.listen(mediaPlaybackProvider, (previous, next) => determineShow(next));
    // Entering/leaving PiP changes what may be shown without a playback tick.
    ref.listen(pipStateProvider, (previous, next) => determineShow(ref.read(mediaPlaybackProvider)));
    return Stack(
      children: [
        if (nextUp != null)
          // Faded out is not gone: without this the pad walks onto the card's
          // buttons while they are invisible, which is the selection
          // disappearing into nothing mid-episode.
          ExcludeFocus(
            excluding: !show,
            child: Focus(
                focusNode: _nextUpScope,
                canRequestFocus: false,
                child: AnimatedAlign(
                  duration: animSpeed,
                  alignment: portraitMode ? Alignment.bottomCenter : Alignment.centerRight,
                  // Out of the tree once faded: hidden, it was there for the
                  // whole episode, its poster decoded and its countdown
                  // button rebuilt with every position tick.
                  child: FadeAndDrop(
                    duration: animSpeed,
                    visible: show,
                    child: NextUpCard(
                      title: queuedNext == null ? context.localized.recommendedNext : context.localized.nextUp,
                      item: nextUp,
                      timerController: timerController,
                      posterKey: nextUpPosterKey,
                      onTelevision: onTelevision,
                      playFocus: _playNextFocus,
                      portrait: portraitMode,
                      onPlayNow: () => onTimeOut(),
                    ),
                  ),
                )),
          ),
        AnimatedAlign(
          duration: animSpeed,
          alignment: portraitMode ? Alignment.topCenter : Alignment.centerLeft,
          child: AnimatedPadding(
            duration: animSpeed,
            padding: EdgeInsets.all(padding).add(show ? MediaQuery.paddingOf(context) : EdgeInsets.zero),
            child: AnimatedFractionallySizedBox(
              duration: animSpeed,
              heightFactor: show ? (portraitMode ? 0.40 : 0.9) : 1.0,
              widthFactor: show ? (portraitMode ? 1 : 0.60) : 1.0,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (currentItem != null)
                    AnimatedFadeSize(
                      duration: animSpeed,
                      child: show
                          // Stands in for the player's own top bar, in the
                          // same order: minimize on the far left, the title
                          // where the logo sits, SyncPlay and cast trailing.
                          ? Padding(
                              // Reserve the corner the close button now owns:
                              // in portrait the shrunken player spans the
                              // full width, so the row would run under it.
                              padding: EdgeInsets.only(bottom: 16, right: portraitMode ? 56 : 0),
                              // The player's controls, coloured and drawn as
                              // the bar's are: this sat outside the player's
                              // theme and came out in Material's grey.
                              child: PlayerControlsTheme(
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    PlayerIconButton(
                                      tooltip: context.localized.playerMinimize,
                                      onPressed: minimizePlayer,
                                      icon: const Icon(IconsaxPlusLinear.arrow_down, size: 24),
                                    ),
                                    Expanded(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            currentItem.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: portraitMode
                                                ? Theme.of(context).textTheme.headlineSmall
                                                : Theme.of(context).textTheme.displaySmall,
                                          ),
                                          if (currentItem.label(context.localized) != null)
                                            Text(
                                              currentItem.label(context.localized)!,
                                              maxLines: 2,
                                              overflow: TextOverflow.fade,
                                              style: Theme.of(context).textTheme.bodyMedium,
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SyncPlayButton(),
                                    CastButton(onConnected: () => mounted ? minimizePlayer() : null),
                                  ],
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  Flexible(
                    child: Stack(
                      fit: StackFit.passthrough,
                      children: [
                        // Its own layer, so the controls fading in and out
                        // over it do not repaint the video, nor the video
                        // the controls.
                        RepaintBoundary(
                          child: AnimatedContainer(
                            duration: animSpeed,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(show ? 16 : 0),
                            ),
                            child: widget.video,
                          ),
                        ),
                        // The shrunken player is the way back to the episode
                        // still running inside it: tapping it dismisses the
                        // card and hands the screen back. Sits above the
                        // video and below the real controls, which are not
                        // taking pointers while the card is up anyway.
                        if (show)
                          Positioned.fill(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: hideNextUp,
                            ),
                          ),
                        IgnorePointer(
                          ignoring: show,
                          // Out of the focus order too, not merely faded. The
                          // controls stay in the tree behind the card, so a
                          // remote went on holding a button nobody could see
                          // and every press did nothing - the pad appeared to
                          // die the moment the card came up.
                          child: ExcludeFocus(
                            excluding: show,
                            child: AnimatedOpacity(
                              opacity: show ? 0 : 1,
                              duration: animSpeed,
                              child: RepaintBoundary(child: widget.controls),
                            ),
                          ),
                        ),
                        // Fullscreen player shrunk into a PiP window: same
                        // slim strip the minimized PiP path shows.
                        const PipNextUpStrip(),
                      ],
                    ),
                  ),
                  ExcludeFocus(
                      excluding: !show,
                      child: IgnorePointer(
                        ignoring: !show,
                        child: AnimatedFadeSize(
                          duration: animSpeed,
                          child: show
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 16),
                                  child: Focus(
                                    focusNode: _nextUpControlsScope,
                                    canRequestFocus: false,
                                    child: _NextUpControls(
                                      playNext: nextUp != null ? () => onTimeOut() : null,
                                      playItem: playItem,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      )),
                ],
              ),
            ),
          ),
        ),
        if (AdaptiveLayout.of(context).isDesktop)
          ExcludeFocus(
              excluding: !show,
              child: IgnorePointer(
                ignoring: !show,
                child: AnimatedOpacity(
                  duration: animSpeed,
                  opacity: show ? 1 : 0,
                  child: const Align(
                    alignment: Alignment.topRight,
                    child: DefaultTitleBar(),
                  ),
                ),
              )),
        // Owns the screen's top-right corner rather than the shrunken
        // player's header, so it reads as closing the whole thing and stays
        // clear of the next-up card beneath it. On desktop it sits under the
        // window buttons the title bar above already put there.
        ExcludeFocus(
            excluding: !show,
            child: IgnorePointer(
              ignoring: !show,
              child: AnimatedOpacity(
                duration: animSpeed,
                opacity: show ? 1 : 0,
                child: Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: (AdaptiveLayout.of(context).isDesktop
                              ? defaultTitleBarHeight
                              : MediaQuery.paddingOf(context).top) +
                          8,
                      right: MediaQuery.paddingOf(context).right + 12,
                    ),
                    // Filled, as the one way out of the whole screen.
                    child: LookButton(
                      role: LookRole.secondary,
                      overMedia: true,
                      onTap: () => closePlayer(),
                      tooltip: context.localized.closeVideo,
                      // The size of the player's other icon capsules.
                      width: playerIconSide(context, 24),
                      height: playerIconSide(context, 24),
                      padding: EdgeInsets.zero,
                      child: const Icon(LookCloseButton.glyph, size: 24),
                    ),
                  ),
                ),
              ),
            )),
        if (popOut != null)
          Positioned.fill(
            child: IgnorePointer(
              child: _PopOutOverlay(
                popOut: popOut!,
                onFinished: () {
                  if (mounted) setState(() => popOut = null);
                },
              ),
            ),
          ),
      ],
    );
  }
}

/// The card that offers what comes next, sized for the screen it is on:
/// along the bottom in portrait, a column at the side otherwise.
class NextUpCard extends StatelessWidget {
  const NextUpCard({
    required this.title,
    required this.item,
    required this.timerController,
    required this.portrait,
    this.posterKey,
    this.onTelevision = false,
    this.playFocus,
    this.onPlayNow,
    super.key,
  });

  final String title;
  final ItemBaseModel item;
  final RestartableTimerController timerController;
  final bool portrait;
  final Key? posterKey;

  /// Whether a remote is what will be pressing this, in which case the play
  /// button takes the selection as the card arrives: there is nowhere else for
  /// it to be once the controls behind have left the focus order.
  final bool onTelevision;
  final FocusNode? playFocus;
  final VoidCallback? onPlayNow;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // A fixed share of the width was a sliver on a phone on its side and a
    // wall on an ultrawide; a sensible width, within what the screen has.
    final sideWidth =
        (size.width * 0.3).clamp(340.0, (size.height * 0.6).clamp(340.0, 720.0)).clamp(0.0, size.width - 64);
    return Padding(
      padding: MediaQuery.paddingOf(context).add(EdgeInsets.all(size.shortestSide < 500 ? 16 : 32)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: portrait ? 640 : sideWidth,
          maxHeight: portrait ? size.height * 0.55 : double.infinity,
        ),
        child: Card(
          elevation: 10,
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  spacing: 16,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                    // Only the countdown: quiet, and a clock rather than a
                    // play wedge to start it again, which read as playing
                    // the next one.
                    ProgressFloatingButton(
                      controller: timerController,
                      role: LookRole.secondary,
                      startIcon: const Icon(IconsaxPlusLinear.timer_1, size: 20),
                      tooltip: (counting) => counting ? context.localized.playerPause : context.localized.autoPlay,
                    ),
                  ],
                ),
                const Divider(height: 24),
                Flexible(
                  child: SingleChildScrollView(
                    child: _NextUpInformation(
                      item: item,
                      posterKey: posterKey,
                      onPlayNow: onPlayNow,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                LookButton(
                  role: LookRole.primary,
                  focusNode: playFocus,
                  autofocus: onTelevision,
                  height: 48,
                  onTap: onPlayNow,
                  icon: const Icon(IconsaxPlusBold.next, size: 22),
                  child: Text(context.localized.playNextVideo, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The next-up thumbnail's artwork and where on screen it sat when the next
/// episode was started.
class _PopOut {
  final Rect rect;
  final ItemBaseModel item;

  const _PopOut({required this.rect, required this.item});
}

/// Grows the next episode's artwork out of its thumbnail to fill the player,
/// then fades to reveal the episode now playing underneath.
class _PopOutOverlay extends StatelessWidget {
  final _PopOut popOut;
  final VoidCallback onFinished;

  static const _duration = Duration(milliseconds: 500);

  /// Fraction of the animation spent expanding before the fade begins.
  static const _holdFraction = 0.6;

  const _PopOutOverlay({required this.popOut, required this.onFinished});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final target = Offset.zero & constraints.biggest;
        return TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: _duration,
          curve: Curves.linear,
          onEnd: onFinished,
          builder: (context, value, child) {
            final expansion = Curves.easeOutCubic.transform(value);
            final rect = Rect.lerp(popOut.rect, target, expansion)!;
            final fade = value <= _holdFraction ? 1.0 : 1 - ((value - _holdFraction) / (1 - _holdFraction));
            return Stack(
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: Opacity(
                    opacity: fade.clamp(0.0, 1.0),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16 * (1 - expansion)),
                      child: child,
                    ),
                  ),
                ),
              ],
            );
          },
          child: FladderImage(
            image: popOut.item.images?.primary,
            fit: BoxFit.cover,
          ),
        );
      },
    );
  }
}

class _NextUpInformation extends StatelessWidget {
  final ItemBaseModel item;
  final Key? posterKey;
  final VoidCallback? onPlayNow;

  const _NextUpInformation({
    required this.item,
    this.posterKey,
    this.onPlayNow,
  });

  Widget _playOverlay(BuildContext context) {
    // Only a picture of a button: the artwork under it is the button. Without
    // this the disc took the tap for itself and did nothing with it, so the
    // one spot that says play was the one spot that did not.
    return IgnorePointer(
      child: Align(
        alignment: Alignment.center,
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withValues(alpha: 0.5),
          ),
          child: const ChudderPlayIcon(color: Colors.white),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return switch (item) {
      // A film or a show: the poster, and beside it the name in full - it
      // used to sit under a 150-wide poster and wrap a word to a line - with
      // the year and as much of the summary as the card has room for.
      MovieModel _ || SeriesModel _ => LayoutBuilder(builder: (context, constraints) {
          final posterWidth = (constraints.maxWidth * 0.34).clamp(88.0, 150.0);
          final theme = Theme.of(context);
          final facts = [
            if (item.overview.yearAired != null) item.overview.yearAired.toString(),
            if (item.overview.runTime != null && item.overview.runTime! > Duration.zero)
              _runtime(item.overview.runTime!),
            ...item.overview.genres.take(2),
          ].nonNulls.join("  ·  ");
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              SizedBox(
                width: posterWidth,
                child: AspectRatio(
                  key: posterKey,
                  aspectRatio: 0.67,
                  child: FocusButton(
                    onTap: onPlayNow,
                    borderRadius: FladderTheme.smallShape.borderRadius,
                    overlays: [_playOverlay(context)],
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: FladderImage(image: item.images?.primary),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Text(item.title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                    if (facts.isNotEmpty)
                      Text(facts,
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    if (item.overview.summary.isNotEmpty) SafeHtml.overview(item.overview.summary),
                  ],
                ),
              ),
            ],
          );
        }),
      _ => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.title,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (item.label(context.localized) != null)
              Text(
                item.label(context.localized)!,
              ),
            Flexible(
              child: AspectRatio(
                key: posterKey,
                aspectRatio: 2.1,
                child: FocusButton(
                  onTap: onPlayNow,
                  borderRadius: FladderTheme.smallShape.borderRadius,
                  overlays: [_playOverlay(context)],
                  child: Card(
                    child: FladderImage(
                      image: item.images?.primary,
                    ),
                  ),
                ),
              ),
            ),
            Text(
              context.localized.overview,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            SafeHtml.overview(item.overview.summary),
            const SizedBox(height: 12)
          ].addInBetween(
            const SizedBox(height: 8),
          ),
        )
    };
  }
}

/// The slice of the player's chrome that stays live while the next-up card is
/// up. The card used to take every control with it, which left the episode
/// still running underneath unreachable - it could not be paused, scrubbed
/// back into, or turned down without dismissing the card first.
///
/// Deliberately a subset. The track pickers, seek skips and playback readouts
/// belong to an episode that is on its way out, and the overflow menu is the
/// way back to all of them.
class _NextUpControls extends ConsumerStatefulWidget {
  /// Starts the episode the card is offering, with the same pop-out the
  /// countdown uses. Null when there is nothing queued behind this one.
  final VoidCallback? playNext;

  /// Starts some other item - the previous episode, once the row has looked
  /// one up.
  final void Function(ItemBaseModel item) playItem;

  const _NextUpControls({
    required this.playNext,
    required this.playItem,
  });

  @override
  ConsumerState<_NextUpControls> createState() => _NextUpControlsState();
}

class _NextUpControlsState extends ConsumerState<_NextUpControls> {
  bool wasPlaying = false;

  @override
  Widget build(BuildContext context) {
    // Only what the buttons show: the bar and the times watch the position
    // themselves, below, so the buttons do not rebuild with every tick.
    final buffering = ref.watch(mediaPlaybackProvider.select((value) => value.buffering));
    final previousVideo = ref.watchEveryCopy(playBackModel, (value) => value?.previousVideo);
    // The bottom bar's rule for the same two buttons: on a handheld the volume
    // keys and a permanently full screen leave them nothing to do.
    final handheld = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone && !AdaptiveLayout.of(context).isDesktop;

    // The player's controls, coloured and drawn as the bar's are: this sat
    // outside the player's theme and came out in Material's grey.
    return PlayerControlsTheme(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Consumer(builder: (context, ref, _) {
            ref.watch(mediaPlaybackProvider.select((value) => (value.position, value.duration, value.buffer)));
            final mediaPlayback = ref.read(mediaPlaybackProvider);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 25,
                  child: VideoProgressBar(
                    wasPlayingChanged: (value) => wasPlaying = value,
                    wasPlaying: wasPlaying,
                    duration: mediaPlayback.duration,
                    position: mediaPlayback.position,
                    buffer: mediaPlayback.buffer,
                    buffering: ref.watch(playbackLoadingProvider),
                    // Nothing to keep awake here: the card has its own countdown and
                    // the chrome behind it is already hidden.
                    timerReset: () {},
                    onPositionChanged: (position) => ref.read(videoPlayerProvider.notifier).userSeek(position),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        mediaPlayback.position.readAbleDuration,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      Text(
                        "-${(mediaPlayback.duration - mediaPlayback.position).readAbleDuration}",
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            );
          }),
          // Glass's capsule round the transport needs air under the times, or
          // its rim sits on them.
          SizedBox(height: ButtonLookData.of(context).look == ButtonLook.glass ? 12 : 4),
          // The bottom bar's own shape: the overflow menu holding the left
          // flank, the transport centred on play/pause, volume and full screen
          // trailing right.
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    PlayerIconButton(
                      tooltip: context.localized.options,
                      onPressed: () => showVideoPlayerOptions(context),
                      icon: const PlayerGlyph.more(),
                    ),
                  ],
                ),
              ),
              PlayerControlGroup(
                spacing: 6,
                children: [
                  PlayerIconButton(
                    onPressed:
                        previousVideo != null && !buffering ? () => widget.playItem(previousVideo) : null,
                    iconSize: 30,
                    icon: const Icon(IconsaxPlusLinear.previous),
                  ),
                  const PlaybackPlayButton(),
                  PlayerIconButton(
                    onPressed: buffering ? null : widget.playNext,
                    tooltip: context.localized.playNextVideo,
                    iconSize: 30,
                    icon: const Icon(IconsaxPlusLinear.next),
                  ),
                ],
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!handheld) const VideoVolumeSlider(collapsed: true),
                    if (!handheld) const FullScreenButton(),
                  ].addInBetween(const SizedBox(width: 8)),
                ),
              ),
            ].addInBetween(const SizedBox(width: 6)),
          ),
        ],
      ),
    );
  }
}

String _runtime(Duration duration) =>
    duration.inHours > 0 ? '${duration.inHours}h ${duration.inMinutes.remainder(60)}m' : '${duration.inMinutes}m';
