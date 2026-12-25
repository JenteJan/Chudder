import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';

/// Whether playback is waiting - not playing, and not paused by choice -
/// whatever it waits for. The one rule every play button and progress line
/// goes by (see PlaybackPlayButton), so no surface has a check of its own.
///
/// At once while an item opens ([MediaPlaybackModel.awaitingFirstFrame]) -
/// a first play, the next episode, a reload for another track, quality or
/// the recovery's next step - or while what plays next is set up
/// ([MediaPlaybackModel.preparing]). A stall while playing - buffering mid
/// film, after a seek, a reconnect - only once it has lasted
/// [PlaybackLoading.stallHoldOff], so a blip does not flash a spinner. Never
/// over an error - nor over an item opened and held paused, by a pause while
/// it opened or by a group that is not playing: it waits for a play, not to
/// load ([PlaybackLoading.heldAfter]).
final playbackLoadingProvider = NotifierProvider<PlaybackLoading, bool>(PlaybackLoading.new);

/// What [playbackLoadingProvider] reads of the playback: nothing that ticks.
typedef _LoadingFacts = ({bool opening, bool preparing, bool buffering, bool playing, bool known, bool error});

_LoadingFacts _factsOf(MediaPlaybackModel value) => (
  opening: value.awaitingFirstFrame,
  preparing: value.preparing,
  buffering: value.buffering,
  playing: value.playing,
  known: value.duration > Duration.zero,
  error: value.errorPlaying,
);

/// Lets what somebody is waiting for go first: a playback starting has the
/// connection to itself, for half a minute at most. For what is fetched in
/// the background; [wanted] says whether anybody still is after it.
Future<void> afterPlaybackStart(
  Ref ref, {
  required bool Function() wanted,
  Future<void> Function(Duration time) pause = Future<void>.delayed,
}) async {
  const step = Duration(milliseconds: 500);
  for (var waited = Duration.zero; waited < const Duration(seconds: 30); waited += step) {
    if (!wanted() || !ref.read(playbackLoadingProvider)) return;
    await pause(step);
  }
}

class PlaybackLoading extends Notifier<bool> {
  /// How long a stall while playing lasts before it shows.
  @visibleForTesting
  static Duration stallHoldOff = const Duration(milliseconds: 300);

  /// How long an item opening stands ready and paused before it is taken to
  /// be held there, rather than between its open and its play.
  @visibleForTesting
  static Duration heldAfter = const Duration(seconds: 1);

  Timer? _stallTimer;
  Timer? _heldTimer;

  /// The item opening is ready, and paused.
  bool _held = false;

  /// A stall has outlasted [stallHoldOff] and goes on.
  bool _stallShown = false;

  late _LoadingFacts _facts;

  @override
  bool build() {
    ref.onDispose(() {
      _stallTimer?.cancel();
      _heldTimer?.cancel();
    });
    ref.listen(mediaPlaybackProvider.select(_factsOf), (_, next) => _apply(next));
    _stallTimer?.cancel();
    _stallTimer = null;
    _stallShown = false;
    _heldTimer?.cancel();
    _heldTimer = null;
    _held = false;
    _facts = _factsOf(ref.read(mediaPlaybackProvider));
    _watchStall();
    _watchHeld();
    return _rule();
  }

  void _apply(_LoadingFacts facts) {
    _facts = facts;
    _watchStall();
    _watchHeld();
    state = _rule();
  }

  bool get _readyAndPaused => _facts.opening && !_facts.playing && !_facts.buffering && _facts.known;

  void _watchHeld() {
    if (!_readyAndPaused) {
      _heldTimer?.cancel();
      _heldTimer = null;
      _held = false;
    } else if (!_held && _heldTimer == null) {
      _heldTimer = Timer(heldAfter, () {
        _heldTimer = null;
        if (!_readyAndPaused) return;
        _held = true;
        state = _rule();
      });
    }
  }

  bool get _stalling => !_facts.error && _facts.buffering && _facts.playing;

  void _watchStall() {
    if (!_stalling) {
      _stallTimer?.cancel();
      _stallTimer = null;
      _stallShown = false;
    } else if (!_stallShown && _stallTimer == null) {
      _stallTimer = Timer(stallHoldOff, () {
        _stallTimer = null;
        if (!_stalling) return;
        _stallShown = true;
        state = _rule();
      });
    }
  }

  bool _rule() => !_facts.error && ((_facts.opening && !_held) || _facts.preparing || _stallShown);
}
