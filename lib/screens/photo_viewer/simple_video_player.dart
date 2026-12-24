import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/settings/photo_view_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/player_states.dart';

class SimpleVideoPlayer extends ConsumerStatefulWidget {
  final PhotoModel video;
  final bool showOverlay;
  final VoidCallback onTapped;

  /// Makes the clip's player; a stand-in in the tests.
  @visibleForTesting
  final BasePlayer Function()? createPlayer;
  const SimpleVideoPlayer({
    required this.video,
    required this.showOverlay,
    required this.onTapped,
    this.createPlayer,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SimpleVideoPlayerState();
}

class _SimpleVideoPlayerState extends ConsumerState<SimpleVideoPlayer> with WindowListener, WidgetsBindingObserver {
  // Made in initState, not lazily: dispose reaches for it, and a lazy
  // initialiser that reads `ref` resolving there throws mid-unmount.
  late final BasePlayer player;
  late String videoUrl = "";

  bool playing = false;

  /// One key for as long as the clip is open: with a new one on each build
  /// the picture was taken down and put up again for every frame's position.
  final _pictureKey = UniqueKey();

  /// Whether the player had a picture to show when this was last built. It
  /// has none until it is set up.
  bool _hasPicture = false;

  List<StreamSubscription> subscriptions = [];

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (AdaptiveLayout.isDesktop(context)) return;
    switch (state) {
      case AppLifecycleState.resumed:
        if (playing) player.play();
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        if (playing) player.pause();
        break;
      default:
        break;
    }
  }

  @override
  void initState() {
    super.initState();
    // mpv whatever the film player is: the native one plays only full
    // screen, and a clip in the photo viewer sits inside the page.
    player = widget.createPlayer?.call() ?? LibMPV();
    windowManager.addListener(this);
    WidgetsBinding.instance.addObserver(this);
    playing = player.lastState.playing;
    WidgetsBinding.instance.addPostFrameCallback((value) async {
      await Future.delayed(const Duration(milliseconds: 500));
      if (mounted) _init();
    });
  }

  @override
  void onWindowMinimize() {
    if (playing) player.pause();
    super.onWindowMinimize();
  }

  void _init() async {
    final Map<String, String?> directOptions = {
      'Static': 'true',
      'mediaSourceId': widget.video.id,
      ...authQueryParameters(ref.read(userProvider)?.credentials.token),
    };

    player.init(ref.read(videoPlayerSettingsProvider));

    final baseUrl = ref.read(serverUrlProvider) ?? '';
    videoUrl = buildServerUriFromBase(
          baseUrl,
          pathSegments: ['Videos', widget.video.id, 'stream'],
          queryParameters: directOptions,
        )?.toString() ??
        '';

    subscriptions.add(player.stateStream.listen((event) {
      playing = event.playing;
      // Where the clip is concerns its controls, not the picture.
      if (!_hasPicture) setState(() {});
    }));
    await player.loadVideo(videoUrl, !ref.read(photoViewSettingsProvider).autoPlay);
    if (!mounted) return;
    if (!_hasPicture) setState(() {});
    await player.setVolume(ref.read(photoViewSettingsProvider).mute ? 0 : 100);
    if (!mounted) return;
    await player.loop(ref.read(photoViewSettingsProvider).repeat);
  }

  @override
  void dispose() {
    unawaited(player.dispose());
    for (final s in subscriptions) {
      s.cancel();
    }
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      photoViewSettingsProvider.select((value) => value.repeat),
      (previous, next) => player.loop(next),
    );
    ref.listen(
      photoViewSettingsProvider.select((value) => value.mute),
      (previous, next) => player.setVolume(next ? 0 : 100),
    );
    final picture = player.videoWidget(_pictureKey, BoxFit.contain);
    _hasPicture = picture != null;
    return GestureDetector(
      onTap: widget.onTapped,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: FladderImage(
              image: widget.video.thumbnail?.primary,
              disableBlur: true,
              fit: BoxFit.contain,
            ),
          ),
          //Fixes small overlay problems with thumbnail
          Transform.scale(
            scaleY: 1.004,
            child: picture,
          ),
          IgnorePointer(
            ignoring: !widget.showOverlay,
            child: AnimatedOpacity(
              opacity: widget.showOverlay ? 1 : 0,
              duration: const Duration(milliseconds: 250),
              child: _ClipControls(player: player, visible: widget.showOverlay),
            ),
          ),
        ],
      ),
    );
  }
}

/// The clip's slider, times and play button, following [player] on their own
/// so that the picture under them is left alone.
class _ClipControls extends StatefulWidget {
  const _ClipControls({required this.player, required this.visible});

  final BasePlayer player;

  /// Faded out, they stand still.
  final bool visible;

  @override
  State<_ClipControls> createState() => _ClipControlsState();
}

class _ClipControlsState extends State<_ClipControls> {
  /// How far the clip plays on before the slider follows. The player tells
  /// its position for every frame.
  static const _step = Duration(milliseconds: 200);

  BasePlayer get player => widget.player;

  late final StreamSubscription<PlayerState> _states;
  bool playing = false;
  bool wasPlaying = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;

  @override
  void initState() {
    super.initState();
    _take(player.lastState);
    _states = player.stateStream.listen(_onState);
  }

  @override
  void didUpdateWidget(_ClipControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) _take(player.lastState);
  }

  @override
  void dispose() {
    _states.cancel();
    super.dispose();
  }

  void _onState(PlayerState state) {
    final moved = widget.visible && (state.position - position).abs() >= _step;
    if (!moved && state.playing == playing && state.duration == duration) return;
    setState(() => _take(state));
  }

  void _take(PlayerState state) {
    playing = state.playing;
    position = state.position;
    duration = state.duration;
  }

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold);
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12)
              .add(EdgeInsets.only(bottom: 80 + MediaQuery.paddingOf(context).bottom)),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          height: 40,
                          child: FladderSlider(
                            min: 0.0,
                            max: duration.inMilliseconds.toDouble(),
                            value: position.inMilliseconds.toDouble().clamp(
                                  0,
                                  duration.inMilliseconds.toDouble(),
                                ),
                            onChangeEnd: (e) async {
                              await player.seek(Duration(milliseconds: e ~/ 1));
                              if (wasPlaying) {
                                player.play();
                              }
                            },
                            onChangeStart: (value) {
                              wasPlaying = player.lastState.playing;
                              player.pause();
                            },
                            onChanged: (e) {
                              setState(() => position = Duration(milliseconds: e ~/ 1));
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Row(
                            children: [
                              Text(position.readAbleDuration, style: textStyle),
                              const Spacer(),
                              Text((duration - position).readAbleDuration, style: textStyle),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  LookIconButton(
                    tooltip: context.localized.playPause,
                    onTap: () async {
                      await player.playOrPause();
                      if (!context.mounted || AdaptiveLayout.isDesktop(context)) return;
                      if (player.lastState.playing) {
                        WakelockPlus.enable();
                      } else {
                        WakelockPlus.disable();
                      }
                    },
                    icon: Icon(
                      playing ? IconsaxPlusBold.pause_circle : IconsaxPlusBold.play_circle,
                    ),
                  )
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
