import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:chudder/models/playback/picture_size.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/key_combinations.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';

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
  cycleUpscaling,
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
      VideoHotKeys.cycleUpscaling => context.localized.cycleUpscaling,
      VideoHotKeys.exit => context.localized.exit,
    };
  }

  /// Whether the shortcut does anything here, to be listed in the settings:
  /// upscaling quality is on Windows only, and a browser has no folder for a
  /// screenshot.
  bool get appliesHere => switch (this) {
    VideoHotKeys.cycleUpscaling => SettingFields.upscaling.appliesHere,
    VideoHotKeys.takeScreenshot || VideoHotKeys.takeScreenshotClean => !kIsWeb,
    _ => true,
  };
}

@Freezed(copyWith: true)
abstract class VideoPlayerSettingsModel with _$VideoPlayerSettingsModel {
  const VideoPlayerSettingsModel._();

  /// [pictureSize], or this kind of device's own until one is picked.
  PictureSize get wantedPictureSize => pictureSize ?? PictureSize.platformDefault;

  /// [cameraArea] as it applies here: on a phone or a tablet, whatever a
  /// phone's settings profile brings along to a computer.
  bool get usesCameraArea => cameraArea && SettingFields.cameraArea.appliesHere;

  static bool get crossfadeSupportedOnCurrentPlatform {
    if (kIsWeb) return true;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android || TargetPlatform.iOS => false,
      _ => true,
    };
  }

  factory VideoPlayerSettingsModel({
    /// How the film sits on the screen; null until one is picked (see
    /// [wantedPictureSize]).
    @JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue) PictureSize? pictureSize,
    /// Whether the picture may use the room around the camera and the rounded
    /// corners, with the screen on its side. Only where it may be: how it is
    /// scaled is [pictureSize]'s.
    @JsonKey(readValue: readCameraArea) @Default(false) bool cameraArea,
    @Default(true) bool hardwareAccel,
    /// Films the hardware cannot decode still played directly, decoded on the
    /// processor; null for this kind of device's default (see
    /// [softwareDecodingAllowed]).
    bool? allowSoftwareDecoding,
    // Off by default: libass renders heavily-styled ASS subs (missing
    // PlayRes headers / substituted fonts) at wild sizes on some releases,
    // while the app's own overlay is always readable. Enthusiasts who want
    // authored ASS styling can turn it on.
    @Default(false) bool useLibass,
    @Default(false) bool enableTunneling,
    /// mpv's own buffer, in megabytes (see LibMPV).
    @Default(32) int bufferSize,
    // MDK is gone: a stored "libMDK" reads as no choice, the platform's
    // default player.
    @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) PlayerOptions? playerOptions,
    @Default(100) double internalVolume,
    /// How far the volume goes, 100 to [boostedVolumeMax]: past 100 the
    /// player amplifies, where it can (mpv on a desktop).
    @Default(100) double volumeLimit,
    Set<DeviceOrientation>? allowedOrientations,
    @Default(AutoNextType.smart) AutoNextType nextVideoType,
    /// Offer a similar unwatched film or show at the end when nothing is
    /// queued behind the item - a film, or a show's last episode.
    @Default(true) bool recommendNextItem,
    /// Ask "Are you still watching?" before the next episode once
    /// [stillWatchingEpisodes] played in a row with nothing pressed, or after
    /// two and a half hours of nothing pressed; no answer stops playback.
    @Default(false) bool stillWatchingPrompt,
    @Default(3) int stillWatchingEpisodes,
    @Default(Bitrate.original) Bitrate maxHomeBitrate,
    @Default(Bitrate.original) Bitrate maxInternetBitrate,
    /// Steps a stream that keeps stalling down a quality, and back up once
    /// the network recovers (see AdaptiveQualityJudge). A film played as it
    /// is from a server on this network is never touched.
    @Default(true) bool adaptiveQuality,
    /// The sound device mpv plays on, by mpv's name for it; none is
    /// "automatic" (see [audioOutputToUse]).
    String? audioDevice,
    @Default(defaultSegmentSkipValues) Map<MediaSegmentType, SegmentSkip> segmentSkipSettings,
    @Default({}) Map<VideoHotKeys, KeyCombination> hotKeys,
    @Default(Screensaver.logo) Screensaver screensaver,
    @Default(false) bool enableSpeedBoost,
    @Default(2.0) double speedBoostRate,
    @Default(true) bool enableDoubleTapSeek,
    /// HDR films in HDR on a display with HDR on (Windows). Off, they are
    /// tone-mapped to SDR as on a display without HDR, and the window stays
    /// SDR.
    @Default(true) bool hdrVideo,
    /// Where an HDR film's paper white is drawn: as mastered, or brighter for
    /// a bright room. Only used while the picture is in HDR.
    @Default(HdrBrightness.asMastered) HdrBrightness hdrBrightness,
    /// mpv smooths out the steps (banding) that compression leaves in dark
    /// areas and skies. Costs GPU time and softens fine grain a little.
    @Default(false) bool debanding,
    /// How mpv enlarges a video smaller than the window, on Windows (see
    /// mpvScalingOptions). Stepped down for a film the graphics card cannot
    /// keep up with (see UpscalingGuard).
    @JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp)
    @Default(VideoUpscaling.sharp)
    VideoUpscaling upscaling,
    /// mpv draws with its older renderer, gpu, instead of gpu-next (Windows;
    /// see [mpvRenderer]). A way back for a graphics card or driver that
    /// shows a problem with gpu-next.
    @Default(false) bool compatibilityRenderer,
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
    /// Other Jellyfin apps of the account may play on this one and control
    /// it (see remoteControllableProvider). Off, it tells the server it takes
    /// nothing, as incognito does.
    @Default(true) bool allowRemoteControl,
    /// Surround formats sent to the receiver as they are (mpv's audio-spdif),
    /// for the receiver to decode: Atmos and DTS:X only survive that way.
    @Default(false) bool audioPassthrough,
    /// Which of them, as mpv names them: ac3, eac3, dts, dts-hd, truehd.
    @Default(['ac3', 'eac3', 'dts']) List<String> passthroughFormats,
    /// Who turns such a passed-through sound up and down (see
    /// PassthroughVolume).
    @JsonKey(unknownEnumValue: SurroundVolume.chudder) @Default(SurroundVolume.chudder) SurroundVolume surroundVolume,
    /// "Reduce loud sounds": the loud parts of a film brought closer to the
    /// quiet ones (see mpvSoundFor), for late evenings.
    @Default(false) bool nightMode,
    /// The voices lifted over music and effects (see mpvSoundFor).
    @JsonKey(unknownEnumValue: DialogueBoost.off) @Default(DialogueBoost.off) DialogueBoost dialogueBoost,
    /// Films played at the loudness the server measured for them
    /// (NormalizationGain), so one is not much louder than the next. Off by
    /// default: Jellyfin measures music only, and films rarely carry it.
    @Default(false) bool matchFilmLoudness,
    /// The sound moved against the picture, in milliseconds (later when
    /// positive), for each output by its key (see audioDelayOutput): a TV
    /// over HDMI and a Bluetooth headset each lag their own amount.
    @Default({}) Map<String, int> audioDelays,
  }) = _VideoPlayerSettingsModel;

  /// The furthest [volumeLimit] goes.
  static const double boostedVolumeMax = 200;

  /// mpv amplifies wherever it plays - a desktop, a phone, a television. Only
  /// a browser's media element stops at 100%. On a phone the system volume
  /// still covers the first 100; past it is the player's own boost, reached
  /// only from Chudder's slider (see [volume]).
  static bool get volumeBoostSupported => !kIsWeb;

  /// Where the volume tops out: every slider, wheel and key goes up to this.
  double get maxVolume => volumeBoostSupported ? volumeLimit.clamp(100.0, boostedVolumeMax) : 100;

  /// [maxVolume] for the player that is playing: only mpv amplifies, so the
  /// native player stops at 100, and so does a cast device, whose volume is
  /// its own 0-100.
  /// Without a player yet ([backend] null) it is the one that will start.
  double maxVolumeFor({required bool casting, PlayerOptions? backend}) =>
      casting || (backend ?? wantedPlayer) != PlayerOptions.libMPV ? 100 : maxVolume;

  /// Whether the player plays at full and the device's own volume is the
  /// knob - a phone. Set by the settings notifier, which knows a television
  /// from a phone; until then, every Android and iOS device is taken for one.
  static bool? systemVolumeIsTheKnob;

  /// The player's own level. A phone's is held at full under its system
  /// volume. A television's is the volume, there being no other: taken for a
  /// phone, every step down was worked out from 100 and the volume never got
  /// below 95, and each film started at 100 again.
  ///
  /// Boosted past 100 on a phone, the player carries the part past it: the
  /// system volume is at its top by then.
  double get volume {
    final pinned =
        systemVolumeIsTheKnob ?? {TargetPlatform.android, TargetPlatform.iOS}.contains(defaultTargetPlatform);
    if (!pinned) return internalVolume;
    return internalVolume > 100 ? internalVolume : 100;
  }

  /// Whether a film the hardware cannot decode still goes to the player as
  /// it is: off on Android, where a television box or a phone decoding 4K HEVC
  /// on its processor stutters and the server transcodes instead; on for a
  /// computer, whose processor keeps up.
  bool get softwareDecodingAllowed => allowSoftwareDecoding ?? softwareDecodingByDefault;

  static bool get softwareDecodingByDefault => kIsWeb || defaultTargetPlatform != TargetPlatform.android;

  /// Whether [player] may decode on the processor: mpv with its hardware
  /// decoding switched off does so for everything anyway.
  bool softwareDecodingFor(PlayerOptions player) =>
      softwareDecodingAllowed || (player == PlayerOptions.libMPV && !hardwareAccel);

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

  /// The renderer mpv draws with, fixed when its context is made: gpu-next
  /// on Windows and in the Mac's video layer (correct HDR brightness and
  /// Dolby Vision colour), unless
  /// [compatibilityRenderer] asks for gpu; gpu everywhere else. A libmpv
  /// older than client API 2.7 has gpu only and ignores the choice.
  String get mpvRenderer =>
      SettingFields.compatibilityRenderer.appliesHere && !compatibilityRenderer ? 'gpu-next' : 'gpu';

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
        other.pictureSize == pictureSize &&
        other.cameraArea == cameraArea &&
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
    return pictureSize.hashCode ^
        cameraArea.hashCode ^
        hardwareAccel.hashCode ^
        useLibass.hashCode ^
        enableTunneling.hashCode ^
        bufferSize.hashCode ^
        internalVolume.hashCode ^
        audioDevice.hashCode;
  }
}

enum PlayerOptions {
  libMPV,
  nativePlayer;

  const PlayerOptions();

  // The native player only on a television, where it hands HDR and surround
  // on as the set expects; the app's own player first, there as everywhere.
  // On a phone it showed no picture at all, and the app's player does all
  // it did there. A phone that had it chosen gets the app's player.
  static Iterable<PlayerOptions> get available =>
      leanBackMode ? {PlayerOptions.libMPV, PlayerOptions.nativePlayer} : {PlayerOptions.libMPV};

  static PlayerOptions get platformDefaults {
    // The app's own player on a television too, now that it hands its
    // frames straight to the screen as the native one does, passes HDR and
    // surround through and sets the screen to the film's rate. The native
    // player stays selectable, but has none of the player's menu: no
    // quality, no fit, no episodes, no queue, no details.
    if (kIsWeb) return PlayerOptions.libMPV;
    return switch (defaultTargetPlatform) {
      _ => PlayerOptions.libMPV,
    };
  }

  String label(BuildContext context) => switch (this) {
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

/// Where the volume of sound that is passed through is set. No player can turn
/// such a bitstream down, so it is one or the other.
enum SurroundVolume {
  /// In Chudder: turned away from 100, the sound is decoded here, and is no
  /// longer the original meanwhile.
  chudder,

  /// On the TV or receiver: the original always goes out as it is, and
  /// Chudder's volume leaves it alone.
  device;

  String label(BuildContext context) => switch (this) {
        SurroundVolume.chudder => context.localized.surroundVolumeChudder,
        SurroundVolume.device => context.localized.surroundVolumeDevice,
      };

  /// What it gives, and what it gives up.
  String desc(BuildContext context) => switch (this) {
        SurroundVolume.chudder => context.localized.surroundVolumeChudderDesc,
        SurroundVolume.device when !kIsWeb && defaultTargetPlatform == TargetPlatform.android =>
          '${context.localized.surroundVolumeDeviceDesc} ${context.localized.surroundVolumeDeviceHdmi}',
        SurroundVolume.device => context.localized.surroundVolumeDeviceDesc,
      };

  /// What it means for a volume past 100.
  String boostDesc(BuildContext context) => switch (this) {
        SurroundVolume.chudder => context.localized.volumeLimitSurroundConverted,
        SurroundVolume.device => context.localized.volumeLimitSurroundOriginal,
      };
}

/// How much the voices are lifted over the rest of the film.
enum DialogueBoost {
  off,
  low,
  high;

  String label(BuildContext context) => switch (this) {
        DialogueBoost.off => context.localized.off,
        DialogueBoost.low => context.localized.dialogueBoostLow,
        DialogueBoost.high => context.localized.dialogueBoostHigh,
      };

  /// The next one along, for a row that steps through them.
  DialogueBoost get next => DialogueBoost.values[(index + 1) % DialogueBoost.values.length];
}

/// The upscaling as stored. Up to 0.17 it was stored as `upscaling` with
/// everything else, off unless changed: an `off` there is the old default and
/// takes the new one.
Object? _readUpscaling(Map<dynamic, dynamic> json, String key) =>
    json[key] ?? (json['upscaling'] == 'off' ? null : json['upscaling']);

/// "Upscaling quality": how a video smaller than the window is enlarged.
enum VideoUpscaling {
  /// mpv's default filters, as Chudder always had.
  off,

  /// mpv's own sharper filter: little GPU time.
  sharp,

  /// A trained upscaler shader, one for film and one for animation.
  best;

  String label(BuildContext context) => switch (this) {
        VideoUpscaling.off => context.localized.off,
        VideoUpscaling.sharp => context.localized.upscalingSharp,
        VideoUpscaling.best => context.localized.upscalingBest,
      };

  /// The tier after this one, round from Best to Off: what the shortcut
  /// steps to.
  VideoUpscaling get next => values[(index + 1) % values.length];
}

/// What [VideoUpscaling.best] tunes its shader for: the item's genres decide
/// by themselves, or the person does, for the film playing.
enum UpscalingContent {
  auto,
  film,
  animation;

  String label(BuildContext context) => switch (this) {
        UpscalingContent.auto => context.localized.upscalingContentAuto,
        UpscalingContent.film => context.localized.upscalingContentFilm,
        UpscalingContent.animation => context.localized.upscalingContentAnimation,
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
  daylight(800);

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
          // U for upscaling; mpv and VLC have nothing on it.
          VideoHotKeys.cycleUpscaling => KeyCombination(key: LogicalKeyboardKey.keyU),
          VideoHotKeys.exit => KeyCombination(key: LogicalKeyboardKey.escape),
        },
    };
