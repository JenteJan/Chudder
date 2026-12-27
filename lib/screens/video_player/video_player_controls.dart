import 'dart:async';

import 'package:async/async.dart';
import 'package:logging/logging.dart';
import 'package:volume_controller/volume_controller.dart';

import 'package:chudder/providers/every_copy.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/key_combinations.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/track_selection.dart';
import 'package:chudder/providers/pip_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/player_controls_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/seek_undo_provider.dart';
import 'package:chudder/screens/shared/default_title_bar.dart';
import 'package:chudder/screens/video_player/components/subtitle_timing_notice.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/screens/video_player/components/cast_remote_layout.dart';
import 'package:chudder/screens/video_player/components/cast_still.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/screens/video_player/components/playback_play_button.dart';
import 'package:chudder/util/media_keys.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/digit_keys.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/screens/video_player/components/player_option_labels.dart';
import 'package:chudder/screens/video_player/components/portrait_player_layout.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/screens/video_player/components/scrub_ramp.dart';
import 'package:chudder/screens/video_player/components/syncplay_command_indicator.dart';
import 'package:chudder/screens/video_player/components/video_playback_information.dart';
import 'package:chudder/screens/video_player/components/video_player_controls_extras.dart';
import 'package:chudder/screens/video_player/components/video_player_episodes.dart';
import 'package:chudder/screens/video_player/components/video_player_queue.dart';
import 'package:chudder/screens/video_player/components/video_player_related.dart';
import 'package:chudder/screens/video_player/components/video_player_options_sheet.dart';
import 'package:chudder/screens/video_player/components/video_player_quality_controls.dart';
import 'package:chudder/screens/video_player/components/video_player_scaling_indicator.dart';
import 'package:chudder/screens/video_player/components/video_player_screenshot_indicator.dart';
import 'package:chudder/screens/video_player/components/video_player_seek_indicator.dart';
import 'package:chudder/screens/video_player/components/video_player_speed_indicator.dart';
import 'package:chudder/screens/video_player/components/video_player_volume_indicator.dart';
import 'package:chudder/screens/video_player/components/video_progress_bar.dart';
import 'package:chudder/screens/video_player/components/video_volume_slider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/back_intent_dpad.dart';
import 'package:chudder/widgets/shared/fade_and_drop.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/player_shortcuts.dart';
import 'package:chudder/util/trackpad_navigation.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/input_handler.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:chudder/widgets/shared/focus_mark_clip.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/screens/video_player/components/subtitle_fixes.dart';
import 'package:chudder/screens/video_player/components/media_info_tag.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/size_select.dart';
import 'package:chudder/routes/opened_from_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

class DesktopControls extends ConsumerStatefulWidget {
  const DesktopControls({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _DesktopControlsState();
}

class _DesktopControlsState extends ConsumerState<DesktopControls> with TickerProviderStateMixin {
  final GlobalKey _bottomControlsKey = GlobalKey();

  late final initInputDevice = AdaptiveLayout.inputDeviceOf(context);

  late RestartableTimer timer = RestartableTimer(
    const Duration(seconds: 4),
    () {
      if (!mounted) return;
      // Paused, the controls stay: playing again starts the count afresh.
      if (!ref.read(mediaPlaybackProvider).playing) return;
      // While casting there's no video underneath — the controls ARE the
      // screen, so they stay visible.
      if (ref.read(videoPlayerProvider).isCasting) return;
      // Nor while a dialog is up. Hiding the controls underneath one takes the
      // selection with it - down to the player surface, behind the barrier,
      // where it is invisible and nothing responds to the pad. Wait instead,
      // and the controls are still there when the dialog closes.
      if (!_routeIsCurrent) {
        timer.reset();
        return;
      }
      // Nor while the scrubber is walked and waiting for OK: hiding the
      // controls would take the walk with them, unanswered.
      if (_scrubTarget != null) {
        timer.reset();
        return;
      }
      toggleOverlay(value: false);
    },
  );

  bool _volumePanelOpen = false;

  /// The buttons a quick choice opens above, on a desk.
  final GlobalKey _subtitlesKey = GlobalKey(debugLabel: 'subtitles');
  final GlobalKey _audioKey = GlobalKey(debugLabel: 'audio');
  final GlobalKey _qualityKey = GlobalKey(debugLabel: 'quality');
  final GlobalKey _speedKey = GlobalKey(debugLabel: 'speed');
  final GlobalKey _moreKey = GlobalKey(debugLabel: 'more');

  /// The full screen button turned the phone on its side; its exit button
  /// turns it back. Turning the phone by hand needs none of this.
  bool _forcedSideways = false;

  /// Somewhere for focus to sit while the controls are down.
  ///
  /// Focus must never be left with nowhere to be. Hiding the controls takes
  /// them out of the focus order, and a focus that has landed nowhere receives
  /// no key events at all - which is how a remote stopped answering after the
  /// controls timed out, and could not be got back.
  final FocusNode _playerFocus = FocusNode(debugLabel: 'playerSurface');

  /// The controls, as somewhere focus can be sent.
  final FocusScopeNode _controlsScope = FocusScopeNode(debugLabel: 'playerControls');

  /// The input the last build saw, for the keyboard handler below.
  InputDevice? _input;

  /// Seeks to [target] from the bar or a walked scrubber, keeping the way
  /// back: a toast with Undo, Ctrl+Z at a keyboard, Back on a remote. A run
  /// of jumps shares the one toast and the one way back - see [SeekUndo].
  void _jumpTo(Duration target) => ref.read(seekUndoProvider).seek(target, context: context);

  /// Back to where the last run of jumps began. Whether there was one.
  bool _undoJump() {
    if (!mounted || !ref.read(seekUndoProvider).undo()) return false;
    timer.reset();
    return true;
  }

  /// Play, pause, stop, next and the rest, from a remote or from the
  /// television itself over HDMI-CEC. Through the container: a press is
  /// carried out a turn later, when this may already be gone.
  late final PlayerMediaKeys _mediaKeys = PlayerMediaKeys(
    (command) => _container.read(videoPlayerProvider.notifier).mediaCommand(command, MediaCommandSource.keyEvent),
  );

  /// Keys taken by [_onRawKey] on the way down, whose release is taken too.
  final Set<PhysicalKeyboardKey> _rawTaken = {};

  /// A remote's presses while the controls are down, or while the selection
  /// is somewhere outside the player, taken before the focus tree sees them.
  ///
  /// Left to the focus tree, a press went to whatever held the selection: a
  /// control kept focused under the faded controls took OK for itself - so
  /// one OK paused only when the selection had been left on pause - and
  /// after the next film started by itself the selection was on a card that
  /// was gone, where no press reached the player at all.
  bool _onRawKey(KeyEvent event) {
    if (event is KeyUpEvent) return _rawTaken.remove(event.physicalKey);
    if (!mounted || _input != InputDevice.dPad) return false;
    if (!_routeIsCurrent || KeyGuard.holdingFocus || _container.read(nextUpVisibleProvider)) return false;
    final primary = FocusManager.instance.primaryFocus;
    final inPlayer = primary != null &&
        (primary == _playerFocus || primary == _controlsScope || _controlsScope.descendants.contains(primary));
    final digit = event is KeyDownEvent && digitOfKey(event.logicalKey) != null;
    if (showOverlay && inPlayer) return false;
    // The skip button holding the selection with the controls down presses
    // itself on OK, as every button does; see [_okUnsteered].
    if (_skipFocus.hasPrimaryFocus && _isOkKey(event.logicalKey)) return false;
    if (!digit && !_isRemoteKey(event)) return false;
    if (!inPlayer && _playerFocus.canRequestFocus) _playerFocus.requestFocus();
    if (_handleRemoteKey(InputDevice.dPad, event) == KeyEventResult.ignored) return false;
    _rawTaken.add(event.physicalKey);
    return true;
  }

  /// Play/pause, which is where a remote should find itself when the controls
  /// first come up - it is the one control anybody is looking for.
  final FocusNode _playPauseFocus = FocusNode(debugLabel: 'playPause');

  /// The scrubber and the volume, which a remote steers rather than presses.
  final FocusNode _scrubberFocus = FocusNode(debugLabel: 'scrubber');
  final FocusNode _volumeFocus = FocusNode(debugLabel: 'volume');

  /// The skip-intro button (recap, preview, credits, commercial alike).
  ///
  /// It stands in the controls' scope, so the remote walks to it from them
  /// and back, but outside their [ExcludeFocus]: with the controls down it is
  /// where the remote rests, and OK presses it - see [_settleSkipFocus].
  final FocusNode _skipFocus = FocusNode(debugLabel: 'skipSegment');

  /// Whether a skip button is on offer to the remote: set by [segmentSkip]
  /// as it builds.
  bool _skipOffered = false;

  /// Where the scrubber has been walked to, before it is committed.
  ///
  /// A remote seeks by travelling: you hold a direction and watch the position
  /// move, then stop where you want it. Seeking the player on every press
  /// instead would ask it to reopen the stream a dozen times on the way, which
  /// is what made a single press jump so far - the step had to be large enough
  /// to be worth one seek.
  ///
  /// Nothing is sought until OK: the walk is only a proposal, read off the
  /// preview, and Back or leaving the bar withdraws it. The controls stay up
  /// for as long as one is pending - see [timer].
  ///
  /// Only the bar listens: a held arrow moves it at every repeat, and each
  /// one built every button of the controls again.
  final ValueNotifier<Duration?> _scrubWalk = ValueNotifier(null);
  Duration? get _scrubTarget => _scrubWalk.value;

  /// What the bar shows besides the playback: the walk, and the ring round it.
  late final Listenable _scrubberChanges = Listenable.merge([_scrubWalk, _scrubberFocus]);

  /// How far each press moves - a tap a nudge, a hold a ramp. See [ScrubRamp].
  final ScrubRamp _scrubRamp = ScrubRamp();

  /// The scrub ramp's clock: when each press arrived. Not the key event's
  /// own time - on Android under Flutter 3.47 that comes in a thousandth of
  /// its size (the system's milliseconds read as microseconds), so a hold
  /// seemed to last no time at all: every repeat moved a sliver and the walk
  /// never sped up.
  static final Stopwatch _scrubClock = Stopwatch()..start();

  final fadeDuration = const Duration(milliseconds: 350);

  /// On a remote the controls come at once and only fade out: see
  /// [FadeAndDrop.fadeInDuration].
  Duration? get fadeInDuration => AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad ? Duration.zero : null;
  bool showOverlay = true;
  bool wasPlaying = false;
  SystemUiMode? _currentSystemUiMode;

  bool _speedBoostActive = false;
  double? _originalSpeed;

  Offset? _doubleTapPosition;

  final SeekIndicatorController _seekController = SeekIndicatorController();

  String? _vDragSide;
  double? _vDragStartValue;
  double? _vDragLastValue;

  int? _lastSelectedSubtitleIndex;

  @override
  void initState() {
    super.initState();
    _container = ProviderScope.containerOf(context, listen: false);
    HardwareKeyboard.instance.addHandler(_onRawKey);
    _mediaKeys.attach();
    _controlsVisible = _container.read(playerControlsVisibleProvider.notifier);
    timer.reset();
    _lastSelectedSubtitleIndex = null;

    // Said once at the start as well as on every change. The controls open
    // already showing, so [toggleOverlay] - which only speaks when the answer
    // changes - never got to say so, and the seek indicator went on believing
    // they were down. It kept its arrows bound and seeked ten seconds on top
    // of every press that was meant to be walking the scrubber.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controlsVisible.state = showOverlay;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page opened from the player leaves it as Back does.
    bindPlayerExit(this, context, () => leavePlayer(context));
  }

  /// Held from the start so it can still be cleared once this is going away.
  /// The container itself, held from [initState], for anything that has to
  /// reach a provider from [dispose] or later.
  ///
  /// `ref` is unusable by then - the element is already unmounted - and a
  /// throw from inside dispose leaves Flutter's own unmount half done, which
  /// is a tree that cannot build another frame until the app restarts. The
  /// container does not care whether this widget still exists.
  late final ProviderContainer _container;

  // Not a lazy initialiser: one of those resolves on first use, and the first
  // use could be [dispose].
  late final StateController<bool> _controlsVisible;

  @override
  void dispose() {
    unbindPlayerExit(this);
    HardwareKeyboard.instance.removeHandler(_onRawKey);
    _mediaKeys.detach();
    // A way back into a player that is gone is no way back. Deferred like the
    // write below: taking the toast down touches the overlay, mid-unmount.
    // Read now - the container itself may be gone by then.
    final seekUndo = _container.read(seekUndoProvider);
    Future(seekUndo.clear);
    // Nothing is on top of the player any more.
    //
    // Deferred: dispose can run inside a build - unmounting happens while the
    // tree is being rebuilt - and writing a provider there throws
    // "Tried to modify a provider while the widget tree was building". The
    // throw lands mid-unmount, which is what produced the "deactivated
    // widget's ancestor" and "_lifecycleState != defunct" cascade behind it.
    // The container outlives this widget, so the write is safe a tick later.
    final controlsVisible = _controlsVisible;
    // Unless the app itself is gone by then.
    Future(() {
      if (controlsVisible.mounted) controlsVisible.state = false;
    });
    _clickToggle?.cancel();
    _playerFocus.dispose();
    _controlsScope.dispose();
    _playPauseFocus.dispose();
    _scrubberFocus.dispose();
    _scrubWalk.dispose();
    _volumeFocus.dispose();
    _skipFocus.dispose();
    // Never cancelled before: it went on to fire after the player was gone and
    // reached for providers through an element that was no longer in the tree.
    timer.cancel();
    _pullSpring?.dispose();
    _deactivateSpeedBoost();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isInPip = ref.watch(pipStateProvider).asData?.value ?? false;
    final player = ref.watch(videoPlayerProvider);
    if (isInPip) {
      // Keep only the subtitle widget so it's captured in the PiP frame.
      final pipSubtitleWidget = player.subtitleWidget(false, controlsKey: _bottomControlsKey);
      return Stack(
        children: [
          if (pipSubtitleWidget != null) Positioned.fill(child: pipSubtitleWidget),
        ],
      );
    }
    final mediaSegments = ref.watch(playBackModel.select((value) => value?.mediaSegments));
    final subtitleWidget = player.subtitleWidget(showOverlay, controlsKey: _bottomControlsKey);
    final isDesktop = AdaptiveLayout.of(context).isDesktop || kIsWeb;
    final speedBoostEnabled = ref.watch(videoPlayerSettingsProvider.select((value) => value.enableSpeedBoost));

    // Read every build, unlike [initInputDevice], which is taken once when the
    // player opens and never revised - so starting playback with a mouse left
    // it saying "pointer" for the whole session and a remote picked up
    // afterwards was never recognised as one.
    final inputDevice = AdaptiveLayout.inputDeviceOf(context);
    _input = inputDevice;
    // Nothing plays under the controls while casting: they are the screen, a
    // remote, rather than an overlay that fades over a picture.
    final casting = player.isCasting;
    // The controls hide only while playing; playing again starts the count.
    ref.listen(mediaPlaybackProvider.select((value) => value.playing), (previous, playing) {
      if (playing && previous == false) timer.reset();
    });
    // Up while an item opens, so the loading is in sight; the count to hide
    // them starts once it plays. See [toggleOverlay].
    ref.listen(mediaPlaybackProvider.select((value) => value.awaitingFirstFrame), (previous, opening) {
      if (opening) {
        toggleOverlay(value: true);
      } else {
        timer.reset();
      }
    });
    final split = portraitSplitFor(context, ref);

    return Listener(
      onPointerSignal: setVolume,
      child: InputHandler(
        autoFocus: true,
        keyMap: ref
            .watch(videoPlayerSettingsProvider.select((value) => value.currentShortcuts))
            .withoutPlainArrows(when: inputDevice == InputDevice.dPad),
        keyMapResult: _onKey,
        onKeyEvent: (node, event) {
          // Already carried out by [_onRawKey]: an Android key reaches both,
          // and a second go at an OK skipped and then paused, or paused and
          // played again.
          if (event is! KeyUpEvent && _rawTaken.contains(event.physicalKey)) return KeyEventResult.handled;
          final remote = _handleRemoteKey(inputDevice, event);
          if (remote != KeyEventResult.ignored) return remote;
          // Ctrl+Z, or Cmd+Z on a Mac: the usual undo, for the last jump.
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.keyZ &&
              (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed) &&
              _undoJump()) {
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.space) {
            if (event is KeyDownEvent) {
              _spaceHolds = isDesktop &&
                  speedBoostEnabled &&
                  ref.read(videoPlayerSettingsProvider).currentShortcuts[VideoHotKeys.playPause]?.isJust(event.logicalKey) ==
                      true &&
                  !HardwareKeyboard.instance.logicalKeysPressed.any(KeyCombination.modifierKeys.contains);
            }
            if (_spaceHolds) return _handleSpacebarEvent(event);
          }
          return KeyEventResult.ignored;
        },
        child: PopScope(
          canPop: false,
          // Back, backspace and the mouse's back button leave the player. At a
          // desk that is not the film: it drops to the minimized surfaces and
          // plays on, and stopping is the close button's job. On a television
          // leaving is stopping - see leavePlayer.
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            // A walked scrubber goes back to where the walk began, and the
            // player stays. The key handler catches back as a key; Android
            // sends its back button as a system back instead, straight here,
            // and the walk closed the film.
            if (_scrubTarget != null) {
              _cancelScrub();
              return;
            }
            if (_input == InputDevice.dPad && _undoJump()) return;
            // The subtitle timing open over the picture goes first.
            if (ref.read(subtitleTimingProvider.notifier).back()) return;
            leavePlayer(context);
          },
          child: Focus(
              focusNode: _playerFocus,
              // Not a stop on the way round - only a home for focus while the
              // controls are down.
              skipTraversal: true,
              child: MouseRegion(
                cursor: showOverlay ? SystemMouseCursors.basic : SystemMouseCursors.none,
                // Not when a pad takes over: the app shuts the pointer out
                // then (see InputDetector), which reads here as the mouse
                // leaving - and took the controls down under the first arrow
                // key, so the next ones seeked instead of reaching a button.
                onExit: (event) {
                  if (_input == InputDevice.dPad) return;
                  toggleOverlay(value: false);
                },
                onEnter: (event) => toggleOverlay(value: true),
                onHover: AdaptiveLayout.of(context).isDesktop || kIsWeb ? (event) => toggleOverlay(value: true) : null,
                child: Stack(
                  children: [
                    if (casting) Positioned.fill(child: castRemote(context)),
                    if (split) Positioned.fill(child: portraitPlayer(context, mediaSegments, player, player.subtitleWidget(false))),
                    if (!casting && !split)
                    Positioned.fill(
                      child: GestureDetector(
                        onTap: initInputDevice == InputDevice.pointer ? null : () => toggleOverlay(),
                        onDoubleTapDown: initInputDevice == InputDevice.touch ? _handleDoubleTapDown : null,
                        onDoubleTap: initInputDevice == InputDevice.pointer
                            ? () => fullScreenHelper.toggleFullScreen(ref.read)
                            : _handleDoubleTapSeek,
                        onLongPressStart: initInputDevice == InputDevice.touch ? _handleLongPressStart : null,
                        onLongPressEnd: initInputDevice == InputDevice.touch ? _handleLongPressEnd : null,
                        onVerticalDragStart: initInputDevice == InputDevice.touch ? _handleVerticalDragStart : null,
                        onVerticalDragUpdate: initInputDevice == InputDevice.touch ? _handleVerticalDragUpdate : null,
                        onVerticalDragEnd: initInputDevice == InputDevice.touch ? _handleVerticalDragEnd : null,
                        //better play/pause handling on Desktop (works with dragging on click)
                        onHorizontalDragDown:
                            initInputDevice == InputDevice.pointer ? (details) => _clickPlayPause() : null,
                      ),
                    ),
                    if (!split) ?subtitleWidget,
                    if ((AdaptiveLayout.of(context).isDesktop || kIsWeb) && !casting && !_onTelevision)
                      // The mouse's big play over a paused picture. Not a
                      // stop for the arrows, which have play on the bar.
                      ExcludeFocus(
                        excluding: _steered,
                        child: Consumer(builder: (context, ref, child) {
                          final playing = ref.watch(mediaPlaybackProvider.select((value) => value.playing));
                          // Not over a wait either: play is the play button's spinner then.
                          final buffering = ref.watch(mediaPlaybackProvider.select((value) => value.buffering)) ||
                              ref.watch(playbackLoadingProvider);
                          return playButton(playing, buffering);
                        }),
                      ),
                    if (!casting && !split)
                    // The skip button shares the controls' scope, so the
                    // remote's arrows go between them; it stays reachable
                    // while they are down, where it is the only thing to press.
                    Positioned.fill(
                      child: FocusScope(
                        node: _controlsScope,
                        child: Stack(
                          children: [
                            IgnorePointer(
                              ignoring: !showOverlay,
                              // Out of the focus order as well as out of reach while they
                              // are down: they stay in the tree, only faded, so without
                              // this a remote could put focus on something invisible.
                              child: ExcludeFocus(
                                excluding: !showOverlay,
                                // Gone once faded out: kept at opacity 0 they rebuilt
                                // the bar and its preview with every position tick.
                                child: FadeAndDrop(
                                  duration: fadeDuration,
                                  fadeInDuration: fadeInDuration,
                                  visible: showOverlay,
                                  onDropping: _rememberControlFocus,
                                  child: UncoveredByPlayerPanel(
                                    child: Column(
                                      children: [
                                        topButtons(context),
                                        const Spacer(),
                                        bottomButtons(context),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: segmentSkip(mediaSegments, player),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    VideoPlayerSeekIndicator(controller: _seekController),
                    const VideoPlayerVolumeIndicator(),
                    const VideoPlayerSpeedIndicator(),
                    const VideoPlayerScreenshotIndicator(),
                    if (VideoHotKeys.cycleUpscaling.appliesHere) const VideoPlayerScalingIndicator(),
                    SubtitleTimingBar(controlsVisible: showOverlay),
                    const SubtitleTimingNoticeLayer(),
                    const SyncPlayCommandIndicator(),
                  ],
                ),
              )),
        ),
      ),
    );
  }

  /// What the cast remote shows besides the picture: the name, the transport
  /// row and the playing choices as icon + value - the same pieces as the
  /// player itself.
  ({String title, String? subtitle, List<Widget> transport, List<Widget> trackButtons}) remoteParts(
      BuildContext context, WidgetRef ref) {
    final item = ref.watchEveryCopy(playBackModel, (value) => value?.item);
    final player = ref.watch(videoPlayerProvider);
    final playing = ref.watch(mediaPlaybackProvider.select((state) => state.playing));
    final bitRateOptions = ref.watch(playBackModel.select((value) => value?.bitRateOptions));
    final hasPrevious = ref.watch(playBackModel.select((value) => value?.previousVideo != null));
    final hasNext = ref.watch(playBackModel.select((value) => value?.nextVideo != null));
    final hasEpisodes = ref.watch(playBackModel.select(canBrowseEpisodes));
    final hasQueue = ref.watch(playBackModel.select(canShowPlayerQueue));
    final cultures = ref.watch(culturesProvider);
    final sub = ref.watch(playBackModel.select((value) => value?.mediaStreams?.currentSubStream));
    final subLanguage = trackLanguage(context, player.shownSubtitle(sub), cultures);
    final audioStream = ref.watch(playBackModel.select((value) => value?.mediaStreams?.currentAudioStream));
    final String? audioLanguage = audioStream == null ? null : trackLanguage(context, audioStream, cultures);
    final stacked = RemoteControlsPanel.stackedFor(context);

    final (String title, String? subtitle) = switch (item) {
      EpisodeModel episode => (
          episode.name,
          [episode.seriesName, episode.seasonEpisodeLabel(context.localized)].nonNulls.join(' · '),
        ),
      null => ('', null),
      _ => (item.name, item.overview.yearAired?.toString()),
    };

    return (
      title: title,
      subtitle: subtitle,
      // Previous and next come as a pair, the one there is nothing for
      // disabled, so play stays in the middle.
      transport: [
        if (hasPrevious || hasNext) previousButton,
        seekBackwardButton(ref),
        PlayerPlayButton(
          playing: playing,
          size: 64,
          focusNode: _playPauseFocus,
          onPressed: () => ref.read(videoPlayerProvider.notifier).userPlayOrPause(),
        ),
        seekForwardButton(ref),
        if (hasPrevious || hasNext) nextVideoButton,
      ],
      trackButtons: [
        PlayerValueButton(
          key: _subtitlesKey,
          stacked: stacked,
          icon: const Icon(IconsaxPlusLinear.subtitle),
          label: context.localized.subtitles,
          value: subLanguage,
          onPressed: () => showSubSelection(context, anchorKey: _subtitlesKey),
        ),
        PlayerValueButton(
          key: _audioKey,
          stacked: stacked,
          icon: const Icon(IconsaxPlusLinear.audio_square),
          label: context.localized.audio(1),
          value: audioLanguage,
          onPressed: () => showAudioSelection(context, anchorKey: _audioKey),
        ),
        if (bitRateOptions?.isNotEmpty == true && player.hasPlayer && player.takesQuality)
          PlayerValueButton(
            key: _qualityKey,
            stacked: stacked,
            icon: const Icon(IconsaxPlusLinear.speedometer),
            label: context.localized.qualityOptionsTitle,
            value: switch (bitRateOptions?.enabledFirst.keys.firstOrNull) {
              final Bitrate bitrate => qualityLabel(context, bitrate),
              null => null,
            },
            onPressed: () => openQualityOptions(context, anchorKey: _qualityKey),
          ),
        if (hasEpisodes)
          PlayerValueButton(
            stacked: stacked,
            icon: const PlayerGlyph.episodes(),
            label: context.localized.episode(2),
            // Stacked, every button in the row says something under its icon.
            value: stacked ? context.localized.episode(2) : null,
            onPressed: () => showPlayerEpisodes(context, ref),
          ),
        if (hasQueue)
          PlayerValueButton(
            stacked: stacked,
            icon: const PlayerGlyph.queue(),
            label: context.localized.queue,
            value: stacked ? context.localized.queue : null,
            onPressed: () => showPlayerQueue(context, ref),
          ),
        PlayerValueButton(
          key: _moreKey,
          stacked: stacked,
          icon: const PlayerGlyph.more(),
          label: context.localized.options,
          value: stacked ? context.localized.playerMore : null,
          onPressed: () => showVideoPlayerOptions(context, anchorKey: _moreKey),
        ),
      ],
    );
  }

  /// The whole screen while casting - see [CastRemoteLayout].
  Widget castRemote(BuildContext context) {
    return Consumer(builder: (context, ref, child) {
      final item = ref.watchEveryCopy(playBackModel, (value) => value?.item);
      final mediaSegments = ref.watch(playBackModel.select((value) => value?.mediaSegments));
      final player = ref.watch(videoPlayerProvider);
      final deviceName = ref.watch(castProvider.select((value) => value.connectedDeviceName));
      final failed = ref.watch(mediaPlaybackProvider.select((value) => value.errorPlaying));
      final parts = remoteParts(context, ref);

      // The remote is a page of its own, not controls on a picture: its
      // buttons are drawn for the surface.
      return PlayerControlPlace(
        overMedia: false,
        child: CastRemoteLayout(
          deviceName: deviceName,
          title: parts.title,
          subtitle: parts.subtitle,
          still: castStill(item),
          stillOverlay: segmentSkip(mediaSegments, player),
          problem: failed ? context.localized.castCouldNotPlay(deviceName ?? player.castDeviceName ?? '') : null,
          onRetry: failed && ref.read(videoPlayerProvider.notifier).canRetryOnCast
              ? () => ref.read(videoPlayerProvider.notifier).retryOnCast()
              : null,
          onMinimize: _onTelevision ? null : () => minimizePlayer(context),
          onTitle: _openPlayingPage(item),
          // Held upright on a touch screen, down from the still pulls the
          // remote to the bar, as it pulls the video held upright.
          onPullStart: castPullable(context, ref) ? _pullStart : null,
          onPullUpdate: _pullUpdate,
          onPullEnd: _pullEnd,
          onDevice: () => showCastPicker(context, ref),
          topTrailing: [
            const SyncPlayButton(),
            PlayerIconButton(
              tooltip: context.localized.stop,
              onPressed: () => closePlayer(),
              icon: const Icon(LookCloseButton.glyph),
            ),
          ],
          progress: _liveProgressBar(showName: false),
          transport: parts.transport,
          trackButtons: parts.trackButtons,
          // The TV's own volume: the phone's keys only reach it on some casts.
          // None for a device whose volume is fixed.
          volume: ref.watch(volumeFixedProvider) ? null : const VideoVolumeSlider(stretch: true),
        ),
      );
    });
  }

  /// A phone held upright: the video in a band across the top - see
  /// [portraitVideoRect] - with its own controls over it, and below it the
  /// panel: what is playing, the playing choices as icon + value, and the
  /// show's episodes. Tapping the picture shows and hides the controls on it;
  /// the panel stays.
  Widget portraitPlayer(BuildContext context, MediaSegmentsModel? mediaSegments, MediaControlsWrapper player,
      Widget? subtitleWidget) {
    return Consumer(builder: (context, ref, child) {
      final videoSize = ref.watch(playBackModel.select((value) {
        final video = value?.mediaStreams?.videoStreams.firstOrNull;
        if (video == null || video.width <= 0 || video.height <= 0) return null;
        return Size(video.width.toDouble(), video.height.toDouble());
      }));
      final item = ref.watchEveryCopy(playBackModel, (value) => value?.item);
      final hasPrevious = ref.watch(playBackModel.select((value) => value?.previousVideo != null));
      final hasNext = ref.watch(playBackModel.select((value) => value?.nextVideo != null));
      final hasQueue = ref.watch(playBackModel.select(canShowPlayerQueue));
      final bitRateOptions = ref.watch(playBackModel.select((value) => value?.bitRateOptions));
      final speed = ref.watch(playbackRateProvider);
      // The language by name, as the pickers say it; the codec and channels
      // are in the audio picker.
      final cultures = ref.watch(culturesProvider);
      final subLanguage =
          trackLanguage(context, ref.watch(playBackModel.select((value) => value?.mediaStreams?.currentSubStream)), cultures);
      final audioStream = ref.watch(playBackModel.select((value) => value?.mediaStreams?.currentAudioStream));
      final String? audioLanguage = audioStream == null ? null : trackLanguage(context, audioStream, cultures);
      final theme = Theme.of(context);
      final padding = MediaQuery.paddingOf(context);
      final phone = playerOnPhone(context, ref);

      final (String title, String? detail) = switch (item) {
        EpisodeModel episode => (
            episode.name,
            [episode.seriesName, episode.seasonEpisodeLabel(context.localized)].nonNulls.join(' · '),
          ),
        null => ('', null),
        _ => (item.name, item.overview.yearAired?.toString()),
      };

      return LayoutBuilder(builder: (context, constraints) {
        final band = portraitVideoRect(constraints.biggest, padding, videoSize);
        return Stack(
          children: [
            // The picture: tap for its controls; the touch gestures that act
            // on the video; the subtitles and skip button over it.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: band.bottom,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => toggleOverlay(),
                      onDoubleTapDown: _handleDoubleTapDown,
                      onDoubleTap: _handleDoubleTapSeek,
                      onLongPressStart: _handleLongPressStart,
                      onLongPressEnd: _handleLongPressEnd,
                      // Down pulls the player toward the floating window, as
                      // a phone's video apps do; the brightness and volume
                      // swipes are the sideways player's.
                      onVerticalDragStart: (_) => _pullStart(),
                      onVerticalDragUpdate: _pullUpdate,
                      onVerticalDragEnd: _pullEnd,
                      onVerticalDragCancel: () => _pullEnd(null),
                    ),
                  ),
                  ?subtitleWidget,
                  IgnorePointer(
                    ignoring: !showOverlay,
                    child: ExcludeFocus(
                      excluding: !showOverlay,
                      child: FadeAndDrop(
                        duration: fadeDuration,
                        fadeInDuration: fadeInDuration,
                        visible: showOverlay,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0, 0.38, 0.62, 1],
                                      colors: [
                                        Colors.black.withValues(alpha: 0.7),
                                        Colors.black.withValues(alpha: 0.25),
                                        Colors.black.withValues(alpha: 0.25),
                                        Colors.black.withValues(alpha: 0.75),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 4 + padding.left,
                              right: 4 + padding.right,
                              top: band.top + 4,
                              child: Row(
                                children: [
                                  PlayerIconButton(
                                    tooltip: context.localized.playerMinimize,
                                    onPressed: () => minimizePlayer(context),
                                    icon: const Icon(IconsaxPlusLinear.arrow_down, size: 24),
                                  ),
                                  const Spacer(),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: playerControlGap(context),
                                    children: [
                                      const SyncPlayButton(),
                                      const CastButton(),
                                      PlayerIconButton(
                                        tooltip: context.localized.stop,
                                        onPressed: () => closePlayer(),
                                        icon: const Icon(LookCloseButton.glyph),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              top: band.top + band.height / 2 - 26,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                spacing: 6,
                                children: [
                                  // Previous and next as a pair, the one there
                                  // is nothing for disabled: play stays centred.
                                  PlayerControlGroup(
                                    spacing: 6,
                                    children: [
                                      if (hasPrevious || hasNext) previousButton,
                                      // Not on a phone: a double tap on either
                                      // half of the picture skips there, and the
                                      // buttons crowded play in a band this small.
                                      if (!phone) seekBackwardButton(ref),
                                      PlaybackPlayButton(focusNode: _playPauseFocus),
                                      if (!phone) seekForwardButton(ref),
                                      if (hasPrevious || hasNext) nextVideoButton,
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            // The clock and full screen share a row above the
                            // bar's: full screen in the corner sat on the end
                            // of the bar, where a drag to the end landed on it.
                            Positioned(
                              left: 14 + padding.left,
                              right: 4 + padding.right,
                              bottom: _portraitBarReach + 4,
                              child: Row(
                                children: [
                                  RepaintBoundary(
                                    child: Consumer(builder: (context, ref, child) {
                                      // By the second: the clock shows no finer.
                                      ref.watch(mediaPlaybackProvider
                                          .select((value) => (value.position.inSeconds, value.duration.inSeconds)));
                                      final playback = ref.read(mediaPlaybackProvider);
                                      return Text(
                                        '${playback.position.readAbleDuration} / ${playback.duration.readAbleDuration}',
                                        style: theme.textTheme.labelLarge?.copyWith(color: Colors.white),
                                      );
                                    }),
                                  ),
                                  const Spacer(),
                                  // Full screen turns the phone on its side.
                                  PlayerIconButton(
                                    key: const Key('portrait-full-screen'),
                                    tooltip: context.localized.playerFullScreen,
                                    onPressed: () => _turnSideways(),
                                    icon: const Icon(IconsaxPlusLinear.maximize_4),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 56),
                      child: segmentSkip(mediaSegments, player),
                    ),
                  ),
                  // The progress line on the picture's edge while the
                  // controls are down; with them up it is the bar below.
                  if (!showOverlay)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _EdgeProgress(
                        expanded: false,
                        segments: mediaSegments,
                        onSeek: _jumpTo,
                      ),
                    ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: band.bottom,
              bottom: 0,
              // The wheel over the panel is the panel's, never the volume.
              child: KeepWheel(
                child: Theme(
                // The panel is a page of the app's, not controls on the
                // picture: in the light theme it is light, and what opens
                // from it (the pickers, more options) opens light with it.
                data: PlayerAppTheme.of(context),
                child: PlayerControlsTheme(
                  // The panel is not on the picture, so what opens from it
                  // frosts as anywhere else in the app: the player's no-blur
                  // rule is for panes over playing video. A sheet opened here
                  // covers the panel (the buttons, Related), and without the
                  // frost those read straight through it. It costs a blur
                  // per frame only while such a sheet is open.
                  child: LookPanelBlur(
                    blur: true,
                    child: PlayerControlPlace(
                    overMedia: false,
                    child: Builder(builder: (context) {
                      final theme = Theme.of(context);
                      return Material(
                        color: theme.colorScheme.surface,
                      child: Padding(
                        padding: EdgeInsets.only(left: padding.left, right: padding.right),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  PlayerTitleLink(
                                    onTap: _openPlayingPage(item),
                                    child: Text(title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleLarge
                                            ?.copyWith(fontWeight: FontWeight.bold, fontSize: 21)),
                                  ),
                                  Consumer(builder: (context, ref, child) {
                                    // What is left by the second: "ends at" moves no
                                    // finer than that.
                                    ref.watch(mediaPlaybackProvider
                                        .select((value) => (value.duration - value.position).inSeconds));
                                    final playback = ref.read(mediaPlaybackProvider);
                                    final endsAt = context.localized.endsAt(DateTime.now().add(Duration(
                                      milliseconds:
                                          (playback.duration.inMilliseconds - playback.position.inMilliseconds) ~/ speed,
                                    )));
                                    return Text(
                                      [?detail, endsAt].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                                    );
                                  }),
                                ],
                              ),
                            ),
                            // The playing choices: icon over value, an equal share of
                            // the width each - a long track name ran the row off the
                            // screen at its own width.
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                              // Onto two lines where a share would be too narrow
                              // for its words: a small phone, a large text size.
                              child: PlayerValueRow(
                                spacing: playerControlGap(context, 2),
                                children: [
                                  PlayerValueButton(
                                    key: _subtitlesKey,
                                    stacked: true,
                                    icon: const Icon(IconsaxPlusLinear.subtitle),
                                    label: context.localized.subtitles,
                                    value: subLanguage,
                                    onPressed: () => showSubSelection(context, anchorKey: _subtitlesKey),
                                  ),
                                  PlayerValueButton(
                                    key: _audioKey,
                                    stacked: true,
                                    icon: const Icon(IconsaxPlusLinear.audio_square),
                                    label: context.localized.audio(1),
                                    value: audioLanguage ?? '',
                                    onPressed: () => showAudioSelection(context, anchorKey: _audioKey),
                                  ),
                                  if (bitRateOptions?.isNotEmpty == true)
                                    PlayerValueButton(
                                      key: _qualityKey,
                                      stacked: true,
                                      icon: const Icon(IconsaxPlusLinear.speedometer),
                                      label: context.localized.qualityOptionsTitle,
                                      value: switch (bitRateOptions?.enabledFirst.keys.firstOrNull) {
                                        final Bitrate bitrate => qualityLabel(context, bitrate),
                                        null => null,
                                      },
                                      onPressed: () => openQualityOptions(context, anchorKey: _qualityKey),
                                    ),
                                  PlayerValueButton(
                                    key: _speedKey,
                                    stacked: true,
                                    icon: const Icon(IconsaxPlusLinear.timer_1),
                                    label: context.localized.playbackRate,
                                    value: speedLabel(speed),
                                    onPressed: () => showSpeedPicker(context, anchorKey: _speedKey),
                                  ),
                                  if (hasQueue)
                                    PlayerValueButton(
                                      stacked: true,
                                      icon: const PlayerGlyph.queue(),
                                      label: context.localized.queue,
                                      value: context.localized.queue,
                                      onPressed: () => showPlayerQueue(context, ref),
                                    ),
                                  PlayerValueButton(
                                    key: _moreKey,
                                    stacked: true,
                                    icon: const PlayerGlyph.more(),
                                    label: context.localized.options,
                                    value: context.localized.playerMore,
                                    onPressed: () =>
                                        showVideoPlayerOptions(context, anchorKey: _moreKey),
                                  ),
                                ],
                              ),
                            ),
                            Divider(height: 13, color: theme.colorScheme.onSurface.withValues(alpha: 0.08)),
                            // The show's episodes, part of the page - or what plays
                            // after it, or with nothing lined up, what is like it.
                            Expanded(
                              child: switch (portraitListFor(ref.watch(playBackModel))) {
                                PortraitList.episodes => const PlayerEpisodesInline(),
                                PortraitList.queue => const PlayerQueueInline(),
                                PortraitList.related => PlayerRelatedInline(
                                    // As "show details" in more options: the film
                                    // plays on in the floating window over its page.
                                    onOpen: (item) => item.openFromPlayer(context),
                                  ),
                              },
                            ),
                          ],
                        ),
                      ),
                      );
                    }),
                  ),
                  ),
                ),
              ),
              ),
            ),
            // The bar with the controls up, on the picture's bottom edge and
            // painted over the panel: inside the picture's box its knob and
            // the segment marks under the track were cut off at the edge.
            if (showOverlay)
              Positioned(
                key: const Key('portrait-progress-bar'),
                left: 0,
                right: 0,
                top: band.bottom - _portraitBarReach,
                height: _portraitBarHeight,
                child: RepaintBoundary(
                  child: Consumer(builder: (context, ref, child) {
                    ref.watch(mediaPlaybackProvider.select(_barFields));
                    final playback = ref.read(mediaPlaybackProvider);
                    return VideoProgressBar(
                      wasPlayingChanged: (value) => wasPlaying = value,
                      wasPlaying: wasPlaying,
                      duration: playback.duration,
                      position: playback.position,
                      buffer: playback.buffer,
                      buffering: ref.watch(playbackLoadingProvider),
                      timerReset: () => timer.reset(),
                      onPositionChanged: _jumpTo,
                    );
                  }),
                ),
              ),
          ],
        );
      });
    });
  }

  /// The skip-intro button, and the auto-skip that rides on it.
  Widget segmentSkip(MediaSegmentsModel? mediaSegments, MediaControlsWrapper player) {
    return Consumer(
      builder: (context, ref, child) {
        // The position only while a segment's button is on offer: the rest of
        // the time - most of a film - nothing here changes with it, and this
        // rebuilt with every tick. While it is, every tick still counts: the
        // auto-skip waits on the group's position in SyncPlay and tries again
        // as it moves.
        final position = ref.watch(mediaPlaybackProvider.select((value) {
          final segment = mediaSegments?.atPosition(value.position);
          if (segment == null) return null;
          if (segment.visibility(value.position, force: showOverlay) == SegmentVisibility.hidden) return null;
          return value.position;
        }));
        final skippedSegments =
            ref.watch(mediaPlaybackProvider.select((value) => value.skippedSegments));
        MediaSegment? segment = position == null ? null : mediaSegments?.atPosition(position);
        SegmentVisibility forceShow =
            segment?.visibility(position!, force: showOverlay) ?? SegmentVisibility.hidden;
        final segmentSkipType = ref.watch(
            videoPlayerSettingsProvider.select((value) => value.segmentSkipSettings[segment?.type]));

        final segmentId = segment?.skipId;
        final wasSkipped = segmentId != null && skippedSegments.contains(segmentId);

        final autoSkip = forceShow != SegmentVisibility.hidden &&
            (segmentSkipType == SegmentSkip.skip ||
                (segmentSkipType == SegmentSkip.skipOnce && !wasSkipped)) &&
            player.lastState?.buffering == false &&
            segment != null &&
            ref.read(videoPlayerProvider.notifier).canAutoSkipSegment(segment);

        if (autoSkip) {
          skipToSegmentEnd(segment, segmentId);
        }
        // On offer to the remote only at full strength: dimmed, once the
        // segment is well underway, it is no longer what OK is for.
        final offered = segment != null &&
            segmentSkipType != SegmentSkip.none &&
            forceShow == SegmentVisibility.visible &&
            !autoSkip;
        _offerSkip(offered);
        return ExcludeFocus(
          excluding: !offered,
          child: SkipSegmentButton(
            segment: segment,
            skipType: segmentSkipType,
            visibility: forceShow,
            focusNode: _skipFocus,
            pressedSkip: () => skipToSegmentEnd(segment, null),
          ),
        );
      },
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
        child: PlayerPlayButton(
          playing: false,
          size: 92,
          onPressed: () => ref.read(videoPlayerProvider.notifier).userPlay(),
        ),
      ),
    );
  }

  /// Under the title in the top bar: "S1 - E8 · Episode name" for an episode,
  /// the year for anything else, nothing when there is neither.
  String? _topSubtitle(BuildContext context, ItemBaseModel item) {
    if (item is EpisodeModel) return '${item.seasonEpisodeLabel(context.localized)} · ${item.name}';
    return item.overview.yearAired?.toString();
  }

  /// A press on the title: [item]'s page, the film going on in the small
  /// player. Nothing on a television, where leaving the player stops it, nor
  /// for a file on this device the library does not know.
  VoidCallback? _openPlayingPage(ItemBaseModel? item) {
    if (_onTelevision || item == null) return null;
    if (ref.read(playBackModel) case LocalPlaybackModel(libraryItemId: null)) return null;
    return () => item.openPlayingPage(context);
  }

  Widget topButtons(BuildContext context) {
    final currentItem = ref.watchEveryCopy(playBackModel, (value) => value?.item);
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
                alignment: Alignment.topCenter,
                child: DefaultTitleBar(),
              ),
              Padding(
                // Top inset matches the chrome buttons' offset on the
                // dashboard, so minimizing the player doesn't shift them.
                // A television's picture runs past the panel's edge, so its
                // chrome keeps to the title-safe area.
                padding: _onTelevision
                    ? const EdgeInsets.only(left: _tvSafeX, right: _tvSafeX, top: _tvSafeY)
                    : const EdgeInsets.only(left: 12, right: 12, top: 6),
                child: Row(
                  spacing: 16,
                  mainAxisSize: MainAxisSize.max,
                  // Aligned to the top rather than centred: the logo beside
                  // them is up to a quarter of the screen tall, and centring
                  // in that dragged every button down with it.
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!_onTelevision)
                      PlayerIconButton(
                        tooltip: context.localized.playerMinimize,
                        onPressed: () => minimizePlayer(context),
                        icon: const Icon(
                          IconsaxPlusLinear.arrow_down_1,
                          size: 24,
                        ),
                      ),
                    // What is playing, in words: the show's name, and under it
                    // the episode. (It was the show's logo, up to a quarter of
                    // the screen tall.)
                    Expanded(
                      child: currentItem == null
                          ? const SizedBox.shrink()
                          // As wide as its words: the rest of the bar is
                          // still the picture's.
                          : Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: PlayerTitleLink(
                                onTap: _openPlayingPage(currentItem),
                                child: _TopTitle(
                                  title: currentItem.title,
                                  subtitle: _topSubtitle(context, currentItem),
                                  // The buttons' own height: the words sit in
                                  // exactly the band the buttons beside them take.
                                  height: playerIconSide(context, 24),
                                ),
                              ),
                            ),
                    ),
                    // Open the SyncPlay group sheet (join/leave, state,
                    // playback-offset trim) without leaving the player.
                    // Bare, the row's own room between them; glass's
                    // capsules the gap every row of them has.
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: playerControlGap(context, 16),
                      children: [
                        const SyncPlayButton(),
                        // Hand over the minimize action: once connected, the
                        // player drops to the bottom bar (remote-control mode).
                        // Connected, the player stays open and turns into the cast
                        // remote. It used to leave: to the bar, which hid the cast
                        // screen, or on a television out of the player altogether,
                        // which stopped the cast it had just begun.
                        const CastButton(),
                        // Stop is up here for everything but a television, where
                        // leaving the player is stopping. (The bar below used to
                        // carry it for a mouse.)
                        if (!_onTelevision)
                          PlayerIconButton(
                            tooltip: context.localized.stop,
                            onPressed: () => closePlayer(),
                            icon: const Icon(LookCloseButton.glyph),
                          ),
                      ],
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

  /// The widths at which the bar below gains or sheds a button.
  static const _barSteps = [400.0, 470.0, 540.0, 640.0, 700.0, 720.0];

  Widget bottomButtons(BuildContext context) {
    final insets = MediaQuery.paddingOf(context).horizontal;
    // The bar changes at a few widths only - see [_barSteps] - so it hears of
    // the window's size only when it crosses one. Read as a width, every
    // button on it was built again on every step of a window resize.
    return MediaSizeSelect<(double, bool)>(
      select: (size) => (
        _barSteps.lastWhere((step) => size.width - insets >= step, orElse: () => 0),
        size.shortestSide < 600,
      ),
      builder: (context, room) => _bottomBar(room.$1, smallScreen: room.$2),
    );
  }

  /// The bar below, [width] the last of [_barSteps] the window is as wide as.
  Widget _bottomBar(double width, {required bool smallScreen}) {
    return Consumer(builder: (context, ref, child) {
      final bitRateOptions = ref.watch(playBackModel.select((value) => value?.bitRateOptions));
      // The language by name, as the pickers say it; the codec and channels
      // are in the audio picker.
      final cultures = ref.watch(culturesProvider);
      final subLanguage =
          trackLanguage(context, ref.watch(playBackModel.select((value) => value?.mediaStreams?.currentSubStream)), cultures);
      final audioStream = ref.watch(playBackModel.select((value) => value?.mediaStreams?.currentAudioStream));
      final String? audioLanguage = audioStream == null ? null : trackLanguage(context, audioStream, cultures);
      final speed = ref.watch(playbackRateProvider);
      final hasPlayer = ref.watch(videoPlayerProvider.select((value) => value.hasPlayer));
      final hasPrevious = ref.watch(playBackModel.select((value) => value?.previousVideo != null));
      final hasNext = ref.watch(playBackModel.select((value) => value?.nextVideo != null));
      final hasEpisodes = ref.watch(playBackModel.select(canBrowseEpisodes));
      final hasQueue = ref.watch(playBackModel.select(canShowPlayerQueue));

      final pointer = initInputDevice == InputDevice.pointer || AdaptiveLayout.of(context).isDesktop;
      // A phone on its side: no volume (its keys), and full screen is where it
      // already is - the button there turns it back upright instead.
      final handheld = (AdaptiveLayout.viewSizeOf(context) == ViewSize.phone && !AdaptiveLayout.of(context).isDesktop) ||
          (!pointer && !_onTelevision && smallScreen);
      final television = _onTelevision;

      // What the bar keeps as the player narrows, rarest first to go - the
      // order agreed in the redesign (chudder-lab/player-redesign/spec.md).
      // Play, more options, the bar and its times never go, and everything
      // that does is still in more options.
      // The playing choices on the left go by the room they really have -
      // see [_leftChoices] - not by the screen's width: by width, the labels
      // of a long language name ran the row past its half at 1000-1400 px,
      // where the clip hid speed while a remote could still land on it.
      final quality = bitRateOptions?.isNotEmpty == true && hasPlayer;
      final showArrows = (hasPrevious || hasNext) && width >= 720;
      final showEpisodes = hasEpisodes && width >= 640;
      final showQueue = hasQueue && width >= 640;
      final volumeFixed = ref.watch(volumeFixedProvider);
      final showVolume = !handheld && (pointer || television) && width >= 540 && !volumeFixed;
      final showFullScreen = pointer && !handheld && !television && width >= 470;
      final showSkips = width >= 400;
      final qualityValue = switch (bitRateOptions?.enabledFirst.keys.firstOrNull) {
        final Bitrate bitrate => qualityLabel(context, bitrate),
        null => null,
      };
      final speedValue = speedLabel(speed);

      // Which of the left's choices fit in [room], worked out apart from the
      // buttons: the room changes on every step of a window resize, and the
      // buttons are built again only when what fits does.
      ({bool subLabel, bool audioLabel, bool speed, bool quality}) leftFit(double room) => _leftChoices(
            context,
            room,
            subtitles: subLanguage,
            audio: audioLanguage,
            quality: !handheld && quality ? qualityValue ?? '' : null,
            speed: handheld ? null : speedValue,
          );

      List<Widget> left(({bool subLabel, bool audioLabel, bool speed, bool quality}) fit) {
        return [
          PlayerValueButton(
            key: _subtitlesKey,
            icon: const Icon(IconsaxPlusLinear.subtitle),
            label: context.localized.subtitles,
            value: fit.subLabel ? subLanguage : null,
            onPressed: () {
              resetTimer();
              showSubSelection(context, anchorKey: _subtitlesKey);
            },
          ),
          PlayerValueButton(
            key: _audioKey,
            icon: const Icon(IconsaxPlusLinear.audio_square),
            label: context.localized.audio(1),
            value: fit.audioLabel ? audioLanguage : null,
            onPressed: () {
              resetTimer();
              showAudioSelection(context, anchorKey: _audioKey);
            },
          ),
          if (fit.quality)
            PlayerValueButton(
              key: _qualityKey,
              icon: const Icon(IconsaxPlusLinear.speedometer),
              label: context.localized.qualityOptionsTitle,
              value: qualityValue,
              onPressed: () {
                resetTimer();
                openQualityOptions(context, anchorKey: _qualityKey);
              },
            ),
          if (fit.speed)
            PlayerValueButton(
              key: _speedKey,
              icon: const Icon(IconsaxPlusLinear.timer_1),
              label: context.localized.playbackRate,
              value: speedValue,
              onPressed: () {
                resetTimer();
                showSpeedPicker(context, anchorKey: _speedKey);
              },
            ),
        ];
      }

      // In one capsule in glass. The arrows come as a pair, the one there is
      // nothing for disabled, so play stays centred.
      final middle = <Widget>[
        PlayerControlGroup(children: [
          if (showArrows) previousButton,
          if (showSkips) seekBackwardButton(ref),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: ButtonLookData.of(context).look == ButtonLook.glass ? 0 : 4),
            child: PlaybackPlayButton(focusNode: _playPauseFocus),
          ),
          if (showSkips) seekForwardButton(ref),
          if (showArrows) nextVideoButton,
        ]),
      ];

      // The rest, on the right: by the room it really has as well as by the
      // width - the capsules glass draws round each button made the row run
      // out of its half in a narrow window, and a row that runs out clips
      // from its end, full screen first and then more options. More stays;
      // the queue, the episodes, the volume and full screen go into it, in
      // that order.
      final turnUpright = handheld && MediaQuery.orientationOf(context) == Orientation.landscape;
      // Which of the right's buttons fit in [room]; see [leftFit].
      ({bool fullScreen, bool volume, bool episodes, bool queue}) rightFit(double room) {
        final gap = playerControlGap(context);
        final side = PlayerValueButton.widthFor(context);
        var count = 1 + (turnUpright ? 1 : 0);
        bool take(bool wanted) {
          if (!wanted || (count + 1) * side + count * gap > room) return false;
          count++;
          return true;
        }

        return (
          fullScreen: take(showFullScreen),
          volume: take(showVolume),
          episodes: take(showEpisodes),
          queue: take(showQueue),
        );
      }

      List<Widget> right(({bool fullScreen, bool volume, bool episodes, bool queue}) fit) {
        final (fullScreen: fullScreenOn, volume: volumeOn, episodes: episodesOn, queue: queueOn) = fit;
        return [
          if (volumeOn)
            Focus(
              focusNode: _volumeFocus,
              // Somewhere a remote stops. Landing on it turns up and down into
              // volume - see [_steer] - and leaves left and right to carry you
              // off it again.
              canRequestFocus: television,
              child: ListenableBuilder(
                listenable: _volumeFocus,
                builder: (context, child) => FocusRing(
                  visible: television && _volumeFocus.hasFocus,
                  // The shape of the button it is round - a circle in glass and
                  // spotlight - not the rounded square the ring falls back to.
                  borderRadius: ButtonLookData.of(context).radiusFor(playerControlRole(context)),
                  // One stop, this node: the mute button and the slider inside
                  // could take the selection themselves, and the slider then kept
                  // every arrow for its own steps.
                  child: ExcludeFocus(
                    excluding: television,
                    // One button; hovering pops the slider out above it and
                    // scrolling over either turns it, as everywhere in the player.
                    child: VideoVolumeSlider(
                      forceOpen: television && _volumeFocus.hasFocus,
                      collapsed: true,
                      onChanged: () => resetTimer(),
                      onPanelVisible: (open) => _volumePanelOpen = open,
                    ),
                  ),
                ),
              ),
            ),
          if (episodesOn)
            PlayerIconButton(
              tooltip: context.localized.episode(2),
              onPressed: () {
                resetTimer();
                showPlayerEpisodes(context, ref);
              },
              icon: const PlayerGlyph.episodes(),
            ),
          if (queueOn)
            PlayerIconButton(
              tooltip: context.localized.queue,
              onPressed: () {
                resetTimer();
                showPlayerQueue(context, ref);
              },
              icon: const PlayerGlyph.queue(),
            ),
          // More options is the way back to everything the bar drops, so it is
          // never dropped itself.
          PlayerIconButton(
            key: _moreKey,
            tooltip: context.localized.options,
            onPressed: () => showVideoPlayerOptions(
              context,
              anchorKey: _moreKey,
              showVolume: (pointer || television) && !handheld && !volumeOn && !volumeFixed,
              shed: [
                if (!showArrows && hasPrevious)
                  (
                    icon: const Icon(IconsaxPlusLinear.previous, size: 20),
                    label: VideoHotKeys.prevVideo.label(context),
                    onTap: () => loadPreviousVideo(ref)?.call(),
                  ),
                if (!showArrows && hasNext)
                  (
                    icon: const Icon(IconsaxPlusLinear.next, size: 20),
                    label: VideoHotKeys.nextVideo.label(context),
                    onTap: () => loadNextVideo(ref)?.call(),
                  ),
                if (!showSkips) ...[
                  (
                    icon: const Icon(IconsaxPlusBroken.refresh, size: 20),
                    label: VideoHotKeys.seekBack.label(context),
                    onTap: () => seekBack(ref, seconds: _skipBack(ref)),
                  ),
                  (
                    icon: Transform.flip(flipX: true, child: const Icon(IconsaxPlusBroken.refresh, size: 20)),
                    label: VideoHotKeys.seekForward.label(context),
                    onTap: () => seekForward(ref, seconds: _skipForward(ref)),
                  ),
                ],
                if (!fullScreenOn && pointer && !handheld && !television)
                  (
                    icon: const Icon(IconsaxPlusLinear.maximize_4, size: 20),
                    label: VideoHotKeys.fullScreen.label(context),
                    onTap: () => fullScreenHelper.toggleFullScreen(ref.read),
                  ),
              ],
            ),
            icon: const PlayerGlyph.more(),
          ),
          if (fullScreenOn) const FullScreenButton(),
          // A phone turned on its side by the full screen button turns back.
          if (handheld && MediaQuery.orientationOf(context) == Orientation.landscape)
            PlayerIconButton(
              tooltip: context.localized.playerLeaveFullScreen,
              onPressed: () => _turnUpright(),
              icon: const Icon(IconsaxPlusLinear.screenmirroring),
            ),
        ];
      }

      return Container(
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
            _onTelevision
                ? const EdgeInsets.fromLTRB(_tvSafeX, 0, _tvSafeX, _tvSafeY)
                : EdgeInsets.symmetric(horizontal: width < 700 ? 12 : 40).copyWith(bottom: 10),
          ),
          // What the subtitles keep clear of: the controls themselves, not
          // the gradient and padding around them.
          child: Column(
            key: _bottomControlsKey,
            children: [
              // Its own layer: the clock and the bar repaint with every tick,
              // the buttons under them do not.
              _liveProgressBar(),
              const SizedBox(height: 2),
              // Three parts: the playing choices on the left, playback in the
              // middle, the rest on the right. Left and right each get half of
              // what the middle leaves, so the play button stays centred.
              Row(
                children: [
                  // Laid out to the half it is given: what does not fit is not
                  // built, so nothing clipped away is still a stop. Quality and
                  // speed are in more options' grid when they go.
                  Expanded(
                    child: LayoutSelect(
                      select: (constraints) => leftFit(constraints.maxWidth),
                      // Room round the clip for a grown focus mark: one fitted
                      // to the row cut the subtitles button's off at its edge.
                      builder: (context, fit) => FocusMarkClip(
                        child: Row(spacing: playerControlGap(context), children: left(fit)),
                      ),
                    ),
                  ),
                  Row(mainAxisSize: MainAxisSize.min, children: middle),
                  Expanded(
                    child: LayoutSelect(
                      select: (constraints) => rightFit(constraints.maxWidth),
                      builder: (context, fit) => FocusMarkClip(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          spacing: playerControlGap(context),
                          children: right(fit),
                        ),
                      ),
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

  /// What of the bar's left side fits in [room]: the subtitles and audio
  /// buttons always, their languages and then speed and quality as far as
  /// there is room - quality the first to go, as the redesign ordered it.
  ({bool subLabel, bool audioLabel, bool speed, bool quality}) _leftChoices(
    BuildContext context,
    double room, {
    required String? subtitles,
    required String? audio,
    required String? quality,
    required String? speed,
  }) {
    final gap = playerControlGap(context);
    double width(String? value) => PlayerValueButton.widthFor(context, value: value);
    var used = width(null) * 2 + gap;
    bool take(double extra) {
      if (used + extra > room) return false;
      used += extra;
      return true;
    }

    final subLabel = subtitles != null && take(width(subtitles) - width(null));
    final audioLabel = audio != null && take(width(audio) - width(null));
    final showSpeed = speed != null && take(gap + width(speed));
    final showQuality = quality != null && take(gap + width(quality));
    return (subLabel: subLabel, audioLabel: audioLabel, speed: showSpeed, quality: showQuality);
  }

  /// The bar and its times, kept up with the playback and with the remote's
  /// walk on it, without the controls round it being built along.
  Widget _liveProgressBar({bool showName = true}) {
    return RepaintBoundary(
      child: Consumer(
        builder: (context, ref, child) {
          ref.watch(mediaPlaybackProvider.select(_barFields));
          return ListenableBuilder(
            listenable: _scrubberChanges,
            builder: (context, child) => progressBar(ref.read(mediaPlaybackProvider), showName: showName),
          );
        },
      ),
    );
  }

  Widget progressBar(MediaPlaybackModel mediaPlayback, {bool showName = true}) {
    return Consumer(
      builder: (context, ref, child) {
        // Where the scrubber is being walked to, whichever way it is being
        // walked. A remote accumulates into [_scrubTarget]; the arrow keys
        // accumulate seconds through the seek indicator, which used to show
        // that total only in its own floating box while the bar and the clock
        // stayed put. Both now move the same way.
        final pendingSeek = ref.watch(pendingSeekSecondsProvider);
        final Duration previewPosition = _scrubTarget ??
            (pendingSeek == 0
                ? mediaPlayback.position
                : Duration(
                    milliseconds: (mediaPlayback.position.inMilliseconds + pendingSeek * 1000)
                        .clamp(0, mediaPlayback.duration.inMilliseconds),
                  ));
        final travelling = _scrubTarget != null || pendingSeek != 0;
        final endsAt = context.localized.endsAt(DateTime.now().add(Duration(
          milliseconds: (mediaPlayback.duration.inMilliseconds - mediaPlayback.position.inMilliseconds) ~/
              ref.read(playbackRateProvider),
        )));
        return Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // One line above the bar: where it is and when it ends on the left,
            // how it plays and how long it is on the right - see the player
            // redesign spec. The name is in the top bar, so not here. The
            // length, not what is left: that is the sum anyone can make, and
            // "ends at" already says when.
            LayoutBuilder(builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1050;
              final mid = constraints.maxWidth >= 860;
              final timeStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: travelling ? FontWeight.bold : FontWeight.w500,
                  );
              final quiet = Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  );
              return Row(
                children: [
                  Text(previewPosition.readAbleDuration, style: timeStyle),
                  // Takes all the room between the two ends, so the length stays
                  // at the bar's end: a Flexible beside a Spacer was handed half
                  // of it and left the length stranded partway along.
                  const SizedBox(width: 12),
                  Expanded(
                    child: mid
                        ? Text(endsAt, style: quiet, maxLines: 1, overflow: TextOverflow.ellipsis)
                        : const SizedBox.shrink(),
                  ),
                  // Built apart from the clock: they change with the item, not
                  // with every tick of the position.
                  if (wide) const _PlaybackTags(),
                  Text(mediaPlayback.duration.readAbleDuration,
                      style: timeStyle?.copyWith(fontWeight: FontWeight.w500)),
                ],
              );
            }),
            const SizedBox(height: 4),
            SizedBox(
              height: 33,
              child: Focus(
                focusNode: _scrubberFocus,
                // Only somewhere a remote stops; a pointer scrubs it directly.
                canRequestFocus: _steered,
                // A plain Focus draws nothing, and a bar with no ring round it
                // is the one control you cannot tell is selected. Leaving the
                // bar with a walk pending withdraws the walk: the proposal
                // was the bar's, and OK anywhere else means something else.
                onFocusChange: (focused) {
                  if (!focused) _cancelScrub();
                },
                child: FocusRing(
                  visible: _scrubberFocus.hasFocus,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    // The bar's own slider is a stop of its own on a pad, with
                    // steps of a twentieth; the walk above is the remote's way.
                    child: ExcludeFocus(
                      excluding: _steered,
                      child: VideoProgressBar(
                        wasPlayingChanged: (value) => wasPlaying = value,
                        wasPlaying: wasPlaying,
                        duration: mediaPlayback.duration,
                        // Where it is being walked to while a direction is held, and
                        // the real position otherwise.
                        position: previewPosition,
                        // The preview over the walk: the frame at the target,
                        // the clock, and how far from where the film still is.
                        scrubbing: _scrubTarget != null,
                        scrubDelta: _scrubTarget == null ? null : _scrubTarget! - mediaPlayback.position,
                        // Where the film still is, marked while the bar shows
                        // the walk instead: what Back goes back to.
                        origin: _scrubTarget == null ? null : mediaPlayback.position,
                        remote: _steered,
                        buffer: mediaPlayback.buffer,
                        buffering: ref.watch(playbackLoadingProvider),
                        timerReset: () => timer.reset(),
                        onPositionChanged: _jumpTo,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget get previousButton {
    return Consumer(
      builder: (context, ref, child) {
        final previousVideo = ref.watchEveryCopy(playBackModel, (value) => value?.previousVideo);
        return Tooltip(
          message: previousVideo?.detailedName(context.localized) ?? "",
          textAlign: TextAlign.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge,
          child: PlayerIconButton(
            onPressed: loadPreviousVideo(ref, video: previousVideo),
            iconSize: 30,
            icon: const Icon(
              IconsaxPlusLinear.previous,
            ),
          ),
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
        return Tooltip(
          message: nextVideo?.detailedName(context.localized) ?? "",
          textAlign: TextAlign.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.95),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge,
          child: PlayerIconButton(
            onPressed: loadNextVideo(ref, video: nextVideo),
            iconSize: 30,
            icon: const Icon(
              IconsaxPlusLinear.next,
            ),
          ),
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
    return PlayerIconButton(
      onPressed: () => seekBack(ref, seconds: backwardSpeed),
      tooltip: "-$backwardSpeed",
      // The box an IconButton gave the 32 px glyph inside.
      iconSize: 32,
      icon: Stack(
        alignment: Alignment.center,
        children: [
          const Icon(
            IconsaxPlusBroken.refresh,
            size: 32,
          ),
          Transform.translate(
            offset: const Offset(0, 1),
            child: Text(
              "-$backwardSpeed",
              style: _seekNumberStyle(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget seekForwardButton(WidgetRef ref) {
    final forwardSpeed = playerSkipSeconds(ref, forward: true);
    return PlayerIconButton(
      onPressed: () => seekForward(ref, seconds: forwardSpeed),
      tooltip: forwardSpeed.toString(),
      iconSize: 32,
      icon: Stack(
        alignment: Alignment.center,
        children: [
          Transform.flip(
            flipX: true,
            child: const Icon(
              IconsaxPlusBroken.refresh,
              size: 32,
            ),
          ),
          Transform.translate(
            offset: const Offset(0, 1),
            child: Text(
              forwardSpeed.toString(),
              style: _seekNumberStyle(context),
            ),
          ),
        ],
      ),
    );
  }

  int _skipBack(WidgetRef ref) => playerSkipSeconds(ref, forward: false);
  int _skipForward(WidgetRef ref) => playerSkipSeconds(ref, forward: true);

  void skipToSegmentEnd(MediaSegment? mediaSegment, String? segmentId) {
    final end = mediaSegment?.end;
    if (end != null) {
      resetTimer();
      ref.read(videoPlayerProvider.notifier).userSeek(end);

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

  void seekBack(WidgetRef ref, {int seconds = 15}) {
    _seek(ref, -seconds);
  }

  void seekForward(WidgetRef ref, {int seconds = 15}) {
    _seek(ref, seconds);
  }

  void _seek(WidgetRef ref, int seconds) {
    resetTimer();
    skipBy(ref, context, seconds);
  }

  void stepBack(WidgetRef ref) {
    _step(ref, -1);
  }

  void stepForward(WidgetRef ref) {
    _step(ref, 1);
  }

  void _step(WidgetRef ref, int frames) {
    resetTimer();
    ref.read(videoPlayerProvider.notifier).stepFrames(frames);
  }

  void seekBackWithIndicator() {
    _seekController.seekBack();
  }

  void seekForwardWithIndicator() {
    _seekController.seekForward();
  }

  /// The title-safe inset a television's chrome keeps from the panel's
  /// edges: overscan can crop the outer few percent of the picture.
  static const double _tvSafeX = 48;
  static const double _tvSafeY = 27;

  /// Whether the app is running on a television.
  ///
  /// A television has no small player. Minimising into a bar or a floating
  /// window is an answer to "I want to do something else with this screen" -
  /// which is a thing you do at a desk and not from a sofa. Judged on where
  /// the app runs rather than on what is being held, so a desktop keeps its
  /// minimise, its stop and its title-safe-free edges when an arrow key is
  /// used.
  bool get _onTelevision => AdaptiveLayout.televisionOf(context);

  /// Whether the controls are steered rather than pointed at: a television,
  /// or a pad (a remote, or a desktop's arrow keys) in hand right now. The
  /// scrubber and the volume are stops of their own then, walked with the
  /// arrows.
  bool get _steered => _onTelevision || AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;

  /// OK: the remote's centre, Enter, or a game pad's A.
  static bool _isOkKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.gameButtonA;

  /// Whether [event] is a press on a remote's pad.
  bool _isRemoteKey(KeyEvent event) =>
      (event is KeyDownEvent || event is KeyRepeatEvent) &&
      (event.logicalKey == LogicalKeyboardKey.arrowUp ||
          event.logicalKey == LogicalKeyboardKey.arrowDown ||
          event.logicalKey == LogicalKeyboardKey.arrowLeft ||
          event.logicalKey == LogicalKeyboardKey.arrowRight ||
          _isOkKey(event.logicalKey));

  /// What a remote press means, given where the controls and focus are.
  ///
  /// A press is only ever spent when it has something to do: seeking, waking
  /// the controls, or landing focus on them. Once focus is genuinely on a
  /// control the press belongs to traversal and this stands out of the way.
  KeyEventResult _handleRemoteKey(InputDevice input, KeyEvent event) {
    // Only a remote. At a keyboard the arrows are volume and seek, and taking
    // the first press to wake the controls would cost a volume step every time
    // they had timed out.
    if (input != InputDevice.dPad) return KeyEventResult.ignored;

    // The next-episode card owns the pad while it is up. Without this the very
    // first branch below spends every press waking the controls - which are
    // timed out by then, since that is when the card appears - and drags focus
    // off the card in the process, so its buttons can never be reached.
    if (ref.read(nextUpVisibleProvider)) return KeyEventResult.ignored;

    // Back while the scrubber is walked abandons the walk, and only that: the
    // player stays. Caught before the exit shortcut and the route can see it.
    if (_scrubTarget != null && _isBackKey(event)) {
      _cancelScrub();
      return KeyEventResult.handled;
    }
    // Back straight after a jump takes it back, as the toast says.
    if (event is KeyDownEvent && _isBackKey(event) && _undoJump()) return KeyEventResult.handled;

    // A digit on a remote that has them jumps to a tenth of the film.
    if (event is KeyDownEvent && digitOfKey(event.logicalKey) != null) {
      return _scrubToTenth(event, ref.read(mediaPlaybackProvider));
    }

    if (!_isRemoteKey(event)) return KeyEventResult.ignored;

    // Asked of the focus tree, not of the scope's memory:
    // [FocusScopeNode.focusedChild] stays set to whatever was last focused
    // inside it even while the scope is nowhere near the focus chain. Reading
    // that as "focus is here" was true almost always, so every press was spent
    // putting focus where it already was and none of them reached traversal.
    final primary = FocusManager.instance.primaryFocus;
    final onAControl = primary != null && _controlsScope.descendants.contains(primary);

    // With nothing on screen, left and right are seeking - which the seek
    // indicator has already done by now, from the raw keyboard. Spent here
    // only so they do not also wake the controls: up and down are what
    // bring those up, and from then on left and right walk them.
    if (!showOverlay &&
        (event.logicalKey == LogicalKeyboardKey.arrowLeft || event.logicalKey == LogicalKeyboardKey.arrowRight)) {
      return KeyEventResult.handled;
    }

    // OK before the arrows have put the selection on the controls: see
    // [_okUnsteered].
    if ((!showOverlay || !onAControl) && _isOkKey(event.logicalKey)) return _okUnsteered(event);

    // Up and down bring the controls.
    if (!showOverlay) {
      toggleOverlay(value: true);
      _focusControls();
      return KeyEventResult.handled;
    }

    if (!onAControl) {
      // Up, but nothing on them holds focus - so this press lands it.
      _focusControls();
      return KeyEventResult.handled;
    }

    // On a control that steers, the press is its own.
    final steered = _steer(event, ref.read(mediaPlaybackProvider));
    if (steered != KeyEventResult.ignored) return steered;

    // Otherwise it belongs to traversal. Hold the controls open while they are
    // being used.
    timer.reset();
    return KeyEventResult.ignored;
  }

  /// OK from a remote that has not been steered onto the controls, which is
  /// how a television's own players take the one button: a skip on screen is
  /// what it is for, and it skips at once; otherwise it plays or pauses at
  /// once. Never a press spent waking the controls or landing the selection
  /// on play/pause first - with the selection resting elsewhere that turned
  /// the skip button on screen into a press on play.
  ///
  /// A pause or play brings the controls up onto play/pause to show it, so
  /// the next OK toggles back. A skip leaves them down.
  KeyEventResult _okUnsteered(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    // The skip button holding the selection presses itself as OK comes up.
    if (_skipFocus.hasPrimaryFocus) return KeyEventResult.handled;
    // The same skip the remote's play/pause key presses, judged the same way:
    // the button on screen, dimmed or not.
    final segment = ref.read(videoPlayerProvider.notifier).skippableSegment(controlsUp: showOverlay);
    if (segment != null) {
      skipToSegmentEnd(segment, null);
      return KeyEventResult.handled;
    }
    _onKey(VideoHotKeys.playPause);
    toggleOverlay(value: true);
    _focusControls(onPlayPause: true);
    return KeyEventResult.handled;
  }

  /// Walks the scrubber, and commits once the pressing stops.
  KeyEventResult _scrub(bool forward, KeyEvent event, MediaPlaybackModel playback) {
    // Nothing to walk yet - the stream is still opening - and a walk over
    // nothing would put the preview at a share of zero.
    if (playback.duration <= Duration.zero) return KeyEventResult.handled;
    final from = _scrubTarget ?? playback.position;
    final step = _scrubRamp.step(
      forward: forward,
      repeat: event is KeyRepeatEvent,
      now: _scrubClock.elapsed,
      total: playback.duration,
    );
    _scrubTo(from + step, playback);
    return KeyEventResult.handled;
  }

  /// Parks the scrubber at [target], shown but not sought until OK.
  void _scrubTo(Duration target, MediaPlaybackModel playback) {
    _scrubWalk.value = Duration(
      milliseconds: target.inMilliseconds.clamp(0, playback.duration.inMilliseconds),
    );
    timer.reset();
  }

  /// Seeks to where the scrubber was walked to: OK was pressed on it.
  void _commitScrub() {
    _scrubRamp.reset();
    final target = _scrubTarget;
    if (!mounted || target == null) return;
    _jumpTo(target);
    _scrubWalk.value = null;
  }

  /// Abandons the walk: the bar and the preview snap back to where the film
  /// still is, and nothing is sought.
  void _cancelScrub() {
    _scrubRamp.reset();
    if (!mounted || _scrubTarget == null) return;
    _scrubWalk.value = null;
    timer.reset();
  }

  /// A digit is a tenth of the runtime: 0 is the start, 5 the middle, 9 near
  /// the end. Walked to like a hold - shown, and sought on OK - so a wrong
  /// digit can be corrected before it takes.
  KeyEventResult _scrubToTenth(KeyEvent event, MediaPlaybackModel playback) {
    final tenth = digitOfKey(event.logicalKey);
    if (tenth == null || playback.duration <= Duration.zero) return KeyEventResult.ignored;
    // Onto the scrubber, where OK is what seeks. With the controls out of the
    // tree a moment ago it is not there yet to be asked: a frame later. Asked
    // at once, the request fell through, the selection stayed on the picture
    // and OK went to play/pause - the jump was never made.
    final wasHidden = !showOverlay;
    if (wasHidden) toggleOverlay(value: true);
    void focusScrubber() {
      if (!_scrubberFocus.hasFocus && _scrubberFocus.canRequestFocus && _scrubberFocus.context != null) {
        _scrubberFocus.requestFocus();
      }
    }

    focusScrubber();
    if (!_scrubberFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrubTarget != null) focusScrubber();
      });
    }
    _scrubRamp.reset();
    _scrubTo(playback.duration * tenth ~/ 10, playback);
    return KeyEventResult.handled;
  }

  static bool _isBackKey(KeyEvent event) => event is KeyDownEvent && isBackKey(event.logicalKey);

  /// The control that currently has focus takes one axis for itself.
  ///
  /// The scrubber steers with left and right, the volume with up and down, and
  /// in both cases the other axis is left alone so it can still carry you off
  /// the control. Nothing else on the row wants an axis, so nothing else is
  /// asked about.
  KeyEventResult _steer(KeyEvent event, MediaPlaybackModel playback) {
    final key = event.logicalKey;

    if (_scrubberFocus.hasFocus) {
      if (key == LogicalKeyboardKey.arrowRight) return _scrub(true, event, playback);
      if (key == LogicalKeyboardKey.arrowLeft) return _scrub(false, event, playback);
      // OK on a walked scrubber is what seeks.
      if (_isOkKey(key) && event is KeyDownEvent && _scrubTarget != null) {
        _commitScrub();
        return KeyEventResult.handled;
      }
    }

    if (_volumeFocus.hasFocus) {
      if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
        ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(key == LogicalKeyboardKey.arrowUp ? 5 : -5);
        timer.reset();
        return KeyEventResult.handled;
      }
      // The mute button under the ring is out of the pad's reach - see the
      // ExcludeFocus round it - so OK on the control is what presses it.
      if (_isOkKey(key) && event is KeyDownEvent) {
        _onKey(VideoHotKeys.mute);
        timer.reset();
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  /// Whether the player is the topmost route, rather than sitting under a
  /// dialog. Focus must never be moved onto the player while it is covered.
  bool get _routeIsCurrent => mounted && (ModalRoute.of(context)?.isCurrent ?? true);

  /// Puts focus on a control once the controls are on screen.
  /// With [onPlayPause], on play/pause whatever had focus before.
  void _focusControls({bool onPlayPause = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !showOverlay || !_routeIsCurrent || KeyGuard.holdingFocus) return;

      if (onPlayPause && _playPauseFocus.canRequestFocus && _playPauseFocus.context != null) {
        _rememberedFocusSpot = null;
        _playPauseFocus.requestFocus();
        return;
      }

      // A skip on offer is what the remote came for: the controls open onto
      // it. Where the selection was before stays remembered for next time.
      if (_skipOnOffer) {
        _skipFocus.requestFocus();
        return;
      }

      // Back where you were if that is still possible; play/pause the first
      // time, since that is the control anybody is looking for; and only
      // failing both, whatever traversal finds first.
      final remembered = _controlsScope.focusedChild;
      if (remembered != null && remembered.canRequestFocus) {
        remembered.requestFocus();
        return;
      }
      // The controls leave the tree once faded out (see [FadeAndDrop]), and
      // their focus nodes with them: what was focused is found again by where
      // it stood.
      final spot = _rememberedFocusSpot;
      _rememberedFocusSpot = null;
      if (spot != null) {
        final there = _controlsScope.traversalDescendants
            .where((node) => node.canRequestFocus && node.context != null && node.rect.contains(spot))
            .firstOrNull;
        if (there != null) {
          there.requestFocus();
          return;
        }
      }
      if (_playPauseFocus.canRequestFocus && _playPauseFocus.context != null) {
        _playPauseFocus.requestFocus();
        return;
      }
      _controlsScope.nextFocus();
    });
  }

  /// Where the control that last had focus stood, kept while the controls are
  /// out of the tree so a remote comes back to it.
  Offset? _rememberedFocusSpot;

  void _rememberControlFocus() {
    final node = _controlsScope.focusedChild;
    // The skip button outlives the controls and is offered first anyway: the
    // place to come back to is the control before it.
    if (node == _skipFocus) return;
    _rememberedFocusSpot = node != null && node.context != null ? node.rect.center : null;
  }

  /// Whether a skip button is on offer to the remote: on screen at full
  /// strength, among the controls' stops.
  bool get _skipOnOffer =>
      _skipOffered &&
      _skipFocus.context != null &&
      _skipFocus.canRequestFocus &&
      _controlsScope.descendants.contains(_skipFocus);

  /// Called by [segmentSkip] as it builds, with whether a skip button is on
  /// offer. The selection follows once the frame is laid.
  void _offerSkip(bool offered) {
    final changed = offered != _skipOffered;
    _skipOffered = offered;
    if (changed) WidgetsBinding.instance.addPostFrameCallback((_) => _settleSkipFocus());
  }

  /// Puts the remote's selection where the skip button asks for it.
  ///
  /// With the controls down, a skip on offer is where the selection rests -
  /// marked, so OK is seen to press it. A skip going away with the selection
  /// on it hands it back: to the controls if they are up, else to the player.
  /// A selection somewhere on the controls is never taken.
  void _settleSkipFocus() {
    if (!mounted || _input != InputDevice.dPad || !_routeIsCurrent || KeyGuard.holdingFocus) return;
    // The next-episode card owns the pad while it is up.
    if (ref.read(nextUpVisibleProvider)) return;
    final primary = FocusManager.instance.primaryFocus;
    if (_skipOnOffer) {
      final resting = primary == null || primary == _playerFocus || primary == _controlsScope;
      if (!showOverlay && resting) _skipFocus.requestFocus();
      return;
    }
    if (!_skipFocus.hasFocus && primary != _controlsScope) return;
    if (showOverlay) {
      _focusControls();
    } else if (_playerFocus.canRequestFocus) {
      _playerFocus.requestFocus();
    }
  }

  void toggleOverlay({bool? value}) {
    // The volume panel floats in the app's overlay, above the chrome, so the
    // pointer moving onto it reads to this widget as the pointer leaving the
    // player entirely. Hiding on that took the panel down with it, which put
    // the pointer back over the video, which brought everything back — the
    // flicker. Hold instead, the way any other control holds while hovered.
    // Not on a television, where the panel is open only because the remote
    // rests on the volume: held there, the controls never went. They go, the
    // focus goes back to the player, and the panel with it.
    if (value == false && _volumePanelOpen && !(_steered && _volumeFocus.hasFocus)) {
      resetTimer();
      return;
    }
    // Nor while the item is still opening: with the controls gone nothing
    // said it was loading. They go once it plays, or the error replaces them.
    if (showOverlay && value != true && ref.read(mediaPlaybackProvider).awaitingFirstFrame) {
      resetTimer();
      return;
    }
    if (showOverlay == (value ?? !showOverlay)) return;
    setState(() => showOverlay = (value ?? !showOverlay));

    // Said out loud: the seek indicator listens to the raw keyboard, which runs
    // before focus is consulted, so it has to stand aside while these are being
    // navigated. See [playerControlsVisibleProvider].
    Future.microtask(() {
      if (mounted) _controlsVisible.state = showOverlay;
    });

    // Not out of a panel laid over the picture: the subtitle timing keeps the
    // keys while it is open, controls or no controls.
    if (!showOverlay && _routeIsCurrent && !KeyGuard.holdingFocus) {
      _playerFocus.requestFocus();
      // Onto a skip button still on offer once the controls are gone.
      WidgetsBinding.instance.addPostFrameCallback((_) => _settleSkipFocus());
    }
    resetTimer();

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

  /// Back, Escape and the exit shortcut. A desk keeps the film going in a
  /// small player - also when it was steered with the arrow keys, which made
  /// Esc stop the film. A television has nowhere to put one - the remote
  /// cannot reach the floating window or the bar, so a film minimized from
  /// the sofa could not be paused or stopped again - so leaving the player
  /// there stops the film outright.
  void leavePlayer(BuildContext context) {
    if (AdaptiveLayout.televisionOf(context)) {
      closePlayer();
    } else {
      minimizePlayer(context);
    }
  }

  /// The pull springing back up after a release that fell short. One for
  /// the player's life: a controller per release was never stopped, so a new
  /// drag had two writers and the spring's end turned the page underneath
  /// unpainted in the middle of it.
  AnimationController? _pullSpring;
  double _springFrom = 0;

  void _pullStart() {
    // Caught mid-spring, the drag carries on from where the player is.
    final springing = _pullSpring?.isAnimating ?? false;
    _pullSpring?.stop();
    VideoPlayerRoute.of(context)?.seeThrough(true);
    if (!springing) ref.read(portraitPullProvider.notifier).state = 0;
  }

  void _pullUpdate(DragUpdateDetails details) {
    final pull = ref.read(portraitPullProvider.notifier);
    pull.state = (pull.state + (details.primaryDelta ?? 0)).clamp(0.0, double.infinity);
  }

  void _pullEnd(DragEndDetails? details) {
    final pull = ref.read(portraitPullProvider);
    final flung = (details?.primaryVelocity ?? 0) > 700;
    if (pull > 0 && (pull >= portraitPullToMinimize || flung)) {
      minimizePlayer(context);
      return;
    }
    // Not far enough: back up, and the page underneath goes unpainted again.
    _springBack(pull);
  }

  void _springBack(double from) {
    if (from <= 0) {
      ref.read(portraitPullProvider.notifier).state = 0;
      VideoPlayerRoute.of(context)?.seeThrough(false);
      return;
    }
    _springFrom = from;
    final spring = _pullSpring ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
      ..addListener(_onPullSpring)
      ..addStatusListener(_onPullSpringStatus);
    spring.forward(from: 0);
  }

  void _onPullSpring() {
    if (!mounted) return;
    final progress = Curves.easeOutCubic.transform(_pullSpring!.value);
    ref.read(portraitPullProvider.notifier).state = _springFrom * (1 - progress);
  }

  /// Only a spring that ran its course is the end of the pull: one stopped by
  /// a new drag leaves the page underneath painted for it.
  void _onPullSpringStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    ref.read(portraitPullProvider.notifier).state = 0;
    VideoPlayerRoute.of(context)?.seeThrough(false);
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

  /// Full screen on a phone held upright: on its side, the picture growing out
  /// of its band as the screen turns (see [FlyingVideo.band]).
  Future<void> _turnSideways() async {
    setState(() => _forcedSideways = true);
    await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  }

  /// Back upright. The orientations the settings allow come back a moment
  /// later, once the screen has turned, so turning the phone works again.
  Future<void> _turnUpright() async {
    setState(() => _forcedSideways = false);
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (mounted && !_forcedSideways) _restoreOrientations();
  }

  void _restoreOrientations() {
    final allowed = ref.read(videoPlayerSettingsProvider).allowedOrientations;
    SystemChrome.setPreferredOrientations(allowed?.isNotEmpty == true ? allowed!.toList() : DeviceOrientation.values);
  }

  Future<void> closePlayer() async {
    clearOverlaySettings();
    // Mark the route as closed immediately so that a SyncPlay
    // _startPlayback call arriving during the pop animation knows
    // it must push a new route.
    ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
    // Fire-and-forget the stop. The wrapper's stop() chain reports the
    // session to the server (POST /Sessions/Playing/Stopped, ~2s) and
    // we don't want the user staring at a black player with live
    // controls during that time. Awaiting it would also reach `ref`
    // after the widget is disposed by the route pop, throwing.
    ref.read(videoPlayerProvider).stop();
    if (ref.read(isSyncPlayActiveProvider)) {
      // In SyncPlay we previously only paused, which left the floating
      // mini-player visible and let a server-broadcast Unpause resume
      // local playback in the background. Null out the playback model
      // so the mini-player disappears; the user can re-attach via the
      // SyncPlay sheet's "Resume Playback" button.
      ref.read(playBackModel.notifier).update((_) => null);
    }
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

  /// The wheel anywhere on the player is the volume, unless something under
  /// the pointer scrolls (a side panel's list, a menu) or has a wheel of its
  /// own (the volume button): those register for the same event first, being
  /// deeper, and the resolver gives it to them. It used to be skipped whenever
  /// the controls were up, and moving the mouse to scroll brings them up, so
  /// the wheel never reached the volume.
  void setVolume(PointerEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (resolved) {
      if (!mounted || resolved is! PointerScrollEvent) return;
      ref.read(videoPlayerSettingsProvider.notifier).steppedVolume(resolved.scrollDelta.dy > 0 ? -5 : 5);
    });
  }

  void _activateSpeedBoost() {
    if (_speedBoostActive) return;

    final settings = ref.read(videoPlayerSettingsProvider);
    if (!settings.enableSpeedBoost || !ref.read(videoPlayerProvider).playbackRateSupported) return;

    _originalSpeed = ref.read(playbackRateProvider);
    _speedBoostActive = true;
    ref.read(videoPlayerProvider).setSpeed(settings.speedBoostRate);
    ref.read(playbackRateProvider.notifier).state = settings.speedBoostRate;
  }

  void _deactivateSpeedBoost() {
    if (!_speedBoostActive) return;

    _speedBoostActive = false;
    if (_originalSpeed != null) {
      // Through the container, not `ref`: this also runs from [dispose].
      _container.read(videoPlayerProvider).setSpeed(_originalSpeed!);
      _container.read(playbackRateProvider.notifier).state = _originalSpeed!;
      _originalSpeed = null;
    }
  }

  // --- Keyboard Speed Boost Handler (Desktop) ---

  /// Whether the Space being pressed is play/pause, which held speeds the
  /// film up. Settled as it goes down, so that its release always ends it.
  bool _spaceHolds = false;

  KeyEventResult _handleSpacebarEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      return KeyEventResult.handled;
    } else if (event is KeyRepeatEvent) {
      final isPlaying = ref.read(mediaPlaybackProvider.select((value) => value.playing));
      if (isPlaying) {
        _activateSpeedBoost();
      }
      return KeyEventResult.handled;
    } else if (event is KeyUpEvent) {
      if (_speedBoostActive) {
        _deactivateSpeedBoost();
      } else {
        ref.read(videoPlayerProvider.notifier).userPlayOrPause();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // --- Touch Gesture Handlers (Mobile) ---

  void _handleDoubleTapDown(TapDownDetails details) {
    final doubleTapSeekEnabled = ref.read(videoPlayerSettingsProvider.select((value) => value.enableDoubleTapSeek));
    if (doubleTapSeekEnabled) {
      _doubleTapPosition = details.globalPosition;
    }
  }

  void _handleDoubleTapSeek() {
    final doubleTapSeekEnabled = ref.read(videoPlayerSettingsProvider.select((value) => value.enableDoubleTapSeek));
    if (!doubleTapSeekEnabled) return;

    final screenWidth = MediaQuery.sizeOf(context).width;
    final tapX = _doubleTapPosition?.dx ?? screenWidth / 2;
    final zoneThird = screenWidth / 3;

    if (tapX < zoneThird) {
      seekBackWithIndicator();
    } else if (tapX > zoneThird * 2) {
      seekForwardWithIndicator();
    } else {
      ref.read(videoPlayerProvider.notifier).userPlayOrPause();
    }
    _doubleTapPosition = null;
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    final settings = ref.read(videoPlayerSettingsProvider);
    final isPlaying = ref.read(mediaPlaybackProvider.select((value) => value.playing));
    if (settings.enableSpeedBoost && isPlaying) {
      _activateSpeedBoost();
    }
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    _deactivateSpeedBoost();
  }

  Future<void> _handleVerticalDragStart(DragStartDetails details) async {
    final settings = ref.read(videoPlayerSettingsProvider);
    if (!settings.enableEdgeGestures) return;

    final size = MediaQuery.sizeOf(context);
    final y = details.localPosition.dy;
    // Safety margin of 10% top/bottom to avoid accidental system gestures (notification tray, home bar)
    if (y < size.height * 0.1 || y > size.height * 0.9) {
      _vDragSide = null;
      return;
    }

    // Volume on either side: the other side was the screen's brightness,
    // which the player no longer sets - the phone's own does that.
    _vDragSide = 'volume';
    _vDragStartValue = ref.read(videoPlayerSettingsProvider.notifier).usesSystemVolume
        ? (await VolumeController.instance.getVolume())
        : settings.volume / 100;
    _vDragLastValue = _vDragStartValue;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_vDragSide == null || _vDragStartValue == null) return;

    final screenHeight = MediaQuery.sizeOf(context).height;
    // Slide up to increase, down to decrease.
    // details.delta.dy is positive when sliding down.
    final delta = -details.primaryDelta! / (screenHeight * 0.7); // 70% of screen height for full range
    final newValue = (_vDragLastValue! + delta).clamp(0.0, 1.0);

    if (newValue == _vDragLastValue) return;
    _vDragLastValue = newValue;

    ref.read(videoPlayerSettingsProvider.notifier).setVolume(newValue * 100);
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    _vDragSide = null;
    _vDragStartValue = null;
    _vDragLastValue = null;
  }

  Timer? _clickToggle;

  /// A click on the video toggles playback - on the way down, so a click
  /// that turns into a drag still counts. On a Mac trackpad the fingers
  /// landing for a two-finger swipe can register as a tap-to-click first,
  /// which paused or resumed the film on every swipe back. There the toggle
  /// waits a moment and stands down if a trackpad gesture has begun.
  void _clickPlayPause() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) {
      ref.read(videoPlayerProvider.notifier).userPlayOrPause();
      return;
    }
    _clickToggle?.cancel();
    _clickToggle = Timer(const Duration(milliseconds: 120), () {
      _clickToggle = null;
      if (!mounted) return;
      if (TrackpadNavigation.gestureBeganWithin(const Duration(milliseconds: 500))) return;
      ref.read(videoPlayerProvider.notifier).userPlayOrPause();
    });
  }

  void _toggleSubtitles() {
    final toggle = toggleSubtitles(ref.read, lastOn: _lastSelectedSubtitleIndex);
    if (toggle == null) return;
    _lastSelectedSubtitleIndex = toggle.lastOn;
    if (!toggle.ask) return;
    // Multiple subtitles and no last selection -> Show selection dialog
    showSubSelection(context).then((_) {
      if (!mounted) return;
      final selectedIndex = pickedSubtitleIndex(ref.read(playBackModel), ref.read(trackSwitchProvider));
      if (selectedIndex != -1) {
        _lastSelectedSubtitleIndex = selectedIndex;
      }
    });
  }


  bool _onKey(VideoHotKeys value) {
    final mediaSegments = ref.read(playBackModel.select((value) => value?.mediaSegments));
    final position = ref.read(mediaPlaybackProvider).position;
    final playing = ref.read(mediaPlaybackProvider.select((value) => value.playing));

    MediaSegment? segment = mediaSegments?.atPosition(position);

    switch (value) {
      case VideoHotKeys.playPause:
        if (_speedBoostActive) {
          return false;
        }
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
        final next = loadNextVideo(ref);
        Logger('Playback').info('next key: ${next == null ? 'refused - nothing follows, or buffering' : 'stepping'}');
        next?.call();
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
      case VideoHotKeys.toggleSubtitles:
        _toggleSubtitles();
        return true;
      case VideoHotKeys.subtitlesEarlier:
        ref.read(subtitleTimingProvider.notifier).nudge(-1);
        return true;
      case VideoHotKeys.subtitlesLater:
        ref.read(subtitleTimingProvider.notifier).nudge(1);
        return true;
      case VideoHotKeys.seekForwardInstant:
        seekForward(ref, seconds: _skipForward(ref));
        return true;
      case VideoHotKeys.seekBackInstant:
        seekBack(ref, seconds: _skipBack(ref));
        return true;
      case VideoHotKeys.stepForward:
        playing ? ref.read(videoPlayerProvider.notifier).userPlayOrPause() : stepForward(ref);
        return true;
      case VideoHotKeys.stepBack:
        playing ? ref.read(videoPlayerProvider.notifier).userPlayOrPause() : stepBack(ref);
        return true;
      default:
        return false;
    }
  }
}

/// The upright player's bar: how tall its box is, and how far of it stands
/// above the picture's bottom edge. The knob, grown while dragged, stays on
/// the picture: below the edge it was cut off, and over a light panel its
/// light half could not be seen. The segment marks along the box's foot sit
/// on the edge.
const double _portraitBarHeight = 33;
const double _portraitBarReach = 31;

/// The progress line along the bottom edge of the picture on a phone held
/// upright: what has played, what has loaded, and the skip segments in their
/// colours. With the controls up it is thicker, carries the knob and can be
/// tapped or dragged to seek; with them down it is a thin line that does not
/// take the picture's touches.
class _EdgeProgress extends ConsumerStatefulWidget {
  const _EdgeProgress({required this.expanded, required this.segments, required this.onSeek});

  final bool expanded;
  final MediaSegmentsModel? segments;
  final ValueChanged<Duration> onSeek;

  @override
  ConsumerState<_EdgeProgress> createState() => _EdgeProgressState();
}

class _EdgeProgressState extends ConsumerState<_EdgeProgress> {
  /// Where a drag is, as a fraction; the line follows the finger and seeks on
  /// release.
  double? _drag;

  @override
  Widget build(BuildContext context) {
    ref.watch(mediaPlaybackProvider.select(_barFields));
    final playback = ref.read(mediaPlaybackProvider);
    final colors = Theme.of(context).colorScheme;
    final total = playback.duration.inMilliseconds;
    double fraction(Duration at) => total <= 0 ? 0 : (at.inMilliseconds / total).clamp(0.0, 1.0);
    final played = _drag ?? fraction(playback.position);
    final thickness = widget.expanded ? 4.0 : 2.0;

    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      double at(Offset local) => (local.dx / width).clamp(0.0, 1.0);
      void seekTo(double value) => widget.onSeek(Duration(milliseconds: (value * total).round()));

      final line = SizedBox(
        height: widget.expanded ? 22 : thickness,
        // Repainted with every tick: on a layer of its own, not the picture's.
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _EdgeProgressPainter(
              played: played,
              buffered: fraction(playback.buffer),
              segments: [
                for (final segment in widget.segments?.segments ?? const <MediaSegment>[])
                  (fraction(segment.start), fraction(segment.end), segment.type.color),
              ],
              thickness: thickness,
              knob: widget.expanded,
              track: Colors.white.withValues(alpha: 0.28),
              bufferColour: colors.primary.withValues(alpha: 0.45),
              playedColour: colors.primary,
            ),
          ),
        ),
      );
      if (!widget.expanded) return IgnorePointer(child: line);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) => seekTo(at(details.localPosition)),
        onHorizontalDragStart: (details) => setState(() => _drag = at(details.localPosition)),
        onHorizontalDragUpdate: (details) => setState(() => _drag = at(details.localPosition)),
        onHorizontalDragEnd: (_) {
          final value = _drag;
          setState(() => _drag = null);
          if (value != null) seekTo(value);
        },
        onHorizontalDragCancel: () => setState(() => _drag = null),
        child: line,
      );
    });
  }
}

class _EdgeProgressPainter extends CustomPainter {
  _EdgeProgressPainter({
    required this.played,
    required this.buffered,
    required this.segments,
    required this.thickness,
    required this.knob,
    required this.track,
    required this.bufferColour,
    required this.playedColour,
  });

  final double played;
  final double buffered;
  final List<(double, double, Color)> segments;
  final double thickness;
  final bool knob;
  final Color track;
  final Color bufferColour;
  final Color playedColour;

  @override
  void paint(Canvas canvas, Size size) {
    final top = size.height - thickness;
    Rect span(double from, double to) => Rect.fromLTRB(size.width * from, top, size.width * to, size.height);
    canvas.drawRect(span(0, 1), Paint()..color = track);
    canvas.drawRect(span(0, buffered), Paint()..color = bufferColour);
    canvas.drawRect(span(0, played), Paint()..color = playedColour);
    for (final (from, to, colour) in segments) {
      canvas.drawRect(span(from, to), Paint()..color = colour);
    }
    if (knob) {
      canvas.drawCircle(Offset(size.width * played, top + thickness / 2), 7, Paint()..color = playedColour);
    }
  }

  @override
  bool shouldRepaint(_EdgeProgressPainter old) =>
      old.played != played ||
      old.buffered != buffered ||
      old.thickness != thickness ||
      old.knob != knob ||
      old.segments.length != segments.length;
}

/// The number on a skip button: the theme's small body size, its colour left
/// to the button, which a lit spotlight button turns dark.
TextStyle _seekNumberStyle(BuildContext context) {
  final small = Theme.of(context).textTheme.bodySmall;
  return TextStyle(
    fontSize: small?.fontSize,
    height: small?.height,
    letterSpacing: small?.letterSpacing,
    fontWeight: small?.fontWeight ?? FontWeight.w400,
  );
}

/// What a progress bar shows: a change to anything else in the playback
/// (playing, the skipped segments, the state) leaves it be. Whether it shows
/// the loading line is playbackLoadingProvider's, watched beside it.
(Duration, Duration, Duration) _barFields(MediaPlaybackModel value) => (value.position, value.duration, value.buffer);

/// The tags over the bar's end: how it plays (pressed, it opens the playback
/// information) and what the file is. A small tag on the picture, the look's
/// chip; the media one is drawn the same and is not pressed.
class _PlaybackTags extends ConsumerWidget {
  const _PlaybackTags();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playbackModel = ref.watch(playBackModel);
    if (playbackModel == null) return const SizedBox.shrink();
    final streams = playbackModel.playingStreams;
    final classic = ButtonLookData.of(context).look == ButtonLook.classic;
    final label = Theme.of(context).textTheme.labelMedium;
    Widget tag(Widget child, {VoidCallback? onTap}) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: LookButton(
            role: LookRole.chip,
            overMedia: true,
            onTap: onTap,
            height: null,
            radius: classic ? BorderRadius.circular(6) : null,
            fill: classic ? Theme.of(context).colorScheme.surfaceContainerHigh.withValues(alpha: 0.9) : null,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: label?.fontSize,
                height: label?.height,
                letterSpacing: label?.letterSpacing,
                fontWeight: label?.fontWeight,
              ),
              child: child,
            ),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        tag(
          Text(playbackModel.labelWhileCasting(context, ref.watch(videoPlayerProvider).castTranscoding) ?? ""),
          onTap: () => showVideoPlaybackInformation(context),
        ),
        if (streams != null && MediaInfoTag.textOf(streams) != null) tag(MediaInfoTag(streams: streams)),
        const SizedBox(width: 6),
      ],
    );
  }
}

/// The player's title and what is under it, in the top row: exactly as tall
/// as the buttons beside it, the title's top on their top edge and the line
/// under it on their bottom edge. With the text's own line spacing round it,
/// the pair sat lower than the buttons and ran past them.
class _TopTitle extends StatelessWidget {
  const _TopTitle({required this.title, required this.subtitle, required this.height});

  final String title;
  final String? subtitle;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Lines exactly the font's size (height 1), so the pair is 22 + 14 and
    // the band's spacing puts the one on its top edge and the other on its
    // bottom one.
    final titleText = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold, fontSize: 22, height: 1),
    );
    final under = subtitle;
    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: under == null ? MainAxisAlignment.center : MainAxisAlignment.spaceBetween,
        children: [
          titleText,
          if (under != null)
            Text(
              under,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1),
            ),
        ],
      ),
    );
  }
}
