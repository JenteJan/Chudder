import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/sleep_timer_ui.dart';

final _log = Logger('SleepTimer');

/// The lengths the sleep timer offers, in minutes.
const sleepTimerMinutes = [15, 30, 45, 60];

/// How long the sound takes to fade away before playback pauses.
const sleepTimerFade = Duration(seconds: 10);

/// When the sleep timer stops playback: at a time, or when what plays now
/// ends.
class SleepTimerState {
  const SleepTimerState.at(DateTime this.endsAt) : endOfItemId = null;
  const SleepTimerState.endOfItem(String this.endOfItemId) : endsAt = null;

  final DateTime? endsAt;

  /// The item that plays to its end, and no further.
  final String? endOfItemId;

  bool get atEndOfItem => endOfItemId != null;

  /// How long is left, for a timer set to a time.
  Duration? get left {
    final endsAt = this.endsAt;
    if (endsAt == null) return null;
    final left = endsAt.difference(clock.now());
    return left.isNegative ? Duration.zero : left;
  }
}

/// The player's sleep timer: after a while, or at the end of what plays, the
/// sound fades away and playback pauses. In a group this player leaves the
/// group first, so the others carry on; while casting the device is paused
/// without the fade, at the same moment.
class SleepTimerNotifier extends Notifier<SleepTimerState?> {
  Timer? _timer;
  ProviderSubscription<MediaPlaybackModel>? _positionWatch;
  ProviderSubscription<String?>? _itemWatch;
  bool _ending = false;

  /// Bumped whenever the timer is turned off or set again: a fade under way
  /// sees it changed and stops, the volume back and playback going on.
  int _generation = 0;

  @override
  SleepTimerState? build() {
    ref.onDispose(_clear);
    return null;
  }

  /// Playback stops in [minutes].
  void setMinutes(int minutes) {
    _clear();
    final length = Duration(minutes: minutes);
    state = SleepTimerState.at(clock.now().add(length));
    _timer = Timer(length - sleepTimerFade, () => unawaited(end()));
    // The timer belongs to this playback: closing the player turns it off,
    // so it never stops something started later.
    _itemWatch = ref.listen(playBackModel.select((model) => model?.item.id), (_, id) {
      if (id == null) cancel();
    });
    _log.info('set for $minutes minutes');
  }

  /// Playback stops when what plays now ends, rather than going on to the
  /// next item. Nothing when nothing plays.
  void setEndOfItem() {
    final itemId = ref.read(playBackModel)?.item.id;
    if (itemId == null) return;
    _clear();
    state = SleepTimerState.endOfItem(itemId);
    _positionWatch = ref.listen(mediaPlaybackProvider, (_, playback) => _nearTheEnd(playback));
    _itemWatch = ref.listen(playBackModel.select((model) => model?.item.id), (_, id) {
      if (id == null) {
        cancel();
      } else if (id != itemId) {
        // Gone on by itself before the end was seen - music without a gap.
        unawaited(end(fade: false));
      }
    });
    _log.info('set for the end of $itemId');
  }

  void cancel() {
    if (state == null) return;
    _clear();
    state = null;
    _log.info('off');
  }

  /// Whether playback ends here rather than going on to the next item by
  /// itself: a timer set to the end of the item ends it now, and one already
  /// fading away is not to be played over.
  bool endsHere() {
    if (_ending) return true;
    if (state?.atEndOfItem != true) return false;
    unawaited(end());
    return true;
  }

  /// The end of what plays is in reach: the fade starts, to be done at the end.
  void _nearTheEnd(MediaPlaybackModel playback) {
    if (!playback.playing || playback.duration <= Duration.zero) return;
    if (playback.duration - playback.position <= sleepTimerFade) unawaited(end());
  }

  /// Fades the sound away and pauses. Out of a group first, so that only
  /// this player stops.
  Future<void> end({bool fade = true}) async {
    if (_ending) return;
    _ending = true;
    _clear();
    final generation = _generation;
    bool calledOff() => !ref.mounted || _generation != generation;
    final atEndOfItem = state?.atEndOfItem ?? false;
    _log.info('ending playback');
    var fades = false;
    try {
      if (ref.read(syncPlayProvider).isActive) {
        await ref.read(syncPlayProvider.notifier).leaveGroup();
      }
      final player = ref.read(videoPlayerProvider);
      if (calledOff()) return;
      final waits = fade && ref.read(mediaPlaybackProvider).playing;
      fades = waits && !player.isCasting;
      if (waits && player.isCasting) {
        // Just before the end of an item: a device with a queue of its own
        // goes on to the next one there.
        await Future<void>.delayed(sleepTimerFade - (atEndOfItem ? const Duration(seconds: 2) : Duration.zero));
      } else if (fades) {
        const steps = 40;
        for (var step = 1; step <= steps; step++) {
          await Future<void>.delayed(sleepTimerFade ~/ steps);
          if (calledOff()) return;
          await player.setOutputFade(1 - step / steps);
        }
      }
      if (calledOff()) return;
      await player.pause();
    } finally {
      _ending = false;
      // Called off half way, the sound comes back and playback goes on.
      if (fades && ref.mounted) await ref.read(videoPlayerProvider).setOutputFade(1);
      if (ref.mounted && _generation == generation) state = null;
    }
  }

  void _clear() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _positionWatch?.close();
    _positionWatch = null;
    _itemWatch?.close();
    _itemWatch = null;
  }
}

final sleepTimerProvider = NotifierProvider<SleepTimerNotifier, SleepTimerState?>(SleepTimerNotifier.new);

/// How long with nothing pressed before "Are you still watching?" is asked,
/// however few episodes played by themselves.
const stillWatchingIdle = Duration(hours: 2, minutes: 30);

/// How long the question waits for an answer before playback stops.
const stillWatchingAnswerTime = Duration(seconds: 60);

/// When somebody last pressed something, and how many items have gone on by
/// themselves since: what "Are you still watching?" goes by. A key, a press
/// or click, a scroll, a media key - anything but a mouse moved over the app.
class ViewerPresence {
  ViewerPresence() : lastInput = clock.now();

  DateTime lastInput;
  int autoplayed = 0;

  void noteInput() {
    lastInput = clock.now();
    autoplayed = 0;
  }

  /// Whether to ask before the next item goes on by itself.
  bool askBeforeNext(int episodes) => autoplayed >= episodes || clock.now().difference(lastInput) >= stillWatchingIdle;

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent) noteInput();
    return false;
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent || event is PointerScrollEvent) noteInput();
  }

  void _listen() {
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  void _stop() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
  }
}

final viewerPresenceProvider = Provider<ViewerPresence>((ref) {
  final presence = ViewerPresence().._listen();
  ref.onDispose(presence._stop);
  return presence;
});

/// Asks "Are you still watching?"; true to go on. No answer in time is no.
final stillWatchingAskProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    final context = ref.read(routerProvider)?.navigatorKey.currentContext;
    // Nowhere to ask: nobody is there to answer either.
    if (context == null || !context.mounted) return false;
    return await showStillWatchingDialog(context) ?? false;
  },
);

/// The one gate every item that would go on to the next by itself passes:
/// the next-up countdown, a group's end of the file, and the end of an item
/// on a cast device.
class AutoAdvanceGate {
  AutoAdvanceGate(this.ref);

  final Ref ref;

  /// Whether playback goes on by itself. Not when the sleep timer ends it
  /// here, nor when "Are you still watching?" is due and nobody answers -
  /// then playback stops, out of a group first so the others carry on.
  Future<bool> mayGoOn() async {
    if (ref.read(sleepTimerProvider.notifier).endsHere()) return false;
    final presence = ref.read(viewerPresenceProvider);
    final settings = ref.read(videoPlayerSettingsProvider);
    final audio = ref.read(playBackModel)?.isAudioPlayback ?? false;
    // Android's own player has a screen on top of the app's: the question
    // would wait under it, unseen, and stop the film. Its keys do not count
    // as input here either. So the setting is not offered for it.
    final unseen = ref.read(videoPlayerProvider).isNativePlayerActive;
    if (!settings.stillWatchingPrompt || audio || unseen || !presence.askBeforeNext(settings.stillWatchingEpisodes)) {
      presence.autoplayed++;
      return true;
    }
    _log.info('asking whether anybody is still watching');
    final stillThere = await ref.read(stillWatchingAskProvider)();
    if (!ref.mounted) return false;
    if (stillThere) {
      presence.noteInput();
      return true;
    }
    _log.info('no answer: stopping');
    if (ref.read(syncPlayProvider).isActive) await ref.read(syncPlayProvider.notifier).leaveGroup();
    await ref.read(videoPlayerProvider).stop();
    return false;
  }

  /// Goes on to the next item by itself, past the gate: the small players'
  /// own end-of-item step.
  Future<void> nextByItself() async {
    if (await mayGoOn()) await ref.read(videoPlayerProvider).loadNextVideo();
  }
}

final autoAdvanceGateProvider = Provider<AutoAdvanceGate>(AutoAdvanceGate.new);
