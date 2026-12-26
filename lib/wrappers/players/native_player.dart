import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:logging/logging.dart';

import 'package:chudder/screens/video_player/components/media_info_tag.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/media3_failure.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/src/video_player_helper.g.dart';
import 'package:chudder/widgets/shared/safe_html.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/stream_break.dart';

bool nativeActivityStarted = false;

final _log = Logger('NativePlayer');

class NativePlayer extends BasePlayer implements VideoPlayerListenerCallback {
  final player = VideoPlayerApi();
  final activity = NativeVideoActivity();

  /// The video plays in an activity of its own, which draws its subtitles
  /// itself; the app's layer is not over it.
  @override
  bool get subtitlesInApp => false;

  @override
  bool get takesAudioFocus => true;

  @override
  Future<void> dispose() async {
    nativeActivityStarted = false;
    return activity.disposeActivity();
  }

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async => VideoPlayerListenerCallback.setUp(this);

  @override
  Future<void> loop(bool loop) {
    return player.setLooping(loop);
  }

  /// Whether a stream is being handed over: what the player says until it
  /// has taken it is about the one before.
  bool _opening = false;

  /// Told once per load (see [onPlayerError]).
  bool _failureReported = false;
  final StreamController<PlaybackFailure> _failures = StreamController.broadcast();

  @override
  Stream<PlaybackFailure> get failures => _failures.stream;

  /// Replaces what plays in place, in the activity that is open: a step of
  /// the recovery loads here as a track switch does.
  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    _opening = true;
    _comesBack = fromServer;
    fromServer = false;
    _afterBreak = _brokenOff;
    _returning = _brokenOff || goesOn;
    goesOn = false;
    _brokenOff = false;
    _wantsPlaying = play;
    _started = false;
    _start = startPosition;
    try {
      await player.open(url, play);
    } finally {
      _opening = false;
      _failureReported = false;
    }
  }

  @override
  Future<StartResult> open(BuildContext newContext) async {
    nativeActivityStarted = true;
    return activity.launchActivity();
  }

  Future<void> closeScreen() => activity.disposeActivity();

  /// What is loaded can be asked of the server again (see [fromServer]).
  bool _comesBack = false;

  bool _brokenOff = false;

  /// Whether what is loaded has played: before that, a failure is one to
  /// open it.
  bool _started = false;

  /// Where it was loaded to start, and whether that was to get it back after
  /// a break, or [goesOn]: failing to open is a break then too.
  Duration _start = Duration.zero;
  bool _returning = false;
  bool _afterBreak = false;

  /// Whether it is to play: Media3 reads as not playing while it waits for
  /// film, and once it has failed.
  bool _wantsPlaying = false;

  /// Where Media3 last said it stood, which a break does not change.
  Duration _said = Duration.zero;

  @override
  bool get brokenOff => _brokenOff;

  /// The connection broke: Media3 has stopped for good, and until the film is
  /// loaded again it reads as loading where it stands, as mpv's does.
  void _breakOff(Duration position, String detail, {bool cleanEnd = false}) {
    _standBroken(position);
    final failure = PlaybackFailure.brokeOff(position: position, detail: detail, cleanEnd: cleanEnd);
    _log.warning('film broken off: $failure');
    if (!_failures.isClosed) _failures.add(failure);
  }

  void _standBroken(Duration position) {
    _brokenOff = true;
    _failureReported = true;
    lastState = lastState.update(
      playing: _wantsPlaying,
      position: position,
      buffering: true,
      completed: false,
      changeSource: null,
      updateChangeSource: true,
    );
    _stateController.add(lastState);
  }

  @override
  void endAtBreak() {
    if (!_brokenOff) return;
    _brokenOff = false;
    lastState = lastState.update(playing: false, buffering: false, completed: true);
    _stateController.add(lastState);
  }

  @override
  Future<void> pause() async {
    _wantsPlaying = false;
    await player.pause();
    lastState = lastState.update(playing: false);
    _stateController.add(lastState);
  }

  @override
  Future<void> play() async {
    _wantsPlaying = true;
    await player.play();
    lastState = lastState.update(playing: true);
    _stateController.add(lastState);
  }

  @override
  Future<void> playOrPause() async {
    if (lastState.playing) {
      return player.pause();
    } else {
      return player.play();
    }
  }

  @override
  Future<void> seek(Duration position) {
    return player.seekTo(position.inMilliseconds);
  }

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    // None given is the pick after a load, which it makes itself.
    if (model != null) await player.setAudioTrack(model.index);
    return model?.index ?? 0;
  }

  @override
  Future<void> setSpeed(double speed) async {
    await player.setPlaybackSpeed(speed);
  }

  /// One of the list [sendPlaybackDataToNative] handed it, picked from
  /// elsewhere; what is picked in its own screen it plays already. Nothing
  /// the app does to the subtitle timing after that - a correction turned on
  /// or off, the timing bar - reaches it: a correction counts from the next
  /// time the video is loaded.
  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (model != null) await player.setSubtitleTrack(model.index);
    return model?.index ?? 0;
  }

  @override
  Future<void> setVolume(double volume) async {
    // Media3 counts from 0 to 1 and takes anything above for full: given the
    // app's 0 to 100, every level but silence sounded the same.
    return player.setVolume((volume / 100).clamp(0.0, 1.0));
  }

  @override
  Future<void> stop() async {
    nativeActivityStarted = false;
    _brokenOff = false;
    _comesBack = false;
    return player.stop();
  }

  @override
  Future<Uint8List?> takeScreenshot() async {
    return null;
  }

  @override
  Widget? subtitles(bool showOverlay, {GlobalKey<State<StatefulWidget>>? controlsKey}) => null;

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) => null;

  @override
  void onPlaybackStateChanged(PlaybackState state) {
    final position = Duration(milliseconds: state.position);
    final moved = (position - _said).abs() > const Duration(seconds: 1);
    _said = position;
    if (!_opening) {
      // It pauses itself at every end (setPauseAtEndOfMediaItems), also at
      // one that is a break: nobody's wish.
      final pausedByEnd =
          state.completed && !state.playWhenReady && state.changeSource != PlaybackChangeSource.user;
      if (!pausedByEnd) _wantsPlaying = state.playWhenReady;
      if (state.playing) _started = true;
    }
    if (_brokenOff) {
      // Its own screen still plays, pauses and seeks it: how it comes back.
      final byHand = state.changeSource == PlaybackChangeSource.user;
      if (_wantsPlaying == lastState.playing && !(byHand && moved)) return;
      lastState = lastState.update(
        playing: _wantsPlaying,
        position: byHand && moved ? position : null,
        changeSource: state.changeSource,
        updateChangeSource: true,
      );
      _stateController.add(lastState);
      return;
    }
    if (state.completed &&
        _comesBack &&
        _started &&
        !_opening &&
        endedEarly(position: position, duration: Duration(milliseconds: state.duration))) {
      _breakOff(position, 'ended early', cleanEnd: true);
      return;
    }
    lastState = lastState.update(
      // Waiting for film it is still to play, as mpv says it: read as paused,
      // a pause from elsewhere was one too many and did nothing.
      playing: state.playing || (_started && state.buffering && state.playWhenReady),
      position: Duration(milliseconds: state.position),
      buffer: Duration(milliseconds: state.buffered),
      // Below zero until Media3 knows it.
      duration: state.duration > 0 ? Duration(milliseconds: state.duration) : null,
      buffering: state.buffering,
      completed: state.completed,
      changeSource: state.changeSource,
      updateChangeSource: true,
    );
    _stateController.add(lastState);
  }

  static const _asGoodAsOver = Duration(seconds: 1);

  /// Media3 stopped on [error]; the player stays stopped until it is given a
  /// stream again. Told on as a [PlaybackFailure], once per load.
  @override
  void onPlayerError(PlayerError error) {
    final failure = playbackFailureFromMedia3(error);
    if (_opening || _failureReported) {
      _log.info('ignored (${_opening ? 'between streams' : 'already told'}): $failure');
      return;
    }
    final stood = _started ? failure.position ?? lastState.position : _start;
    if (_comesBack && failure.kind == PlaybackFailureKind.network && (_started || _returning)) {
      _breakOff(stood, failure.detail);
      return;
    }
    _failureReported = true;
    final length = lastState.duration;
    if (_started && length > Duration.zero && length - lastState.position < _asGoodAsOver) {
      // A conversion's last segment can be an empty shell, past the end of
      // the picture: Media3 fails on it with the whole film shown.
      _log.info('failed at the very end, taken for the end: $failure');
      lastState = lastState.update(playing: false, buffering: false, completed: true);
      _stateController.add(lastState);
      return;
    }
    _log.warning('playback failed: $failure');
    // The break it was to come back from goes on, whatever the server says
    // this time: read as paused, it would wait for a play for good.
    if (_comesBack && _afterBreak) _standBroken(stood);
    if (_failures.isClosed) return;
    // Media3 has tried it again itself, and stands still now, whatever it
    // was: with nothing said of that, the screen stayed black for good.
    _failures.add(PlaybackFailure(
      failure.kind,
      httpStatus: failure.httpStatus,
      detail: failure.detail,
      position: failure.position,
      gaveUp: _comesBack || failure.kind != PlaybackFailureKind.network,
    ));
  }

  final StreamController<PlayerState> _stateController = StreamController.broadcast();

  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  Future<void> sendTVGuideModel(TVGuideModel guide) async {
    await player.sendTVGuideModel(guide);
  }

  /// [subtitleUrls] stand in for the server's addresses of those subtitles,
  /// by stream number: corrected copies of files corrected while playing,
  /// which Android's player cannot retime itself.
  /// Read once, here: a correction changed while it plays applies from the
  /// next load (see [setSubtitleTrack]).
  Future<void> sendPlaybackDataToNative(
    BuildContext? context,
    PlaybackModel model,
    Duration startPosition, {
    Map<int, String> subtitleUrls = const {},
  }) async {
    final nativeCurrentItem = switch (model) {
      TvPlaybackModel tvModel => SimpleItemModel(
          id: tvModel.channel.id,
          title: tvModel.channel.name,
          subTitle: tvModel.playingProgram?.name,
          overview: OverviewReading.plain(tvModel.playingProgram?.overview ?? tvModel.channel.overview.summary),
          logoUrl: tvModel.channel.getPosters?.logo?.path ?? tvModel.channel.images?.logo?.path,
          primaryPoster: tvModel.playingProgram?.images?.primary?.path ?? tvModel.channel.images?.primary?.path ?? "",
        ),
      _ => model.item.toSimpleItem(context),
    };

    final playableData = PlayableData(
      currentItem: nativeCurrentItem,
      startPosition: startPosition.inMilliseconds,
      description: OverviewReading.plain(model.item.overview.summary),
      defaultAudioTrack: model.mediaStreams?.defaultAudioStreamIndex ?? 1,
      nextVideo: model.nextVideo?.toSimpleItem(context),
      previousVideo: model.previousVideo?.toSimpleItem(context),
      audioTracks: model.audioStreams
              ?.map(
                (audio) => AudioTrack(
                  name: audio.displayTitle,
                  languageCode: audio.language,
                  codec: audio.codec,
                  index: audio.index,
                  external: false,
                ),
              )
              .toList() ??
          [],
      defaultSubtrack: model.mediaStreams?.defaultSubStreamIndex ?? 1,
      subtitleTracks: model.subStreams
              ?.map(
                (sub) => SubtitleTrack(
                  name: sub.displayTitle,
                  languageCode: sub.language,
                  codec: sub.codec,
                  index: sub.index,
                  external: sub.isExternal,
                  url: subtitleUrls[sub.index] ?? sub.fileUrl,
                ),
              )
              .toList() ??
          [],
      segments: model.mediaSegments?.segments
              .map(
                (e) => MediaSegment(
                  type: MediaSegmentType.values.firstWhere((element) => element.name == e.type.name),
                  name: context != null ? e.type.label(context) : e.type.name,
                  start: e.start.inMilliseconds,
                  end: e.end.inMilliseconds,
                ),
              )
              .toList() ??
          [],
      trickPlayModel: model.trickPlay != null
          ? TrickPlayModel(
              width: model.trickPlay!.width,
              height: model.trickPlay!.height,
              tileWidth: model.trickPlay!.tileWidth,
              tileHeight: model.trickPlay!.tileHeight,
              thumbnailCount: model.trickPlay!.thumbnailCount,
              interval: model.trickPlay!.interval.inMilliseconds,
              images: model.trickPlay?.images ?? [])
          : null,
      chapters: model.chapters
              ?.map((e) => Chapter(name: e.name, url: e.imageUrl, time: e.startPosition.inMilliseconds))
              .toList() ??
          [],
      mediaInfo: MediaInfo(
        playbackType: switch (model) {
          DirectPlaybackModel() => PlaybackType.direct,
          OfflinePlaybackModel() => PlaybackType.offline,
          TranscodePlaybackModel() => PlaybackType.transcoded,
          TvPlaybackModel() => PlaybackType.tv,
          _ => PlaybackType.direct,
        },
        // Never "null null": the format and size only when they are known.
        videoInformation: MediaInfoTag.textOf(model.playingStreams) ?? " ",
      ),
      url: model.media?.url ?? "",
    );
    await player.sendPlayableModel(playableData);
  }
}
