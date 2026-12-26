import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/player_controls_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/player_shortcuts.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/seek_undo_provider.dart';
import 'package:chudder/util/input_handler.dart';
import 'package:chudder/util/localization_helper.dart';

/// Controller to trigger the seek indicator from outside (e.g., double-tap).
/// The parent widget creates this controller and passes it to [VideoPlayerSeekIndicator],
/// then calls [seekBack] or [seekForward] to trigger the indicator.
class SeekIndicatorController {
  VoidCallback? _seekBack;
  VoidCallback? _seekForward;

  void seekBack() => _seekBack?.call();
  void seekForward() => _seekForward?.call();
}

class VideoPlayerSeekIndicator extends ConsumerStatefulWidget {
  final SeekIndicatorController? controller;

  const VideoPlayerSeekIndicator({this.controller, super.key});
  @override
  ConsumerState<ConsumerStatefulWidget> createState() => VideoPlayerSeekIndicatorState();
}

class VideoPlayerSeekIndicatorState extends ConsumerState<VideoPlayerSeekIndicator> {
  RestartableTimer? timer;

  bool visible = false;
  int seekPosition = 0;

  /// Whether this run's skips went as they came, so nothing is left to send.
  bool _sent = false;

  // Resolved here rather than in [dispose]: by the time dispose runs the
  // element is already unmounted, and `ref` throws - from inside Flutter's
  // own unmount, which then never finishes. What is left is a tree that
  // cannot build a single frame until the app is restarted.
  late final StateController<int> _pendingSeek;

  @override
  void initState() {
    super.initState();
    _pendingSeek = ref.read(pendingSeekSecondsProvider.notifier);
    widget.controller?._seekBack = seekBack;
    widget.controller?._seekForward = seekForward;
  }

  void onSeekEnd() {
    // The timer can outlive the indicator (the controls rebuilt under it).
    if (!mounted) return;
    setState(() {
      visible = false;
    });
    timer?.cancel();
    timer = null;
    ref.read(pendingSeekSecondsProvider.notifier).state = 0;
    if (_sent || seekPosition == 0) return;
    final mediaPlayback = ref.read(mediaPlaybackProvider);
    final newPosition = (mediaPlayback.position.inSeconds + seekPosition).clamp(0, mediaPlayback.duration.inSeconds);
    // Through SyncPlay, like every other seek a person makes: straight to the
    // player, it moved this device alone and the group pulled it back. A
    // skip opens no undo, but carries on a run of jumps that has one open.
    ref.read(seekUndoProvider).seek(Duration(seconds: newPosition), context: context, opensUndo: false);
  }

  void onSeekStart(int value) {
    if (timer == null) {
      timer = RestartableTimer(const Duration(milliseconds: 500), () => onSeekEnd());
      // Waiting for a next tap cost every double tap half a second before the
      // film moved. Only a cast device or a group still gets the total.
      _sent = ref.read(videoPlayerProvider).pacesScrubs;
      setState(() {
        seekPosition = 0;
      });
    } else {
      timer?.reset();
    }
    setState(() {
      visible = true;
      seekPosition += value;
    });
    if (_sent) {
      skipBy(ref, context, value);
    } else {
      ref.read(pendingSeekSecondsProvider.notifier).state = seekPosition;
    }
  }

  @override
  void dispose() {
    // The controls outlive this widget; a total left behind would leave the
    // scrubber parked somewhere the player never went.
    final pending = _pendingSeek;
    Future.microtask(() {
      if (pending.mounted) pending.state = 0;
    });
    timer?.cancel();
    timer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isForward = seekPosition > 0;
    final displayValue = seekPosition.abs();

    // Seeking by arrow belongs to a player with nothing on top of it. This
    // handler listens to the raw keyboard, which runs before focus is
    // consulted at all - so with the controls up and a remote moving between
    // them, it took the presses meant for navigating and seeked instead.
    // Also while the next-episode card is up: its buttons are navigated with
    // the same arrows this would otherwise turn into a seek.
    final standAside = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad &&
        (ref.watch(playerControlsVisibleProvider) || ref.watch(nextUpVisibleProvider));

    return InputHandler<VideoHotKeys>(
      autoFocus: false,
      listenRawKeyboard: true,
      keyMap: ref
          .watch(videoPlayerSettingsProvider.select((value) => value.currentShortcuts))
          .withoutPlainArrows(when: standAside),
      keyMapResult: (result) => _onKey(result),
      child: IgnorePointer(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 500),
          opacity: (visible && seekPosition != 0) ? 1 : 0,
          child: Center(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    Icon(
                      isForward ? IconsaxPlusLinear.forward : IconsaxPlusLinear.backward,
                      color: Colors.white,
                    ),
                    Text(
                      "$displayValue ${context.localized.seconds(displayValue)}",
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: Colors.white,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void seekBack() {
    final seconds = -ref.read(userProvider
        .select((value) => (value?.userSettings?.skipBackDuration ?? UserSettings().skipBackDuration).inSeconds));
    onSeekStart(seconds);
  }

  void seekForward() {
    final seconds = ref.read(userProvider
        .select((value) => (value?.userSettings?.skipForwardDuration ?? UserSettings().skipForwardDuration).inSeconds));
    onSeekStart(seconds);
  }

  bool _onKey(VideoHotKeys value) {
    switch (value) {
      case VideoHotKeys.seekForward:
        seekForward();
        return true;
      case VideoHotKeys.seekBack:
        seekBack();
        return true;
      default:
        return false;
    }
  }
}
