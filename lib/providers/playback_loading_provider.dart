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
/// over an error.
final playbackLoadingProvider = NotifierProvider<PlaybackLoading, bool>(PlaybackLoading.new);

/// What [playbackLoadingProvider] reads of the playback: nothing that ticks.
typedef _LoadingFacts = ({bool opening, bool preparing, bool buffering, bool playing, bool error});

_LoadingFacts _factsOf(MediaPlaybackModel value) => (
  opening: value.awaitingFirstFrame,
  preparing: value.preparing,
  buffering: value.buffering,
  playing: value.playing,
  error: value.errorPlaying,
);

class PlaybackLoading extends Notifier<bool> {
  /// How long a stall while playing lasts before it shows.
  @visibleForTesting
  static Duration stallHoldOff = const Duration(milliseconds: 300);

  Timer? _stallTimer;

  /// A stall has outlasted [stallHoldOff] and goes on.
  bool _stallShown = false;

  late _LoadingFacts _facts;

  @override
  bool build() {
    ref.onDispose(() => _stallTimer?.cancel());
    ref.listen(mediaPlaybackProvider.select(_factsOf), (_, next) => _apply(next));
    _stallTimer?.cancel();
    _stallTimer = null;
    _stallShown = false;
    _facts = _factsOf(ref.read(mediaPlaybackProvider));
    _watchStall();
    return _rule();
  }

  void _apply(_LoadingFacts facts) {
    _facts = facts;
    _watchStall();
    state = _rule();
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

  bool _rule() => !_facts.error && (_facts.opening || _facts.preparing || _stallShown);
}
