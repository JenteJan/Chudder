// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'video_player_settings.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_VideoPlayerSettingsModel _$VideoPlayerSettingsModelFromJson(
  Map<String, dynamic> json,
) => _VideoPlayerSettingsModel(
  pictureSize: $enumDecodeNullable(
    _$PictureSizeEnumMap,
    readPictureSize(json, 'pictureSize'),
    unknownValue: JsonKey.nullForUndefinedEnumValue,
  ),
  cameraArea: readCameraArea(json, 'cameraArea') as bool? ?? false,
  hardwareAccel: json['hardwareAccel'] as bool? ?? true,
  allowSoftwareDecoding: json['allowSoftwareDecoding'] as bool?,
  useLibass: json['useLibass'] as bool? ?? false,
  enableTunneling: json['enableTunneling'] as bool? ?? false,
  bufferSize: (json['bufferSize'] as num?)?.toInt() ?? 32,
  playerOptions: $enumDecodeNullable(
    _$PlayerOptionsEnumMap,
    json['playerOptions'],
    unknownValue: JsonKey.nullForUndefinedEnumValue,
  ),
  internalVolume: (json['internalVolume'] as num?)?.toDouble() ?? 100,
  volumeLimit: (json['volumeLimit'] as num?)?.toDouble() ?? 100,
  allowedOrientations: (json['allowedOrientations'] as List<dynamic>?)
      ?.map((e) => $enumDecode(_$DeviceOrientationEnumMap, e))
      .toSet(),
  nextVideoType:
      $enumDecodeNullable(_$AutoNextTypeEnumMap, json['nextVideoType']) ??
      AutoNextType.smart,
  recommendNextItem: json['recommendNextItem'] as bool? ?? true,
  stillWatchingPrompt: json['stillWatchingPrompt'] as bool? ?? false,
  stillWatchingEpisodes: (json['stillWatchingEpisodes'] as num?)?.toInt() ?? 3,
  maxHomeBitrate:
      $enumDecodeNullable(_$BitrateEnumMap, json['maxHomeBitrate']) ??
      Bitrate.original,
  maxInternetBitrate:
      $enumDecodeNullable(_$BitrateEnumMap, json['maxInternetBitrate']) ??
      Bitrate.original,
  adaptiveQuality: json['adaptiveQuality'] as bool? ?? true,
  audioDevice: json['audioDevice'] as String?,
  segmentSkipSettings:
      (json['segmentSkipSettings'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(
          $enumDecode(_$MediaSegmentTypeEnumMap, k),
          $enumDecode(_$SegmentSkipEnumMap, e),
        ),
      ) ??
      defaultSegmentSkipValues,
  hotKeys:
      (json['hotKeys'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(
          $enumDecode(_$VideoHotKeysEnumMap, k),
          KeyCombination.fromJson(e as Map<String, dynamic>),
        ),
      ) ??
      const {},
  screensaver:
      $enumDecodeNullable(_$ScreensaverEnumMap, json['screensaver']) ??
      Screensaver.logo,
  enableSpeedBoost: json['enableSpeedBoost'] as bool? ?? false,
  speedBoostRate: (json['speedBoostRate'] as num?)?.toDouble() ?? 2.0,
  enableDoubleTapSeek: json['enableDoubleTapSeek'] as bool? ?? true,
  hdrVideo: json['hdrVideo'] as bool? ?? true,
  hdrBrightness:
      $enumDecodeNullable(_$HdrBrightnessEnumMap, json['hdrBrightness']) ??
      HdrBrightness.asMastered,
  debanding: json['debanding'] as bool? ?? false,
  upscaling:
      $enumDecodeNullable(
        _$VideoUpscalingEnumMap,
        _readUpscaling(json, 'upscalingQuality'),
        unknownValue: VideoUpscaling.sharp,
      ) ??
      VideoUpscaling.sharp,
  compatibilityRenderer: json['compatibilityRenderer'] as bool? ?? false,
  enableEdgeGestures: json['enableEdgeGestures'] as bool? ?? true,
  enablePictureInPicture: json['enablePictureInPicture'] as bool? ?? true,
  playVideoInBackground: json['playVideoInBackground'] as bool? ?? false,
  enableReplayGain: json['enableReplayGain'] as bool? ?? true,
  replayGainVolumeLevel:
      $enumDecodeNullable(
        _$ReplayGainVolumeLevelEnumMap,
        json['replayGainVolumeLevel'],
      ) ??
      ReplayGainVolumeLevel.quiet,
  enablePlayPauseFade: json['enablePlayPauseFade'] as bool? ?? true,
  enableCrossfade: json['enableCrossfade'] as bool? ?? true,
  crossfadeDurationMs: (json['crossfadeDurationMs'] as num?)?.toInt() ?? 400,
  ambientBlur: json['ambientBlur'] as bool? ?? false,
  minimizedVideoAsWindow: json['minimizedVideoAsWindow'] as bool? ?? true,
  subtitleDelayStepMs: (json['subtitleDelayStepMs'] as num?)?.toInt() ?? 50,
  matchRefreshRate: json['matchRefreshRate'] as bool? ?? true,
  allowRemoteControl: json['allowRemoteControl'] as bool? ?? true,
  audioPassthrough: json['audioPassthrough'] as bool? ?? false,
  passthroughFormats:
      (json['passthroughFormats'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const ['ac3', 'eac3', 'dts'],
  surroundVolume:
      $enumDecodeNullable(
        _$SurroundVolumeEnumMap,
        json['surroundVolume'],
        unknownValue: SurroundVolume.chudder,
      ) ??
      SurroundVolume.chudder,
  nightMode: json['nightMode'] as bool? ?? false,
  dialogueBoost:
      $enumDecodeNullable(
        _$DialogueBoostEnumMap,
        json['dialogueBoost'],
        unknownValue: DialogueBoost.off,
      ) ??
      DialogueBoost.off,
  matchFilmLoudness: json['matchFilmLoudness'] as bool? ?? false,
  audioDelays:
      (json['audioDelays'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, (e as num).toInt()),
      ) ??
      const {},
);

Map<String, dynamic> _$VideoPlayerSettingsModelToJson(
  _VideoPlayerSettingsModel instance,
) => <String, dynamic>{
  'pictureSize': _$PictureSizeEnumMap[instance.pictureSize],
  'cameraArea': instance.cameraArea,
  'hardwareAccel': instance.hardwareAccel,
  'allowSoftwareDecoding': instance.allowSoftwareDecoding,
  'useLibass': instance.useLibass,
  'enableTunneling': instance.enableTunneling,
  'bufferSize': instance.bufferSize,
  'playerOptions': _$PlayerOptionsEnumMap[instance.playerOptions],
  'internalVolume': instance.internalVolume,
  'volumeLimit': instance.volumeLimit,
  'allowedOrientations': instance.allowedOrientations
      ?.map((e) => _$DeviceOrientationEnumMap[e]!)
      .toList(),
  'nextVideoType': _$AutoNextTypeEnumMap[instance.nextVideoType]!,
  'recommendNextItem': instance.recommendNextItem,
  'stillWatchingPrompt': instance.stillWatchingPrompt,
  'stillWatchingEpisodes': instance.stillWatchingEpisodes,
  'maxHomeBitrate': _$BitrateEnumMap[instance.maxHomeBitrate]!,
  'maxInternetBitrate': _$BitrateEnumMap[instance.maxInternetBitrate]!,
  'adaptiveQuality': instance.adaptiveQuality,
  'audioDevice': instance.audioDevice,
  'segmentSkipSettings': instance.segmentSkipSettings.map(
    (k, e) => MapEntry(_$MediaSegmentTypeEnumMap[k]!, _$SegmentSkipEnumMap[e]!),
  ),
  'hotKeys': instance.hotKeys.map(
    (k, e) => MapEntry(_$VideoHotKeysEnumMap[k]!, e),
  ),
  'screensaver': _$ScreensaverEnumMap[instance.screensaver]!,
  'enableSpeedBoost': instance.enableSpeedBoost,
  'speedBoostRate': instance.speedBoostRate,
  'enableDoubleTapSeek': instance.enableDoubleTapSeek,
  'hdrVideo': instance.hdrVideo,
  'hdrBrightness': _$HdrBrightnessEnumMap[instance.hdrBrightness]!,
  'debanding': instance.debanding,
  'upscalingQuality': _$VideoUpscalingEnumMap[instance.upscaling]!,
  'compatibilityRenderer': instance.compatibilityRenderer,
  'enableEdgeGestures': instance.enableEdgeGestures,
  'enablePictureInPicture': instance.enablePictureInPicture,
  'playVideoInBackground': instance.playVideoInBackground,
  'enableReplayGain': instance.enableReplayGain,
  'replayGainVolumeLevel':
      _$ReplayGainVolumeLevelEnumMap[instance.replayGainVolumeLevel]!,
  'enablePlayPauseFade': instance.enablePlayPauseFade,
  'enableCrossfade': instance.enableCrossfade,
  'crossfadeDurationMs': instance.crossfadeDurationMs,
  'ambientBlur': instance.ambientBlur,
  'minimizedVideoAsWindow': instance.minimizedVideoAsWindow,
  'subtitleDelayStepMs': instance.subtitleDelayStepMs,
  'matchRefreshRate': instance.matchRefreshRate,
  'allowRemoteControl': instance.allowRemoteControl,
  'audioPassthrough': instance.audioPassthrough,
  'passthroughFormats': instance.passthroughFormats,
  'surroundVolume': _$SurroundVolumeEnumMap[instance.surroundVolume]!,
  'nightMode': instance.nightMode,
  'dialogueBoost': _$DialogueBoostEnumMap[instance.dialogueBoost]!,
  'matchFilmLoudness': instance.matchFilmLoudness,
  'audioDelays': instance.audioDelays,
};

const _$PictureSizeEnumMap = {
  PictureSize.automatic: 'automatic',
  PictureSize.whole: 'whole',
  PictureSize.fill: 'fill',
  PictureSize.stretch: 'stretch',
};

const _$PlayerOptionsEnumMap = {
  PlayerOptions.libMPV: 'libMPV',
  PlayerOptions.nativePlayer: 'nativePlayer',
};

const _$DeviceOrientationEnumMap = {
  DeviceOrientation.portraitUp: 'portraitUp',
  DeviceOrientation.landscapeLeft: 'landscapeLeft',
  DeviceOrientation.portraitDown: 'portraitDown',
  DeviceOrientation.landscapeRight: 'landscapeRight',
};

const _$AutoNextTypeEnumMap = {
  AutoNextType.off: 'off',
  AutoNextType.smart: 'smart',
  AutoNextType.static: 'static',
};

const _$BitrateEnumMap = {
  Bitrate.original: 'original',
  Bitrate.auto: 'auto',
  Bitrate.b120Mbps: 'b120Mbps',
  Bitrate.b80Mbps: 'b80Mbps',
  Bitrate.b60Mbps: 'b60Mbps',
  Bitrate.b40Mbps: 'b40Mbps',
  Bitrate.b20Mbps: 'b20Mbps',
  Bitrate.b15Mbps: 'b15Mbps',
  Bitrate.b10Mbps: 'b10Mbps',
  Bitrate.b8Mbps: 'b8Mbps',
  Bitrate.b6Mbps: 'b6Mbps',
  Bitrate.b4Mbps: 'b4Mbps',
  Bitrate.b3Mbps: 'b3Mbps',
  Bitrate.b1_5Mbps: 'b1_5Mbps',
  Bitrate.b720Kbps: 'b720Kbps',
  Bitrate.b420Kbps: 'b420Kbps',
};

const _$SegmentSkipEnumMap = {
  SegmentSkip.none: 'none',
  SegmentSkip.askToSkip: 'askToSkip',
  SegmentSkip.skipOnce: 'skipOnce',
  SegmentSkip.skip: 'skip',
};

const _$MediaSegmentTypeEnumMap = {
  MediaSegmentType.unknown: 'unknown',
  MediaSegmentType.commercial: 'commercial',
  MediaSegmentType.preview: 'preview',
  MediaSegmentType.recap: 'recap',
  MediaSegmentType.outro: 'outro',
  MediaSegmentType.intro: 'intro',
};

const _$VideoHotKeysEnumMap = {
  VideoHotKeys.playPause: 'playPause',
  VideoHotKeys.seekForward: 'seekForward',
  VideoHotKeys.seekBack: 'seekBack',
  VideoHotKeys.seekForwardInstant: 'seekForwardInstant',
  VideoHotKeys.seekBackInstant: 'seekBackInstant',
  VideoHotKeys.stepForward: 'stepForward',
  VideoHotKeys.stepBack: 'stepBack',
  VideoHotKeys.mute: 'mute',
  VideoHotKeys.volumeUp: 'volumeUp',
  VideoHotKeys.volumeDown: 'volumeDown',
  VideoHotKeys.speedUp: 'speedUp',
  VideoHotKeys.speedDown: 'speedDown',
  VideoHotKeys.nextVideo: 'nextVideo',
  VideoHotKeys.prevVideo: 'prevVideo',
  VideoHotKeys.nextChapter: 'nextChapter',
  VideoHotKeys.prevChapter: 'prevChapter',
  VideoHotKeys.fullScreen: 'fullScreen',
  VideoHotKeys.skipMediaSegment: 'skipMediaSegment',
  VideoHotKeys.takeScreenshot: 'takeScreenshot',
  VideoHotKeys.takeScreenshotClean: 'takeScreenshotClean',
  VideoHotKeys.toggleSubtitles: 'toggleSubtitles',
  VideoHotKeys.subtitlesEarlier: 'subtitlesEarlier',
  VideoHotKeys.subtitlesLater: 'subtitlesLater',
  VideoHotKeys.cycleUpscaling: 'cycleUpscaling',
  VideoHotKeys.exit: 'exit',
};

const _$ScreensaverEnumMap = {
  Screensaver.disabled: 'disabled',
  Screensaver.dvd: 'dvd',
  Screensaver.logo: 'logo',
  Screensaver.time: 'time',
  Screensaver.black: 'black',
};

const _$HdrBrightnessEnumMap = {
  HdrBrightness.asMastered: 'asMastered',
  HdrBrightness.brighter: 'brighter',
  HdrBrightness.muchBrighter: 'muchBrighter',
  HdrBrightness.daylight: 'daylight',
};

const _$VideoUpscalingEnumMap = {
  VideoUpscaling.off: 'off',
  VideoUpscaling.sharp: 'sharp',
  VideoUpscaling.best: 'best',
};

const _$ReplayGainVolumeLevelEnumMap = {
  ReplayGainVolumeLevel.quiet: 'quiet',
  ReplayGainVolumeLevel.normal: 'normal',
  ReplayGainVolumeLevel.loud: 'loud',
};

const _$SurroundVolumeEnumMap = {
  SurroundVolume.chudder: 'chudder',
  SurroundVolume.device: 'device',
};

const _$DialogueBoostEnumMap = {
  DialogueBoost.off: 'off',
  DialogueBoost.low: 'low',
  DialogueBoost.high: 'high',
};
