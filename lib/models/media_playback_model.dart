enum VideoPlayerState {
  minimized,
  fullScreen,
  disposed,
}

enum AudioRepeatMode {
  off,
  all,
  one;

  const AudioRepeatMode();

  AudioRepeatMode get next => switch (this) {
        AudioRepeatMode.off => AudioRepeatMode.all,
        AudioRepeatMode.all => AudioRepeatMode.one,
        AudioRepeatMode.one => AudioRepeatMode.off,
      };
}

class MediaPlaybackModel {
  final VideoPlayerState state;
  final bool playing;
  final Duration position;
  final Duration lastPosition;
  final Duration duration;
  final Duration buffer;
  final bool completed;
  final bool errorPlaying;

  /// A video item is opening: from its load until it first plays, or fails
  /// (see VideoPlayerNotifier). The player's controls stay up meanwhile, so
  /// the loading stays in sight. Unlike [buffering], not set by a stall later.
  final bool awaitingFirstFrame;
  final bool buffering;
  final bool queueRefilling;
  final bool shuffleEnabled;
  final AudioRepeatMode repeatMode;
  final Set<String> skippedSegments;
  MediaPlaybackModel({
    this.state = VideoPlayerState.disposed,
    this.playing = false,
    this.position = Duration.zero,
    this.lastPosition = Duration.zero,
    this.duration = Duration.zero,
    this.buffer = Duration.zero,
    this.completed = false,
    this.errorPlaying = false,
    this.awaitingFirstFrame = false,
    this.buffering = false,
    this.queueRefilling = false,
    this.shuffleEnabled = false,
    this.repeatMode = AudioRepeatMode.off,
    this.skippedSegments = const {},
  });

  MediaPlaybackModel copyWith({
    VideoPlayerState? state,
    bool? playing,
    Duration? position,
    Duration? lastPosition,
    Duration? duration,
    Duration? buffer,
    bool? completed,
    bool? errorPlaying,
    bool? awaitingFirstFrame,
    bool? buffering,
    bool? queueRefilling,
    bool? shuffleEnabled,
    AudioRepeatMode? repeatMode,
    Set<String>? skippedSegments,
  }) {
    return MediaPlaybackModel(
      state: state ?? this.state,
      playing: playing ?? this.playing,
      position: position ?? this.position,
      lastPosition: lastPosition ?? this.lastPosition,
      duration: duration ?? this.duration,
      buffer: buffer ?? this.buffer,
      completed: completed ?? this.completed,
      errorPlaying: errorPlaying ?? this.errorPlaying,
      awaitingFirstFrame: awaitingFirstFrame ?? this.awaitingFirstFrame,
      buffering: buffering ?? this.buffering,
      queueRefilling: queueRefilling ?? this.queueRefilling,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      skippedSegments: skippedSegments ?? this.skippedSegments,
    );
  }
}
