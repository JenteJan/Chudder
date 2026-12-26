import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/localization_helper.dart';

/// The player's way back from a run of jumps.
final seekUndoProvider = Provider<SeekUndo>((ref) {
  final undo = SeekUndo(
    position: () => ref.read(mediaPlaybackProvider).position,
    seekTo: (target) => ref.read(videoPlayerProvider.notifier).userSeek(target),
    scrubTo: (target) => ref.read(videoPlayerProvider.notifier).userSeek(target, scrub: true),
    itemId: () => ref.read(playBackModel)?.item.id,
  );
  ref.onDispose(undo.clear);
  return undo;
});

/// Skips [seconds] on, or back when negative, at once: a skip button, a double
/// tap, a key.
///
/// Pressed again and again, the skips are a run of seeks that the player
/// paces: each step counts from where the run is heading, not from the
/// keyframe the picture shows on the way. A skip never offers an undo of its
/// own, but one inside a run of jumps carries the run on.
void skipBy(WidgetRef ref, BuildContext context, int seconds) {
  final playback = ref.read(mediaPlaybackProvider);
  final from = ref.read(videoPlayerProvider).scrubTarget ?? playback.position;
  final target = (from.inSeconds + seconds).clamp(0, playback.duration.inSeconds);
  ref.read(seekUndoProvider).seek(Duration(seconds: target), context: context, opensUndo: false, scrub: true);
}

/// One undo for a run of seeks, rather than one for each.
///
/// Every long jump used to bring its own toast with its own Undo: scrubbing
/// about to find a scene stacked them down the screen, and each one only went
/// back one step. Now the first jump remembers where the film was, and any
/// seek after it inside [window] - each one starting the window again - only
/// moves the same toast on to the new place. Undo returns to where the run
/// began, in one go.
class SeekUndo {
  SeekUndo({required this.position, required this.seekTo, this.scrubTo, required this.itemId});

  /// Where the film is now.
  final Duration Function() position;

  /// Seeks the film, as the person asking for it.
  final void Function(Duration target) seekTo;

  /// Seeks the film as one of a quick run of seeks (the skip buttons), which
  /// the player paces; [seekTo] where not given.
  final void Function(Duration target)? scrubTo;

  /// The item playing, so a way back is never offered into another film.
  final String? Function() itemId;

  /// How long after the last seek the way back stays open.
  static const window = Duration(seconds: 10);

  /// How far a seek has to go to be a jump. A skip of ten or thirty seconds
  /// is its own undo - the opposite skip - and a toast for it was noise.
  static const jumpDistance = Duration(seconds: 30);

  Duration? _origin;
  String? _originItem;
  Timer? _window;
  FladderSnackHandle? _toast;

  /// Where Undo would go, while it can.
  Duration? get origin => _origin;

  /// Seeks to [target], and keeps the way back to where this run of seeks
  /// began. Only a jump of [jumpDistance] or more - a click on the bar, a
  /// walked scrubber, a chapter - starts a run; with [opensUndo] off (the
  /// skip buttons, a double tap) a seek only carries an open run on.
  ///
  /// [context] is for the toast: its words, and whether a remote is in hand,
  /// where Back is the way back rather than a button nobody can reach.
  ///
  /// [scrub]: one of a quick run of seeks (see [scrubTo]).
  void seek(Duration target, {BuildContext? context, bool opensUndo = true, bool scrub = false}) {
    final from = position();
    (scrub ? scrubTo ?? seekTo : seekTo)(target);
    _record(from: from, to: target, context: context, opensUndo: opensUndo);
  }

  void _record({required Duration from, required Duration to, BuildContext? context, required bool opensUndo}) {
    // A run that was left in another film is over.
    if (_origin != null && _originItem != itemId()) clear();
    if (_origin == null) {
      if (!opensUndo || (to - from).abs() < jumpDistance) return;
      _origin = from;
      _originItem = itemId();
    }
    _window?.cancel();
    _window = Timer(window, clear);
    _showToast(to, context);
  }

  void _showToast(Duration target, BuildContext? context) {
    final origin = _origin;
    if (origin == null || context == null || !context.mounted) return;
    final localized = context.localized;
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final message = remote
        ? localized.playerJumpedToBack(target.readAbleDuration, origin.readAbleDuration)
        : localized.playerJumpedTo(target.readAbleDuration);
    final toast = _toast;
    // The toast already up says the new place; a swiped-away one comes back.
    if (toast != null && toast.isOpen) {
      toast.message = message;
      return;
    }
    _toast = FladderSnack.showLive(
      message,
      context: context,
      actionLabel: remote ? null : localized.playerJumpUndo,
      onActionPressed: remote ? null : undo,
    );
  }

  /// Back to where the run of seeks began. Whether there was one to undo.
  bool undo() {
    final to = _origin;
    final sameItem = _originItem == itemId();
    clear();
    if (to == null || !sameItem) return false;
    seekTo(to);
    return true;
  }

  /// Forgets the run and takes its toast down.
  void clear() {
    _window?.cancel();
    _window = null;
    _origin = null;
    _originItem = null;
    final toast = _toast;
    _toast = null;
    if (toast != null && toast.isOpen) toast.close();
  }
}
