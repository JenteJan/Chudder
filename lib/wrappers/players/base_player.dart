import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/wrappers/players/player_states.dart';

/// Bundled for Android only (pubspec `platforms: [android]`): only media_kit's
/// Android player reads it.
const libassFallbackFont = "assets/mp-font.ttf";

/// The family name inside [libassFallbackFont]. On Android libass finds no
/// system fonts; mpv is handed the file's folder and told to use this family,
/// and without the name media_kit hands it neither, which left libass with
/// no font to fall back on for anything a subtitle's own fonts do not cover.
const libassFallbackFontName = "Droid Sans Fallback";

abstract class BasePlayer {
  Stream<PlayerState> get stateStream;
  PlayerState lastState = PlayerState();

  /// Failures the player could tell apart, for the app to play on through
  /// the server (see PlaybackRecovery). None from players that cannot say.
  Stream<PlaybackFailure> get failures => const Stream.empty();

  /// The app shows that the item could not be played: the player stops
  /// trying to open it again by itself.
  void giveUpLoading() {}

  /// The next [loadVideo] is a film from the server, which can be asked for
  /// again should its connection break. Used up by it. Never live TV, a
  /// download or a file here.
  bool fromServer = false;

  /// The next [loadVideo] goes on to the next item, mostly by itself: a
  /// server away just then is a break to come back from, not a failure to
  /// open. Used up by it, as [fromServer].
  bool goesOn = false;

  /// Whether what was loaded broke off (see PlaybackFailure.brokeOff) and has
  /// not come back: nothing plays until it is loaded again. [lastState]
  /// then has where it stands and whether it is to play on.
  bool get brokenOff => false;

  /// What broke off was the end after all: the file stops short of the length
  /// it gives.
  void endAtBreak() {}

  /// Whether the player takes the device's audio focus for itself as it
  /// plays. The app then leaves it alone: asked for twice, the second takes
  /// it from the first, which pauses for that as for any other app.
  bool get takesAudioFocus => false;

  /// Whether [setSpeed] actually changes the playback rate. Remote players
  /// whose protocol has no rate command override this to false so consumers
  /// (SyncPlay drift correction) don't rely on a silent no-op.
  bool get supportsPlaybackRate => true;

  /// Whether a quality can be picked for it. Not for another app under remote
  /// control: that one plays by its own settings, and takes no command for it.
  bool get takesQuality => true;

  /// Whether the sound can be picked away ("Off" among the audio tracks). A
  /// device that is sent a stream plays the sound in it, and a browser that of
  /// the film.
  bool get canTurnAudioOff => true;

  /// The server's list of the film's subtitles was read again: the track that
  /// is on, [from], is number [to] now. Null when none is on or it is not
  /// known. For a player that asks for its next stream by these numbers.
  void subtitlesRelisted({int? from, int? to}) {}

  /// Whether [setSubtitleTiming] retimes the subtitles. Only mpv can; for
  /// the other backends the app draws them itself while they are retimed.
  bool get supportsSubtitleDelay => false;

  /// Whether the app's subtitle layer is over this player's picture, so the
  /// app can draw subtitles for it (see SubtitleLayer). Not for a player
  /// that shows the video in a screen of its own.
  bool get subtitlesInApp => true;

  /// Whether the picture goes to a layer under the app rather than being
  /// drawn by it (see VideoSurface), wherever it is shown. There is
  /// then no copy of the picture in the app to blur or sample.
  bool get pictureInLayer => false;

  /// Whether this player cannot draw DVD subpictures (VobSub) over its
  /// picture, so the app has to (see PgsSubtitlesNotifier).
  bool get needsBitmapOverlay => false;

  /// Whether nothing here can draw a Blu-ray or DVD picture track the app
  /// failed to read, so the server has to draw it into the video instead
  /// (see PgsSubtitlesNotifier): a browser's video shows none of its own.
  bool get serverDrawsUnreadablePictures => false;

  /// Shows the subtitles of the video that is playing retimed by [map]: a
  /// file's speed corrected, the viewer's delay - everything on top of what
  /// the file says.
  Future<void> setSubtitleTiming(SubtitleTimeMap map) async {}

  /// Turns debanding on or off for the video that is playing. Only mpv
  /// draws the picture itself; the other backends ignore it.
  Future<void> setDebanding(bool enabled) async {}

  /// Upscaling quality at [tier] for the video that is playing, with the
  /// animation shader when [animation], and no shader for a [poorFile].
  /// Only mpv on Windows does it; the other backends ignore it.
  Future<void> setUpscaling(VideoUpscaling tier, {required bool animation, required bool poorFile}) async {}

  /// Night mode and dialogue boost as [settings] have them, on what plays
  /// now. Only mpv filters the sound; the other backends ignore it.
  Future<void> applySoundSettings(VideoPlayerSettingsModel settings) async {}

  /// Plays on the sound device mpv calls [name] (none: automatic). Only mpv
  /// can be pointed at one; the other backends play where the system says.
  Future<void> setAudioOutput(String? name) async {}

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

  /// The picture's size as the player shows it - pixel shape and all - once
  /// it knows; null where a player cannot say.
  ValueListenable<Size?>? get shownVideoSize => null;
  Widget? subtitles(bool showOverlay, {GlobalKey? controlsKey});
  Future<void> dispose();
  Future<void> open(BuildContext context);
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero});
  Future<void> seek(Duration position);

  /// Seeks to [position] as one of a quick run of seeks - a skip pressed
  /// again and again, a fast-forward key held - which mpv paces (see
  /// ScrubSeeker). The other players seek as usual.
  Future<void> scrubTo(Duration position) => seek(position);

  /// Whether [scrubTo] paces a run of seeks, so each can be asked for as it
  /// comes. Where it does not, a run is better added up and sent as one.
  bool get pacesScrubs => false;

  /// Where a run of [scrubTo] seeks is heading while one is going on: the
  /// next step of the run counts from here, not from wherever the picture
  /// is on the way.
  Duration? get scrubTarget => null;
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

  /// [takeScreenshot] without what the player itself draws over the film.
  Future<Uint8List?> takeScreenshotWithoutSubtitles() => takeScreenshot();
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
