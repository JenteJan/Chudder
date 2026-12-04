import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/player_states.dart';

const libassFallbackFont = "assets/mp-font.ttf";

abstract class BasePlayer {
  Stream<PlayerState> get stateStream;
  PlayerState lastState = PlayerState();

  /// Whether [setSpeed] actually changes the playback rate. Remote players
  /// whose protocol has no rate command override this to false so consumers
  /// (SyncPlay drift correction) don't rely on a silent no-op.
  bool get supportsPlaybackRate => true;

  /// Whether [setSubtitleDelay] moves the subtitles. Only mpv can; the
  /// other backends leave the timing controls hidden.
  bool get supportsSubtitleDelay => false;

  /// Whether the picture is in a surface under the app rather than drawn by
  /// it (see AndroidVideoSurface): the player's backdrop must then let it
  /// show, and there is no second copy of the picture to blur.
  bool get pictureUnderApp => false;

  /// Shows subtitles [delay] later than the file says (earlier when
  /// negative), for the video that is playing.
  Future<void> setSubtitleDelay(Duration delay) async {}

  /// Turns debanding on or off for the video that is playing. Only mpv
  /// draws the picture itself; the other backends ignore it.
  Future<void> setDebanding(bool enabled) async {}

  /// A subtitle file changed on the server: read it again on its next
  /// selection rather than showing the copy loaded before.
  void forgetLoadedSubtitles() {}

  /// Stops decoding and drawing the picture while nothing can see it (the
  /// app is in the background but the sound carries on), and starts again
  /// when it is back. A no-op for players that cannot.
  Future<void> setVideoOutputEnabled(bool enabled) async {}

  Future<void> init(VideoPlayerSettingsModel settings);
  /// [filterQuality] is how the texture is sampled when it doesn't map 1:1
  /// to the widget. `medium` mipmaps, which is what keeps a 1080p stream
  /// from crawling with aliasing inside the small floating window.
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low});
  Widget? subtitles(bool showOverlay, {GlobalKey? controlsKey});
  Future<void> dispose();
  Future<void> open(BuildContext context);
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero});
  Future<void> seek(Duration position);
  Future<void> play();
  Future<void> setVolume(double volume);
  Future<void> setSpeed(double speed);
  Future<void> pause();
  Future<void> stop();
  Future<void> playOrPause();
  Future<void> loop(bool loop);
  Future<void> skipToNext() async {}
  Future<void> skipToPrevious() async {}
  Future<void> addToPlaylist(String url) async {}
  Future<void> removeFromPlaylist(int index) async {}
  Future<void> playerNext() async {}
  Future<void> playerPrevious() async {}
  Stream<int> get playlistIndexStream => const Stream<int>.empty();
  Future<Uint8List?> takeScreenshot();
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel);
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel);
  void applySubtitleSettings(SubtitleSettingsModel settings) {}

  Uri? isValidUrl(String input) {
    try {
      final uri = Uri.tryParse(input);
      if (uri != null && uri.isAbsolute && (uri.scheme == 'http' || uri.scheme == 'https')) {
        return uri;
      } else {
        return null;
      }
    } catch (e) {
      return null;
    }
  }
}
