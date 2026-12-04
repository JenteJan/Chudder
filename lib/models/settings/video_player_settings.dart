import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/key_combinations.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/localization_helper.dart';

part 'video_player_settings.freezed.dart';
part 'video_player_settings.g.dart';

enum VideoHotKeys {
  playPause,
  seekForward,
  seekBack,
  seekForwardInstant,
  seekBackInstant,
  stepForward,
  stepBack,
  mute,
  volumeUp,
  volumeDown,
  speedUp,
  speedDown,
  nextVideo,
  prevVideo,
  nextChapter,
  prevChapter,
  fullScreen,
  skipMediaSegment,
  takeScreenshot,
  takeScreenshotClean,
  toggleSubtitles,
  subtitlesEarlier,
  subtitlesLater,
  exit;

  const VideoHotKeys();

  String label(BuildContext context) {
    return switch (this) {
      VideoHotKeys.playPause => context.localized.playPause,
      VideoHotKeys.seekForward => context.localized.seekForward,
      VideoHotKeys.seekBack => context.localized.seekBack,
      VideoHotKeys.seekForwardInstant => context.localized.seekForwardInstant,
      VideoHotKeys.seekBackInstant => context.localized.seekBackInstant,
      VideoHotKeys.stepForward => context.localized.stepForward,
      VideoHotKeys.stepBack => context.localized.stepBack,
      VideoHotKeys.mute => context.localized.mute,
      VideoHotKeys.volumeUp => context.localized.volumeUp,
      VideoHotKeys.volumeDown => context.localized.volumeDown,
      VideoHotKeys.speedUp => context.localized.speedUp,
      VideoHotKeys.speedDown => context.localized.speedDown,
      VideoHotKeys.nextVideo => context.localized.nextVideo,
      VideoHotKeys.prevVideo => context.localized.prevVideo,
      VideoHotKeys.nextChapter => context.localized.nextChapter,
      VideoHotKeys.prevChapter => context.localized.prevChapter,
      VideoHotKeys.fullScreen => context.localized.fullScreen,
      VideoHotKeys.skipMediaSegment => context.localized.skipMediaSegment,
      VideoHotKeys.takeScreenshot => context.localized.takeScreenshot,
      VideoHotKeys.takeScreenshotClean => context.localized.takeScreenshotClean,
      VideoHotKeys.toggleSubtitles => context.localized.toggleSubtitles,
      VideoHotKeys.subtitlesEarlier => context.localized.subtitleTimingEarlier,
      VideoHotKeys.subtitlesLater => context.localized.subtitleTimingLater,
      VideoHotKeys.exit => context.localized.exit,
    };
  }
}

@Freezed(copyWith: true)
abstract class VideoPlayerSettingsModel with _$VideoPlayerSettingsModel {
  const VideoPlayerSettingsModel._();

  /// [fillScreen] as it applies here: a television has no bars to draw under,
  /// and filling its screen only cropped the film - from a value a phone's
  /// settings profile could bring along.
  bool get fillsScreen => fillScreen && !leanBackMode;

  static bool get crossfadeSupportedOnCurrentPlatform {
    if (kIsWeb) return true;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS => false,
      _ => true,
    };
  }

  factory VideoPlayerSettingsModel({
    @Default(BoxFit.contain) BoxFit videoFit,
    @Default(false) bool fillScreen,
    @Default(true) bool hardwareAccel,
    // Off by default: libass renders heavily-styled ASS subs (missing
    // PlayRes headers / substituted fonts) at wild sizes on some releases,
    // while the app's own overlay is always readable. Enthusiasts who want
    // authored ASS styling can turn it on.
    @Default(false) bool useLibass,
    @Default(false) bool enableTunneling,
    @Default(32) int bufferSize,
    PlayerOptions? playerOptions,
    @Default(100) double internalVolume,
    /// How far the volume goes, 100 to [boostedVolumeMax]: past 100 the
    /// player amplifies, where it can (mpv on a desktop).
    @Default(100) double volumeLimit,
    Set<DeviceOrientation>? allowedOrientations,
    @Default(AutoNextType.smart) AutoNextType nextVideoType,
    /// Offer a similar unwatched film or show at the end when nothing is
    /// queued behind the item - a film, or a show's last episode.
    @Default(true) bool recommendNextItem,
    @Default(Bitrate.original) Bitrate maxHomeBitrate,
    @Default(Bitrate.original) Bitrate maxInternetBitrate,
    String? audioDevice,
    @Default(defaultSegmentSkipValues) Map<MediaSegmentType, SegmentSkip> segmentSkipSettings,
    @Default({}) Map<VideoHotKeys, KeyCombination> hotKeys,
    @Default(Screensaver.logo) Screensaver screensaver,
    @Default(false) bool enableSpeedBoost,
    @Default(2.0) double speedBoostRate,
    @Default(true) bool enableDoubleTapSeek,
    @Default(false) bool enableAdvancedVideoOptions,
    /// Where an HDR film's paper white is drawn: as mastered, or brighter for
    /// a bright room. Only used while the picture is in HDR.
    @Default(HdrBrightness.asMastered) HdrBrightness hdrBrightness,
    /// mpv smooths out the steps (banding) that compression leaves in dark
    /// areas and skies. Costs GPU time and softens fine grain a little.
    @Default(false) bool debanding,
    @Default(true) bool enableEdgeGestures,
    @Default(true) bool enablePictureInPicture,

    /// Whether a video carries on with its sound once the app is left or the
    /// screen goes off. Off, it pauses at that moment, so the progress is
    /// where the person stopped watching. Music always carries on.
    @Default(false) bool playVideoInBackground,
    @Default(true) bool enableReplayGain,
    @Default(ReplayGainVolumeLevel.quiet) ReplayGainVolumeLevel replayGainVolumeLevel,
    @Default(true) bool enablePlayPauseFade,
    @Default(true) bool enableCrossfade,
    @Default(400) int crossfadeDurationMs,
    @Default(false) bool ambientBlur,
    /// Minimized video floats in its own small window instead of the
    /// bottom player bar. The bar is still used for anything without a
    /// picture to show (audio, casting).
    @Default(true) bool minimizedVideoAsWindow,
    /// How far one press of the subtitle timing keys or buttons moves the
    /// lines, in milliseconds. VLC's 50 by default.
    @Default(50) int subtitleDelayStepMs,
    /// On a television, the screen switches to the film's own refresh rate
    /// while it plays (see DisplayModeMatch on the Android side).
    @Default(true) bool matchRefreshRate,
    /// Surround formats sent to the receiver as they are (mpv's audio-spdif),
    /// for the receiver to decode: Atmos and DTS:X only survive that way.
    @Default(false) bool audioPassthrough,
    /// Which of them, as mpv names them: ac3, eac3, dts, dts-hd, truehd.
    @Default(['ac3', 'eac3', 'dts']) List<String> passthroughFormats,
  }) = _VideoPlayerSettingsModel;

  /// The furthest [volumeLimit] goes.
  static const double boostedVolumeMax = 200;

  /// Only mpv on a desktop amplifies: a phone's volume is the system's, and
  /// a browser's media element stops at 100%.
  static bool get volumeBoostSupported =>
      !kIsWeb &&
      {TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux}.contains(defaultTargetPlatform);

  /// Where the volume tops out: every slider, wheel and key goes up to this.
  double get maxVolume => volumeBoostSupported ? volumeLimit.clamp(100.0, boostedVolumeMax) : 100;

  /// [maxVolume] for the player that is playing: only mpv amplifies, so MDK
  /// stops at 100, and so does a cast device, whose volume is its own 0-100.
  /// Without a player yet ([backend] null) it is the one that will start.
  double maxVolumeFor({required bool casting, PlayerOptions? backend}) =>
      casting || (backend ?? wantedPlayer) != PlayerOptions.libMPV ? 100 : maxVolume;

  double get volume {
    if ({TargetPlatform.android, TargetPlatform.iOS}.contains(defaultTargetPlatform)) {
      return 100;
    }
    return internalVolume;
  }

  factory VideoPlayerSettingsModel.fromJson(Map<String, dynamic> json) => _$VideoPlayerSettingsModelFromJson(json);

  /// The player to use: the one chosen, when this device offers it, else the
  /// platform's default.
  PlayerOptions get wantedPlayer {
    final saved = playerOptions;
    if (saved == null || !PlayerOptions.available.contains(saved)) return PlayerOptions.platformDefaults;
    return saved;
  }

  Map<VideoHotKeys, KeyCombination> get currentShortcuts =>
      _defaultVideoHotKeys.map((key, value) => MapEntry(key, hotKeys[key] ?? value));

  Map<VideoHotKeys, KeyCombination> get defaultShortCuts => _defaultVideoHotKeys;

  bool get canUseCrossfade => crossfadeSupportedOnCurrentPlatform;

  bool playerSame(VideoPlayerSettingsModel other) {
    return other.hardwareAccel == hardwareAccel &&
        other.enableTunneling == enableTunneling &&
        other.useLibass == useLibass &&
        other.bufferSize == bufferSize &&
        other.wantedPlayer == wantedPlayer;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is VideoPlayerSettingsModel &&
        other.videoFit == videoFit &&
        other.fillScreen == fillScreen &&
        other.hardwareAccel == hardwareAccel &&
        other.useLibass == useLibass &&
        other.enableTunneling == enableTunneling &&
        other.bufferSize == bufferSize &&
        other.internalVolume == internalVolume &&
        other.playerOptions == playerOptions &&
        other.audioDevice == audioDevice;
  }

  @override
  int get hashCode {
    return videoFit.hashCode ^
        fillScreen.hashCode ^
        hardwareAccel.hashCode ^
        useLibass.hashCode ^
        enableTunneling.hashCode ^
        bufferSize.hashCode ^
        internalVolume.hashCode ^
        audioDevice.hashCode;
  }
}

enum PlayerOptions {
  libMDK,
  libMPV,
  nativePlayer;

  const PlayerOptions();

  // A television can use the app's own player too, with the controls a remote
  // steers on every other screen.
  static Iterable<PlayerOptions> get available => leanBackMode
      ? {PlayerOptions.nativePlayer, PlayerOptions.libMPV}
      : kIsWeb
          ? {PlayerOptions.libMPV}
          : switch (defaultTargetPlatform) {
              TargetPlatform.android => PlayerOptions.values,
              _ => {PlayerOptions.libMDK, PlayerOptions.libMPV},
            };

  static PlayerOptions get platformDefaults {
    // The native player on a television: it hands frames straight to the
    // screen, where the app's player copies each one through Flutter, which
    // stuttered on a Chromecast HD. It also passes HDR and surround through.
    if (leanBackMode) return PlayerOptions.nativePlayer;
    if (kIsWeb) return PlayerOptions.libMPV;
    return switch (defaultTargetPlatform) {
      _ => PlayerOptions.libMPV,
    };
  }

  String label(BuildContext context) => switch (this) {
        PlayerOptions.libMDK => "MDK",
        PlayerOptions.libMPV => "MPV",
        PlayerOptions.nativePlayer => "Native",
      };
}

double clampReplayGainDb(double gainDb) {
  return gainDb.clamp(-60.0, 20.0).toDouble();
}

enum ReplayGainVolumeLevel {
  // Keep enum ids stable for persisted settings; labels are user-facing.
  quiet,
  normal,
  loud;

  const ReplayGainVolumeLevel();

  String label(BuildContext context) => switch (this) {
        ReplayGainVolumeLevel.quiet => context.localized.quiet,
        ReplayGainVolumeLevel.normal => context.localized.normal,
        ReplayGainVolumeLevel.loud => context.localized.loud,
      };

  double get replayGainOffsetDb => switch (this) {
        ReplayGainVolumeLevel.quiet => 0.0,
        ReplayGainVolumeLevel.normal => 6.0,
        ReplayGainVolumeLevel.loud => 8.0,
      };

  double adjustedReplayGainDb(double? trackGainDb) {
    return clampReplayGainDb((trackGainDb ?? 0) + replayGainOffsetDb);
  }
}

enum Screensaver {
  disabled,
  dvd,
  logo,
  time,
  black;

  const Screensaver();

  String label(BuildContext context) => switch (this) {
        Screensaver.disabled => context.localized.disabled,
        Screensaver.dvd => context.localized.screensaverDvd,
        Screensaver.logo => context.localized.screensaverLogo,
        Screensaver.time => context.localized.screensaverTime,
        Screensaver.black => context.localized.screensaverBlack,
      };
}

/// How bright an HDR film is shown, by where its paper white (BT.2408
/// reference white, 203 nits as mastered) lands. Brighter steps multiply the
/// picture - black stays black - and roll the film's highlights off into the
/// room the display has left, so they still reach its peak.
enum HdrBrightness {
  asMastered(203),
  brighter(300),
  muchBrighter(400),
  daylight(600);

  const HdrBrightness(this.paperWhiteNits);

  final double paperWhiteNits;

  String label(BuildContext context) => switch (this) {
        HdrBrightness.asMastered => context.localized.hdrBrightnessAsMastered,
        HdrBrightness.brighter => context.localized.hdrBrightnessBrighter,
        HdrBrightness.muchBrighter => context.localized.hdrBrightnessMuchBrighter,
        HdrBrightness.daylight => context.localized.hdrBrightnessDaylight,
      };
}

enum AutoNextType {
  off,
  smart,
  static;

  const AutoNextType();

  String label(BuildContext context) => switch (this) {
        AutoNextType.off => context.localized.off,
        AutoNextType.smart => context.localized.autoNextOffSmartTitle,
        AutoNextType.static => context.localized.autoNextOffStaticTitle,
      };

  String desc(BuildContext context) => switch (this) {
        AutoNextType.off => context.localized.off,
        AutoNextType.smart => context.localized.autoNextOffSmartDesc,
        AutoNextType.static => context.localized.autoNextOffStaticDesc,
      };
}

Map<VideoHotKeys, KeyCombination> get _defaultVideoHotKeys => {
      for (var hotKey in VideoHotKeys.values)
        hotKey: switch (hotKey) {
          VideoHotKeys.playPause => KeyCombination(
              key: LogicalKeyboardKey.space,
              altKey: LogicalKeyboardKey.keyK,
            ),
          VideoHotKeys.seekForward => KeyCombination(
              key: LogicalKeyboardKey.arrowRight,
              altKey: LogicalKeyboardKey.keyL,
            ),
          VideoHotKeys.seekBack => KeyCombination(
              key: LogicalKeyboardKey.arrowLeft,
              altKey: LogicalKeyboardKey.keyJ,
            ),
          VideoHotKeys.seekForwardInstant => KeyCombination(
              key: LogicalKeyboardKey.arrowRight,
              modifier: LogicalKeyboardKey.shiftLeft,
              altKey: LogicalKeyboardKey.keyL,
              altModifier: LogicalKeyboardKey.shiftLeft,
            ),
          VideoHotKeys.seekBackInstant => KeyCombination(
              key: LogicalKeyboardKey.arrowLeft,
              modifier: LogicalKeyboardKey.shiftLeft,
              altKey: LogicalKeyboardKey.keyJ,
              altModifier: LogicalKeyboardKey.shiftLeft,
            ),
          VideoHotKeys.stepForward => KeyCombination(key: LogicalKeyboardKey.period),
          VideoHotKeys.stepBack => KeyCombination(key: LogicalKeyboardKey.comma),
          VideoHotKeys.mute => KeyCombination(key: LogicalKeyboardKey.keyM),
          VideoHotKeys.volumeUp => KeyCombination(key: LogicalKeyboardKey.arrowUp),
          VideoHotKeys.volumeDown => KeyCombination(key: LogicalKeyboardKey.arrowDown),
          VideoHotKeys.speedUp =>
            KeyCombination(key: LogicalKeyboardKey.arrowUp, modifier: LogicalKeyboardKey.controlLeft),
          VideoHotKeys.speedDown =>
            KeyCombination(key: LogicalKeyboardKey.arrowDown, modifier: LogicalKeyboardKey.controlLeft),
          VideoHotKeys.prevVideo =>
            KeyCombination(key: LogicalKeyboardKey.keyP, modifier: LogicalKeyboardKey.shiftLeft),
          VideoHotKeys.nextVideo =>
            KeyCombination(key: LogicalKeyboardKey.keyN, modifier: LogicalKeyboardKey.shiftLeft),
          VideoHotKeys.nextChapter => KeyCombination(key: LogicalKeyboardKey.pageUp),
          VideoHotKeys.prevChapter => KeyCombination(key: LogicalKeyboardKey.pageDown),
          VideoHotKeys.fullScreen => KeyCombination(key: LogicalKeyboardKey.keyF),
          VideoHotKeys.skipMediaSegment => KeyCombination(key: LogicalKeyboardKey.keyS),
          // VLC's own: G and H move the subtitles, so the screenshot is on
          // VLC's screenshot key too.
          VideoHotKeys.takeScreenshot =>
            KeyCombination(key: LogicalKeyboardKey.keyS, modifier: LogicalKeyboardKey.shiftLeft),
          VideoHotKeys.takeScreenshotClean =>
            KeyCombination(key: LogicalKeyboardKey.keyG, modifier: LogicalKeyboardKey.controlLeft),
          VideoHotKeys.toggleSubtitles => KeyCombination(key: LogicalKeyboardKey.keyT),
          // VLC's keys, with mpv's as the second binding.
          VideoHotKeys.subtitlesEarlier =>
            KeyCombination(key: LogicalKeyboardKey.keyG, altKey: LogicalKeyboardKey.keyZ),
          VideoHotKeys.subtitlesLater =>
            KeyCombination(key: LogicalKeyboardKey.keyH, altKey: LogicalKeyboardKey.keyX),
          VideoHotKeys.exit => KeyCombination(key: LogicalKeyboardKey.escape),
        },
    };
