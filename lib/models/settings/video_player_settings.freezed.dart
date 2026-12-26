// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'video_player_settings.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$VideoPlayerSettingsModel implements DiagnosticableTreeMixin {

/// How the film sits on the screen; null until one is picked (see
/// [wantedPictureSize]).
@JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue) PictureSize? get pictureSize;/// Whether the picture may use the room around the camera and the rounded
/// corners, with the screen on its side. Only where it may be: how it is
/// scaled is [pictureSize]'s.
@JsonKey(readValue: readCameraArea) bool get cameraArea; bool get hardwareAccel;/// Films the hardware cannot decode still played directly, decoded on the
/// processor; null for this kind of device's default (see
/// [softwareDecodingAllowed]).
 bool? get allowSoftwareDecoding; bool get useLibass; bool get enableTunneling;/// mpv's own buffer, in megabytes (see LibMPV).
 int get bufferSize;@JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) PlayerOptions? get playerOptions; double get internalVolume;/// How far the volume goes, 100 to [boostedVolumeMax]: past 100 the
/// player amplifies, where it can (mpv on a desktop).
 double get volumeLimit; Set<DeviceOrientation>? get allowedOrientations; AutoNextType get nextVideoType;/// Offer a similar unwatched film or show at the end when nothing is
/// queued behind the item - a film, or a show's last episode.
 bool get recommendNextItem;/// Ask "Are you still watching?" before the next episode once
/// [stillWatchingEpisodes] played in a row with nothing pressed, or after
/// two and a half hours of nothing pressed; no answer stops playback.
 bool get stillWatchingPrompt; int get stillWatchingEpisodes; Bitrate get maxHomeBitrate; Bitrate get maxInternetBitrate;/// Steps a stream that keeps stalling down a quality, and back up once
/// the network recovers (see AdaptiveQualityJudge). A film played as it
/// is from a server on this network is never touched.
 bool get adaptiveQuality;/// The sound device mpv plays on, by mpv's name for it; none is
/// "automatic" (see [audioOutputToUse]).
 String? get audioDevice; Map<MediaSegmentType, SegmentSkip> get segmentSkipSettings; Map<VideoHotKeys, KeyCombination> get hotKeys; Screensaver get screensaver; bool get enableSpeedBoost; double get speedBoostRate; bool get enableDoubleTapSeek;/// HDR films in HDR on a display with HDR on (Windows). Off, they are
/// tone-mapped to SDR as on a display without HDR, and the window stays
/// SDR.
 bool get hdrVideo;/// Where an HDR film's paper white is drawn: as mastered, or brighter for
/// a bright room. Only used while the picture is in HDR.
 HdrBrightness get hdrBrightness;/// mpv smooths out the steps (banding) that compression leaves in dark
/// areas and skies. Costs GPU time and softens fine grain a little.
 bool get debanding;/// How mpv enlarges a video smaller than the window, on Windows (see
/// mpvScalingOptions). Stepped down for a film the graphics card cannot
/// keep up with (see UpscalingGuard).
@JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp) VideoUpscaling get upscaling;/// mpv draws with its older renderer, gpu, instead of gpu-next (Windows;
/// see [mpvRenderer]). A way back for a graphics card or driver that
/// shows a problem with gpu-next.
 bool get compatibilityRenderer; bool get enableEdgeGestures; bool get enablePictureInPicture;/// Whether a video carries on with its sound once the app is left or the
/// screen goes off. Off, it pauses at that moment, so the progress is
/// where the person stopped watching. Music always carries on.
 bool get playVideoInBackground; bool get enableReplayGain; ReplayGainVolumeLevel get replayGainVolumeLevel; bool get enablePlayPauseFade; bool get enableCrossfade; int get crossfadeDurationMs; bool get ambientBlur;/// Minimized video floats in its own small window instead of the
/// bottom player bar. The bar is still used for anything without a
/// picture to show (audio, casting).
 bool get minimizedVideoAsWindow;/// How far one press of the subtitle timing keys or buttons moves the
/// lines, in milliseconds. VLC's 50 by default.
 int get subtitleDelayStepMs;/// On a television, the screen switches to the film's own refresh rate
/// while it plays (see DisplayModeMatch on the Android side).
 bool get matchRefreshRate;/// Other Jellyfin apps of the account may play on this one and control
/// it (see remoteControllableProvider). Off, it tells the server it takes
/// nothing, as incognito does.
 bool get allowRemoteControl;/// Surround formats sent to the receiver as they are (mpv's audio-spdif),
/// for the receiver to decode: Atmos and DTS:X only survive that way.
 bool get audioPassthrough;/// Which of them, as mpv names them: ac3, eac3, dts, dts-hd, truehd.
 List<String> get passthroughFormats;/// Who turns such a passed-through sound up and down (see
/// PassthroughVolume).
@JsonKey(unknownEnumValue: SurroundVolume.chudder) SurroundVolume get surroundVolume;/// "Reduce loud sounds": the loud parts of a film brought closer to the
/// quiet ones (see mpvSoundFor), for late evenings.
 bool get nightMode;/// The voices lifted over music and effects (see mpvSoundFor).
@JsonKey(unknownEnumValue: DialogueBoost.off) DialogueBoost get dialogueBoost;/// Films played at the loudness the server measured for them
/// (NormalizationGain), so one is not much louder than the next. Off by
/// default: Jellyfin measures music only, and films rarely carry it.
 bool get matchFilmLoudness;/// The sound moved against the picture, in milliseconds (later when
/// positive), for each output by its key (see audioDelayOutput): a TV
/// over HDMI and a Bluetooth headset each lag their own amount.
 Map<String, int> get audioDelays;
/// Create a copy of VideoPlayerSettingsModel
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$VideoPlayerSettingsModelCopyWith<VideoPlayerSettingsModel> get copyWith => _$VideoPlayerSettingsModelCopyWithImpl<VideoPlayerSettingsModel>(this as VideoPlayerSettingsModel, _$identity);

  /// Serializes this VideoPlayerSettingsModel to a JSON map.
  Map<String, dynamic> toJson();

@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as VideoPlayerSettingsModel;
  properties
    ..add(DiagnosticsProperty('type', 'VideoPlayerSettingsModel'))
    ..add(DiagnosticsProperty('pictureSize', _this.pictureSize))..add(DiagnosticsProperty('cameraArea', _this.cameraArea))..add(DiagnosticsProperty('hardwareAccel', _this.hardwareAccel))..add(DiagnosticsProperty('allowSoftwareDecoding', _this.allowSoftwareDecoding))..add(DiagnosticsProperty('useLibass', _this.useLibass))..add(DiagnosticsProperty('enableTunneling', _this.enableTunneling))..add(DiagnosticsProperty('bufferSize', _this.bufferSize))..add(DiagnosticsProperty('playerOptions', _this.playerOptions))..add(DiagnosticsProperty('internalVolume', _this.internalVolume))..add(DiagnosticsProperty('volumeLimit', _this.volumeLimit))..add(DiagnosticsProperty('allowedOrientations', _this.allowedOrientations))..add(DiagnosticsProperty('nextVideoType', _this.nextVideoType))..add(DiagnosticsProperty('recommendNextItem', _this.recommendNextItem))..add(DiagnosticsProperty('stillWatchingPrompt', _this.stillWatchingPrompt))..add(DiagnosticsProperty('stillWatchingEpisodes', _this.stillWatchingEpisodes))..add(DiagnosticsProperty('maxHomeBitrate', _this.maxHomeBitrate))..add(DiagnosticsProperty('maxInternetBitrate', _this.maxInternetBitrate))..add(DiagnosticsProperty('adaptiveQuality', _this.adaptiveQuality))..add(DiagnosticsProperty('audioDevice', _this.audioDevice))..add(DiagnosticsProperty('segmentSkipSettings', _this.segmentSkipSettings))..add(DiagnosticsProperty('hotKeys', _this.hotKeys))..add(DiagnosticsProperty('screensaver', _this.screensaver))..add(DiagnosticsProperty('enableSpeedBoost', _this.enableSpeedBoost))..add(DiagnosticsProperty('speedBoostRate', _this.speedBoostRate))..add(DiagnosticsProperty('enableDoubleTapSeek', _this.enableDoubleTapSeek))..add(DiagnosticsProperty('hdrVideo', _this.hdrVideo))..add(DiagnosticsProperty('hdrBrightness', _this.hdrBrightness))..add(DiagnosticsProperty('debanding', _this.debanding))..add(DiagnosticsProperty('upscaling', _this.upscaling))..add(DiagnosticsProperty('compatibilityRenderer', _this.compatibilityRenderer))..add(DiagnosticsProperty('enableEdgeGestures', _this.enableEdgeGestures))..add(DiagnosticsProperty('enablePictureInPicture', _this.enablePictureInPicture))..add(DiagnosticsProperty('playVideoInBackground', _this.playVideoInBackground))..add(DiagnosticsProperty('enableReplayGain', _this.enableReplayGain))..add(DiagnosticsProperty('replayGainVolumeLevel', _this.replayGainVolumeLevel))..add(DiagnosticsProperty('enablePlayPauseFade', _this.enablePlayPauseFade))..add(DiagnosticsProperty('enableCrossfade', _this.enableCrossfade))..add(DiagnosticsProperty('crossfadeDurationMs', _this.crossfadeDurationMs))..add(DiagnosticsProperty('ambientBlur', _this.ambientBlur))..add(DiagnosticsProperty('minimizedVideoAsWindow', _this.minimizedVideoAsWindow))..add(DiagnosticsProperty('subtitleDelayStepMs', _this.subtitleDelayStepMs))..add(DiagnosticsProperty('matchRefreshRate', _this.matchRefreshRate))..add(DiagnosticsProperty('allowRemoteControl', _this.allowRemoteControl))..add(DiagnosticsProperty('audioPassthrough', _this.audioPassthrough))..add(DiagnosticsProperty('passthroughFormats', _this.passthroughFormats))..add(DiagnosticsProperty('surroundVolume', _this.surroundVolume))..add(DiagnosticsProperty('nightMode', _this.nightMode))..add(DiagnosticsProperty('dialogueBoost', _this.dialogueBoost))..add(DiagnosticsProperty('matchFilmLoudness', _this.matchFilmLoudness))..add(DiagnosticsProperty('audioDelays', _this.audioDelays));
}



@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as VideoPlayerSettingsModel;
  return 'VideoPlayerSettingsModel(pictureSize: ${_this.pictureSize}, cameraArea: ${_this.cameraArea}, hardwareAccel: ${_this.hardwareAccel}, allowSoftwareDecoding: ${_this.allowSoftwareDecoding}, useLibass: ${_this.useLibass}, enableTunneling: ${_this.enableTunneling}, bufferSize: ${_this.bufferSize}, playerOptions: ${_this.playerOptions}, internalVolume: ${_this.internalVolume}, volumeLimit: ${_this.volumeLimit}, allowedOrientations: ${_this.allowedOrientations}, nextVideoType: ${_this.nextVideoType}, recommendNextItem: ${_this.recommendNextItem}, stillWatchingPrompt: ${_this.stillWatchingPrompt}, stillWatchingEpisodes: ${_this.stillWatchingEpisodes}, maxHomeBitrate: ${_this.maxHomeBitrate}, maxInternetBitrate: ${_this.maxInternetBitrate}, adaptiveQuality: ${_this.adaptiveQuality}, audioDevice: ${_this.audioDevice}, segmentSkipSettings: ${_this.segmentSkipSettings}, hotKeys: ${_this.hotKeys}, screensaver: ${_this.screensaver}, enableSpeedBoost: ${_this.enableSpeedBoost}, speedBoostRate: ${_this.speedBoostRate}, enableDoubleTapSeek: ${_this.enableDoubleTapSeek}, hdrVideo: ${_this.hdrVideo}, hdrBrightness: ${_this.hdrBrightness}, debanding: ${_this.debanding}, upscaling: ${_this.upscaling}, compatibilityRenderer: ${_this.compatibilityRenderer}, enableEdgeGestures: ${_this.enableEdgeGestures}, enablePictureInPicture: ${_this.enablePictureInPicture}, playVideoInBackground: ${_this.playVideoInBackground}, enableReplayGain: ${_this.enableReplayGain}, replayGainVolumeLevel: ${_this.replayGainVolumeLevel}, enablePlayPauseFade: ${_this.enablePlayPauseFade}, enableCrossfade: ${_this.enableCrossfade}, crossfadeDurationMs: ${_this.crossfadeDurationMs}, ambientBlur: ${_this.ambientBlur}, minimizedVideoAsWindow: ${_this.minimizedVideoAsWindow}, subtitleDelayStepMs: ${_this.subtitleDelayStepMs}, matchRefreshRate: ${_this.matchRefreshRate}, allowRemoteControl: ${_this.allowRemoteControl}, audioPassthrough: ${_this.audioPassthrough}, passthroughFormats: ${_this.passthroughFormats}, surroundVolume: ${_this.surroundVolume}, nightMode: ${_this.nightMode}, dialogueBoost: ${_this.dialogueBoost}, matchFilmLoudness: ${_this.matchFilmLoudness}, audioDelays: ${_this.audioDelays})';
}


}

/// @nodoc
abstract mixin class $VideoPlayerSettingsModelCopyWith<$Res>  {
  factory $VideoPlayerSettingsModelCopyWith(VideoPlayerSettingsModel value, $Res Function(VideoPlayerSettingsModel) _then) = _$VideoPlayerSettingsModelCopyWithImpl;
@useResult
$Res call({
@JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue) PictureSize? pictureSize,@JsonKey(readValue: readCameraArea) bool cameraArea, bool hardwareAccel, bool? allowSoftwareDecoding, bool useLibass, bool enableTunneling, int bufferSize,@JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) PlayerOptions? playerOptions, double internalVolume, double volumeLimit, Set<DeviceOrientation>? allowedOrientations, AutoNextType nextVideoType, bool recommendNextItem, bool stillWatchingPrompt, int stillWatchingEpisodes, Bitrate maxHomeBitrate, Bitrate maxInternetBitrate, bool adaptiveQuality, String? audioDevice, Map<MediaSegmentType, SegmentSkip> segmentSkipSettings, Map<VideoHotKeys, KeyCombination> hotKeys, Screensaver screensaver, bool enableSpeedBoost, double speedBoostRate, bool enableDoubleTapSeek, bool hdrVideo, HdrBrightness hdrBrightness, bool debanding,@JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp) VideoUpscaling upscaling, bool compatibilityRenderer, bool enableEdgeGestures, bool enablePictureInPicture, bool playVideoInBackground, bool enableReplayGain, ReplayGainVolumeLevel replayGainVolumeLevel, bool enablePlayPauseFade, bool enableCrossfade, int crossfadeDurationMs, bool ambientBlur, bool minimizedVideoAsWindow, int subtitleDelayStepMs, bool matchRefreshRate, bool allowRemoteControl, bool audioPassthrough, List<String> passthroughFormats,@JsonKey(unknownEnumValue: SurroundVolume.chudder) SurroundVolume surroundVolume, bool nightMode,@JsonKey(unknownEnumValue: DialogueBoost.off) DialogueBoost dialogueBoost, bool matchFilmLoudness, Map<String, int> audioDelays
});




}
/// @nodoc
class _$VideoPlayerSettingsModelCopyWithImpl<$Res>
    implements $VideoPlayerSettingsModelCopyWith<$Res> {
  _$VideoPlayerSettingsModelCopyWithImpl(this._self, this._then);

  final VideoPlayerSettingsModel _self;
  final $Res Function(VideoPlayerSettingsModel) _then;

/// Create a copy of VideoPlayerSettingsModel
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? pictureSize = freezed,Object? cameraArea = null,Object? hardwareAccel = null,Object? allowSoftwareDecoding = freezed,Object? useLibass = null,Object? enableTunneling = null,Object? bufferSize = null,Object? playerOptions = freezed,Object? internalVolume = null,Object? volumeLimit = null,Object? allowedOrientations = freezed,Object? nextVideoType = null,Object? recommendNextItem = null,Object? stillWatchingPrompt = null,Object? stillWatchingEpisodes = null,Object? maxHomeBitrate = null,Object? maxInternetBitrate = null,Object? adaptiveQuality = null,Object? audioDevice = freezed,Object? segmentSkipSettings = null,Object? hotKeys = null,Object? screensaver = null,Object? enableSpeedBoost = null,Object? speedBoostRate = null,Object? enableDoubleTapSeek = null,Object? hdrVideo = null,Object? hdrBrightness = null,Object? debanding = null,Object? upscaling = null,Object? compatibilityRenderer = null,Object? enableEdgeGestures = null,Object? enablePictureInPicture = null,Object? playVideoInBackground = null,Object? enableReplayGain = null,Object? replayGainVolumeLevel = null,Object? enablePlayPauseFade = null,Object? enableCrossfade = null,Object? crossfadeDurationMs = null,Object? ambientBlur = null,Object? minimizedVideoAsWindow = null,Object? subtitleDelayStepMs = null,Object? matchRefreshRate = null,Object? allowRemoteControl = null,Object? audioPassthrough = null,Object? passthroughFormats = null,Object? surroundVolume = null,Object? nightMode = null,Object? dialogueBoost = null,Object? matchFilmLoudness = null,Object? audioDelays = null,}) {
  return _then(VideoPlayerSettingsModel(
pictureSize: freezed == pictureSize ? _self.pictureSize : pictureSize // ignore: cast_nullable_to_non_nullable
as PictureSize?,cameraArea: null == cameraArea ? _self.cameraArea : cameraArea // ignore: cast_nullable_to_non_nullable
as bool,hardwareAccel: null == hardwareAccel ? _self.hardwareAccel : hardwareAccel // ignore: cast_nullable_to_non_nullable
as bool,allowSoftwareDecoding: freezed == allowSoftwareDecoding ? _self.allowSoftwareDecoding : allowSoftwareDecoding // ignore: cast_nullable_to_non_nullable
as bool?,useLibass: null == useLibass ? _self.useLibass : useLibass // ignore: cast_nullable_to_non_nullable
as bool,enableTunneling: null == enableTunneling ? _self.enableTunneling : enableTunneling // ignore: cast_nullable_to_non_nullable
as bool,bufferSize: null == bufferSize ? _self.bufferSize : bufferSize // ignore: cast_nullable_to_non_nullable
as int,playerOptions: freezed == playerOptions ? _self.playerOptions : playerOptions // ignore: cast_nullable_to_non_nullable
as PlayerOptions?,internalVolume: null == internalVolume ? _self.internalVolume : internalVolume // ignore: cast_nullable_to_non_nullable
as double,volumeLimit: null == volumeLimit ? _self.volumeLimit : volumeLimit // ignore: cast_nullable_to_non_nullable
as double,allowedOrientations: freezed == allowedOrientations ? _self.allowedOrientations : allowedOrientations // ignore: cast_nullable_to_non_nullable
as Set<DeviceOrientation>?,nextVideoType: null == nextVideoType ? _self.nextVideoType : nextVideoType // ignore: cast_nullable_to_non_nullable
as AutoNextType,recommendNextItem: null == recommendNextItem ? _self.recommendNextItem : recommendNextItem // ignore: cast_nullable_to_non_nullable
as bool,stillWatchingPrompt: null == stillWatchingPrompt ? _self.stillWatchingPrompt : stillWatchingPrompt // ignore: cast_nullable_to_non_nullable
as bool,stillWatchingEpisodes: null == stillWatchingEpisodes ? _self.stillWatchingEpisodes : stillWatchingEpisodes // ignore: cast_nullable_to_non_nullable
as int,maxHomeBitrate: null == maxHomeBitrate ? _self.maxHomeBitrate : maxHomeBitrate // ignore: cast_nullable_to_non_nullable
as Bitrate,maxInternetBitrate: null == maxInternetBitrate ? _self.maxInternetBitrate : maxInternetBitrate // ignore: cast_nullable_to_non_nullable
as Bitrate,adaptiveQuality: null == adaptiveQuality ? _self.adaptiveQuality : adaptiveQuality // ignore: cast_nullable_to_non_nullable
as bool,audioDevice: freezed == audioDevice ? _self.audioDevice : audioDevice // ignore: cast_nullable_to_non_nullable
as String?,segmentSkipSettings: null == segmentSkipSettings ? _self.segmentSkipSettings : segmentSkipSettings // ignore: cast_nullable_to_non_nullable
as Map<MediaSegmentType, SegmentSkip>,hotKeys: null == hotKeys ? _self.hotKeys : hotKeys // ignore: cast_nullable_to_non_nullable
as Map<VideoHotKeys, KeyCombination>,screensaver: null == screensaver ? _self.screensaver : screensaver // ignore: cast_nullable_to_non_nullable
as Screensaver,enableSpeedBoost: null == enableSpeedBoost ? _self.enableSpeedBoost : enableSpeedBoost // ignore: cast_nullable_to_non_nullable
as bool,speedBoostRate: null == speedBoostRate ? _self.speedBoostRate : speedBoostRate // ignore: cast_nullable_to_non_nullable
as double,enableDoubleTapSeek: null == enableDoubleTapSeek ? _self.enableDoubleTapSeek : enableDoubleTapSeek // ignore: cast_nullable_to_non_nullable
as bool,hdrVideo: null == hdrVideo ? _self.hdrVideo : hdrVideo // ignore: cast_nullable_to_non_nullable
as bool,hdrBrightness: null == hdrBrightness ? _self.hdrBrightness : hdrBrightness // ignore: cast_nullable_to_non_nullable
as HdrBrightness,debanding: null == debanding ? _self.debanding : debanding // ignore: cast_nullable_to_non_nullable
as bool,upscaling: null == upscaling ? _self.upscaling : upscaling // ignore: cast_nullable_to_non_nullable
as VideoUpscaling,compatibilityRenderer: null == compatibilityRenderer ? _self.compatibilityRenderer : compatibilityRenderer // ignore: cast_nullable_to_non_nullable
as bool,enableEdgeGestures: null == enableEdgeGestures ? _self.enableEdgeGestures : enableEdgeGestures // ignore: cast_nullable_to_non_nullable
as bool,enablePictureInPicture: null == enablePictureInPicture ? _self.enablePictureInPicture : enablePictureInPicture // ignore: cast_nullable_to_non_nullable
as bool,playVideoInBackground: null == playVideoInBackground ? _self.playVideoInBackground : playVideoInBackground // ignore: cast_nullable_to_non_nullable
as bool,enableReplayGain: null == enableReplayGain ? _self.enableReplayGain : enableReplayGain // ignore: cast_nullable_to_non_nullable
as bool,replayGainVolumeLevel: null == replayGainVolumeLevel ? _self.replayGainVolumeLevel : replayGainVolumeLevel // ignore: cast_nullable_to_non_nullable
as ReplayGainVolumeLevel,enablePlayPauseFade: null == enablePlayPauseFade ? _self.enablePlayPauseFade : enablePlayPauseFade // ignore: cast_nullable_to_non_nullable
as bool,enableCrossfade: null == enableCrossfade ? _self.enableCrossfade : enableCrossfade // ignore: cast_nullable_to_non_nullable
as bool,crossfadeDurationMs: null == crossfadeDurationMs ? _self.crossfadeDurationMs : crossfadeDurationMs // ignore: cast_nullable_to_non_nullable
as int,ambientBlur: null == ambientBlur ? _self.ambientBlur : ambientBlur // ignore: cast_nullable_to_non_nullable
as bool,minimizedVideoAsWindow: null == minimizedVideoAsWindow ? _self.minimizedVideoAsWindow : minimizedVideoAsWindow // ignore: cast_nullable_to_non_nullable
as bool,subtitleDelayStepMs: null == subtitleDelayStepMs ? _self.subtitleDelayStepMs : subtitleDelayStepMs // ignore: cast_nullable_to_non_nullable
as int,matchRefreshRate: null == matchRefreshRate ? _self.matchRefreshRate : matchRefreshRate // ignore: cast_nullable_to_non_nullable
as bool,allowRemoteControl: null == allowRemoteControl ? _self.allowRemoteControl : allowRemoteControl // ignore: cast_nullable_to_non_nullable
as bool,audioPassthrough: null == audioPassthrough ? _self.audioPassthrough : audioPassthrough // ignore: cast_nullable_to_non_nullable
as bool,passthroughFormats: null == passthroughFormats ? _self.passthroughFormats : passthroughFormats // ignore: cast_nullable_to_non_nullable
as List<String>,surroundVolume: null == surroundVolume ? _self.surroundVolume : surroundVolume // ignore: cast_nullable_to_non_nullable
as SurroundVolume,nightMode: null == nightMode ? _self.nightMode : nightMode // ignore: cast_nullable_to_non_nullable
as bool,dialogueBoost: null == dialogueBoost ? _self.dialogueBoost : dialogueBoost // ignore: cast_nullable_to_non_nullable
as DialogueBoost,matchFilmLoudness: null == matchFilmLoudness ? _self.matchFilmLoudness : matchFilmLoudness // ignore: cast_nullable_to_non_nullable
as bool,audioDelays: null == audioDelays ? _self.audioDelays : audioDelays // ignore: cast_nullable_to_non_nullable
as Map<String, int>,
  ));
}

}


/// Adds pattern-matching-related methods to [VideoPlayerSettingsModel].
extension VideoPlayerSettingsModelPatterns on VideoPlayerSettingsModel {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _VideoPlayerSettingsModel value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _VideoPlayerSettingsModel() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _VideoPlayerSettingsModel value)  $default,){
final _that = this;
switch (_that) {
case _VideoPlayerSettingsModel():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _VideoPlayerSettingsModel value)?  $default,){
final _that = this;
switch (_that) {
case _VideoPlayerSettingsModel() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function(@JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  PictureSize? pictureSize, @JsonKey(readValue: readCameraArea)  bool cameraArea,  bool hardwareAccel,  bool? allowSoftwareDecoding,  bool useLibass,  bool enableTunneling,  int bufferSize, @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  PlayerOptions? playerOptions,  double internalVolume,  double volumeLimit,  Set<DeviceOrientation>? allowedOrientations,  AutoNextType nextVideoType,  bool recommendNextItem,  bool stillWatchingPrompt,  int stillWatchingEpisodes,  Bitrate maxHomeBitrate,  Bitrate maxInternetBitrate,  bool adaptiveQuality,  String? audioDevice,  Map<MediaSegmentType, SegmentSkip> segmentSkipSettings,  Map<VideoHotKeys, KeyCombination> hotKeys,  Screensaver screensaver,  bool enableSpeedBoost,  double speedBoostRate,  bool enableDoubleTapSeek,  bool hdrVideo,  HdrBrightness hdrBrightness,  bool debanding, @JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp)  VideoUpscaling upscaling,  bool compatibilityRenderer,  bool enableEdgeGestures,  bool enablePictureInPicture,  bool playVideoInBackground,  bool enableReplayGain,  ReplayGainVolumeLevel replayGainVolumeLevel,  bool enablePlayPauseFade,  bool enableCrossfade,  int crossfadeDurationMs,  bool ambientBlur,  bool minimizedVideoAsWindow,  int subtitleDelayStepMs,  bool matchRefreshRate,  bool allowRemoteControl,  bool audioPassthrough,  List<String> passthroughFormats, @JsonKey(unknownEnumValue: SurroundVolume.chudder)  SurroundVolume surroundVolume,  bool nightMode, @JsonKey(unknownEnumValue: DialogueBoost.off)  DialogueBoost dialogueBoost,  bool matchFilmLoudness,  Map<String, int> audioDelays)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _VideoPlayerSettingsModel() when $default != null:
return $default(_that.pictureSize,_that.cameraArea,_that.hardwareAccel,_that.allowSoftwareDecoding,_that.useLibass,_that.enableTunneling,_that.bufferSize,_that.playerOptions,_that.internalVolume,_that.volumeLimit,_that.allowedOrientations,_that.nextVideoType,_that.recommendNextItem,_that.stillWatchingPrompt,_that.stillWatchingEpisodes,_that.maxHomeBitrate,_that.maxInternetBitrate,_that.adaptiveQuality,_that.audioDevice,_that.segmentSkipSettings,_that.hotKeys,_that.screensaver,_that.enableSpeedBoost,_that.speedBoostRate,_that.enableDoubleTapSeek,_that.hdrVideo,_that.hdrBrightness,_that.debanding,_that.upscaling,_that.compatibilityRenderer,_that.enableEdgeGestures,_that.enablePictureInPicture,_that.playVideoInBackground,_that.enableReplayGain,_that.replayGainVolumeLevel,_that.enablePlayPauseFade,_that.enableCrossfade,_that.crossfadeDurationMs,_that.ambientBlur,_that.minimizedVideoAsWindow,_that.subtitleDelayStepMs,_that.matchRefreshRate,_that.allowRemoteControl,_that.audioPassthrough,_that.passthroughFormats,_that.surroundVolume,_that.nightMode,_that.dialogueBoost,_that.matchFilmLoudness,_that.audioDelays);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function(@JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  PictureSize? pictureSize, @JsonKey(readValue: readCameraArea)  bool cameraArea,  bool hardwareAccel,  bool? allowSoftwareDecoding,  bool useLibass,  bool enableTunneling,  int bufferSize, @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  PlayerOptions? playerOptions,  double internalVolume,  double volumeLimit,  Set<DeviceOrientation>? allowedOrientations,  AutoNextType nextVideoType,  bool recommendNextItem,  bool stillWatchingPrompt,  int stillWatchingEpisodes,  Bitrate maxHomeBitrate,  Bitrate maxInternetBitrate,  bool adaptiveQuality,  String? audioDevice,  Map<MediaSegmentType, SegmentSkip> segmentSkipSettings,  Map<VideoHotKeys, KeyCombination> hotKeys,  Screensaver screensaver,  bool enableSpeedBoost,  double speedBoostRate,  bool enableDoubleTapSeek,  bool hdrVideo,  HdrBrightness hdrBrightness,  bool debanding, @JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp)  VideoUpscaling upscaling,  bool compatibilityRenderer,  bool enableEdgeGestures,  bool enablePictureInPicture,  bool playVideoInBackground,  bool enableReplayGain,  ReplayGainVolumeLevel replayGainVolumeLevel,  bool enablePlayPauseFade,  bool enableCrossfade,  int crossfadeDurationMs,  bool ambientBlur,  bool minimizedVideoAsWindow,  int subtitleDelayStepMs,  bool matchRefreshRate,  bool allowRemoteControl,  bool audioPassthrough,  List<String> passthroughFormats, @JsonKey(unknownEnumValue: SurroundVolume.chudder)  SurroundVolume surroundVolume,  bool nightMode, @JsonKey(unknownEnumValue: DialogueBoost.off)  DialogueBoost dialogueBoost,  bool matchFilmLoudness,  Map<String, int> audioDelays)  $default,) {final _that = this;
switch (_that) {
case _VideoPlayerSettingsModel():
return $default(_that.pictureSize,_that.cameraArea,_that.hardwareAccel,_that.allowSoftwareDecoding,_that.useLibass,_that.enableTunneling,_that.bufferSize,_that.playerOptions,_that.internalVolume,_that.volumeLimit,_that.allowedOrientations,_that.nextVideoType,_that.recommendNextItem,_that.stillWatchingPrompt,_that.stillWatchingEpisodes,_that.maxHomeBitrate,_that.maxInternetBitrate,_that.adaptiveQuality,_that.audioDevice,_that.segmentSkipSettings,_that.hotKeys,_that.screensaver,_that.enableSpeedBoost,_that.speedBoostRate,_that.enableDoubleTapSeek,_that.hdrVideo,_that.hdrBrightness,_that.debanding,_that.upscaling,_that.compatibilityRenderer,_that.enableEdgeGestures,_that.enablePictureInPicture,_that.playVideoInBackground,_that.enableReplayGain,_that.replayGainVolumeLevel,_that.enablePlayPauseFade,_that.enableCrossfade,_that.crossfadeDurationMs,_that.ambientBlur,_that.minimizedVideoAsWindow,_that.subtitleDelayStepMs,_that.matchRefreshRate,_that.allowRemoteControl,_that.audioPassthrough,_that.passthroughFormats,_that.surroundVolume,_that.nightMode,_that.dialogueBoost,_that.matchFilmLoudness,_that.audioDelays);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function(@JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  PictureSize? pictureSize, @JsonKey(readValue: readCameraArea)  bool cameraArea,  bool hardwareAccel,  bool? allowSoftwareDecoding,  bool useLibass,  bool enableTunneling,  int bufferSize, @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)  PlayerOptions? playerOptions,  double internalVolume,  double volumeLimit,  Set<DeviceOrientation>? allowedOrientations,  AutoNextType nextVideoType,  bool recommendNextItem,  bool stillWatchingPrompt,  int stillWatchingEpisodes,  Bitrate maxHomeBitrate,  Bitrate maxInternetBitrate,  bool adaptiveQuality,  String? audioDevice,  Map<MediaSegmentType, SegmentSkip> segmentSkipSettings,  Map<VideoHotKeys, KeyCombination> hotKeys,  Screensaver screensaver,  bool enableSpeedBoost,  double speedBoostRate,  bool enableDoubleTapSeek,  bool hdrVideo,  HdrBrightness hdrBrightness,  bool debanding, @JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp)  VideoUpscaling upscaling,  bool compatibilityRenderer,  bool enableEdgeGestures,  bool enablePictureInPicture,  bool playVideoInBackground,  bool enableReplayGain,  ReplayGainVolumeLevel replayGainVolumeLevel,  bool enablePlayPauseFade,  bool enableCrossfade,  int crossfadeDurationMs,  bool ambientBlur,  bool minimizedVideoAsWindow,  int subtitleDelayStepMs,  bool matchRefreshRate,  bool allowRemoteControl,  bool audioPassthrough,  List<String> passthroughFormats, @JsonKey(unknownEnumValue: SurroundVolume.chudder)  SurroundVolume surroundVolume,  bool nightMode, @JsonKey(unknownEnumValue: DialogueBoost.off)  DialogueBoost dialogueBoost,  bool matchFilmLoudness,  Map<String, int> audioDelays)?  $default,) {final _that = this;
switch (_that) {
case _VideoPlayerSettingsModel() when $default != null:
return $default(_that.pictureSize,_that.cameraArea,_that.hardwareAccel,_that.allowSoftwareDecoding,_that.useLibass,_that.enableTunneling,_that.bufferSize,_that.playerOptions,_that.internalVolume,_that.volumeLimit,_that.allowedOrientations,_that.nextVideoType,_that.recommendNextItem,_that.stillWatchingPrompt,_that.stillWatchingEpisodes,_that.maxHomeBitrate,_that.maxInternetBitrate,_that.adaptiveQuality,_that.audioDevice,_that.segmentSkipSettings,_that.hotKeys,_that.screensaver,_that.enableSpeedBoost,_that.speedBoostRate,_that.enableDoubleTapSeek,_that.hdrVideo,_that.hdrBrightness,_that.debanding,_that.upscaling,_that.compatibilityRenderer,_that.enableEdgeGestures,_that.enablePictureInPicture,_that.playVideoInBackground,_that.enableReplayGain,_that.replayGainVolumeLevel,_that.enablePlayPauseFade,_that.enableCrossfade,_that.crossfadeDurationMs,_that.ambientBlur,_that.minimizedVideoAsWindow,_that.subtitleDelayStepMs,_that.matchRefreshRate,_that.allowRemoteControl,_that.audioPassthrough,_that.passthroughFormats,_that.surroundVolume,_that.nightMode,_that.dialogueBoost,_that.matchFilmLoudness,_that.audioDelays);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _VideoPlayerSettingsModel extends VideoPlayerSettingsModel with DiagnosticableTreeMixin {
   _VideoPlayerSettingsModel({@JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue) this.pictureSize, @JsonKey(readValue: readCameraArea) this.cameraArea = false, this.hardwareAccel = true, this.allowSoftwareDecoding, this.useLibass = false, this.enableTunneling = false, this.bufferSize = 32, @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) this.playerOptions, this.internalVolume = 100, this.volumeLimit = 100,  Set<DeviceOrientation>? allowedOrientations, this.nextVideoType = AutoNextType.smart, this.recommendNextItem = true, this.stillWatchingPrompt = false, this.stillWatchingEpisodes = 3, this.maxHomeBitrate = Bitrate.original, this.maxInternetBitrate = Bitrate.original, this.adaptiveQuality = true, this.audioDevice,  Map<MediaSegmentType, SegmentSkip> segmentSkipSettings = defaultSegmentSkipValues,  Map<VideoHotKeys, KeyCombination> hotKeys = const {}, this.screensaver = Screensaver.logo, this.enableSpeedBoost = false, this.speedBoostRate = 2.0, this.enableDoubleTapSeek = true, this.hdrVideo = true, this.hdrBrightness = HdrBrightness.asMastered, this.debanding = false, @JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp) this.upscaling = VideoUpscaling.sharp, this.compatibilityRenderer = false, this.enableEdgeGestures = true, this.enablePictureInPicture = true, this.playVideoInBackground = false, this.enableReplayGain = true, this.replayGainVolumeLevel = ReplayGainVolumeLevel.quiet, this.enablePlayPauseFade = true, this.enableCrossfade = true, this.crossfadeDurationMs = 400, this.ambientBlur = false, this.minimizedVideoAsWindow = true, this.subtitleDelayStepMs = 50, this.matchRefreshRate = true, this.allowRemoteControl = true, this.audioPassthrough = false,  List<String> passthroughFormats = const ['ac3', 'eac3', 'dts'], @JsonKey(unknownEnumValue: SurroundVolume.chudder) this.surroundVolume = SurroundVolume.chudder, this.nightMode = false, @JsonKey(unknownEnumValue: DialogueBoost.off) this.dialogueBoost = DialogueBoost.off, this.matchFilmLoudness = false,  Map<String, int> audioDelays = const {}}): _allowedOrientations = allowedOrientations,_segmentSkipSettings = segmentSkipSettings,_hotKeys = hotKeys,_passthroughFormats = passthroughFormats,_audioDelays = audioDelays,super._();
  factory _VideoPlayerSettingsModel.fromJson(Map<String, dynamic> json) => _$VideoPlayerSettingsModelFromJson(json);

/// How the film sits on the screen; null until one is picked (see
/// [wantedPictureSize]).
@override@JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue) final  PictureSize? pictureSize;
/// Whether the picture may use the room around the camera and the rounded
/// corners, with the screen on its side. Only where it may be: how it is
/// scaled is [pictureSize]'s.
@override@JsonKey(readValue: readCameraArea) final  bool cameraArea;
@override@JsonKey() final  bool hardwareAccel;
/// Films the hardware cannot decode still played directly, decoded on the
/// processor; null for this kind of device's default (see
/// [softwareDecodingAllowed]).
@override final  bool? allowSoftwareDecoding;
@override@JsonKey() final  bool useLibass;
@override@JsonKey() final  bool enableTunneling;
/// mpv's own buffer, in megabytes (see LibMPV).
@override@JsonKey() final  int bufferSize;
@override@JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) final  PlayerOptions? playerOptions;
@override@JsonKey() final  double internalVolume;
/// How far the volume goes, 100 to [boostedVolumeMax]: past 100 the
/// player amplifies, where it can (mpv on a desktop).
@override@JsonKey() final  double volumeLimit;
 final  Set<DeviceOrientation>? _allowedOrientations;
@override Set<DeviceOrientation>? get allowedOrientations {
  final value = _allowedOrientations;
  if (value == null) return null;
  if (_allowedOrientations is EqualUnmodifiableSetView) return _allowedOrientations;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableSetView(value);
}

@override@JsonKey() final  AutoNextType nextVideoType;
/// Offer a similar unwatched film or show at the end when nothing is
/// queued behind the item - a film, or a show's last episode.
@override@JsonKey() final  bool recommendNextItem;
/// Ask "Are you still watching?" before the next episode once
/// [stillWatchingEpisodes] played in a row with nothing pressed, or after
/// two and a half hours of nothing pressed; no answer stops playback.
@override@JsonKey() final  bool stillWatchingPrompt;
@override@JsonKey() final  int stillWatchingEpisodes;
@override@JsonKey() final  Bitrate maxHomeBitrate;
@override@JsonKey() final  Bitrate maxInternetBitrate;
/// Steps a stream that keeps stalling down a quality, and back up once
/// the network recovers (see AdaptiveQualityJudge). A film played as it
/// is from a server on this network is never touched.
@override@JsonKey() final  bool adaptiveQuality;
/// The sound device mpv plays on, by mpv's name for it; none is
/// "automatic" (see [audioOutputToUse]).
@override final  String? audioDevice;
 final  Map<MediaSegmentType, SegmentSkip> _segmentSkipSettings;
@override@JsonKey() Map<MediaSegmentType, SegmentSkip> get segmentSkipSettings {
  if (_segmentSkipSettings is EqualUnmodifiableMapView) return _segmentSkipSettings;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_segmentSkipSettings);
}

 final  Map<VideoHotKeys, KeyCombination> _hotKeys;
@override@JsonKey() Map<VideoHotKeys, KeyCombination> get hotKeys {
  if (_hotKeys is EqualUnmodifiableMapView) return _hotKeys;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_hotKeys);
}

@override@JsonKey() final  Screensaver screensaver;
@override@JsonKey() final  bool enableSpeedBoost;
@override@JsonKey() final  double speedBoostRate;
@override@JsonKey() final  bool enableDoubleTapSeek;
/// HDR films in HDR on a display with HDR on (Windows). Off, they are
/// tone-mapped to SDR as on a display without HDR, and the window stays
/// SDR.
@override@JsonKey() final  bool hdrVideo;
/// Where an HDR film's paper white is drawn: as mastered, or brighter for
/// a bright room. Only used while the picture is in HDR.
@override@JsonKey() final  HdrBrightness hdrBrightness;
/// mpv smooths out the steps (banding) that compression leaves in dark
/// areas and skies. Costs GPU time and softens fine grain a little.
@override@JsonKey() final  bool debanding;
/// How mpv enlarges a video smaller than the window, on Windows (see
/// mpvScalingOptions). Stepped down for a film the graphics card cannot
/// keep up with (see UpscalingGuard).
@override@JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp) final  VideoUpscaling upscaling;
/// mpv draws with its older renderer, gpu, instead of gpu-next (Windows;
/// see [mpvRenderer]). A way back for a graphics card or driver that
/// shows a problem with gpu-next.
@override@JsonKey() final  bool compatibilityRenderer;
@override@JsonKey() final  bool enableEdgeGestures;
@override@JsonKey() final  bool enablePictureInPicture;
/// Whether a video carries on with its sound once the app is left or the
/// screen goes off. Off, it pauses at that moment, so the progress is
/// where the person stopped watching. Music always carries on.
@override@JsonKey() final  bool playVideoInBackground;
@override@JsonKey() final  bool enableReplayGain;
@override@JsonKey() final  ReplayGainVolumeLevel replayGainVolumeLevel;
@override@JsonKey() final  bool enablePlayPauseFade;
@override@JsonKey() final  bool enableCrossfade;
@override@JsonKey() final  int crossfadeDurationMs;
@override@JsonKey() final  bool ambientBlur;
/// Minimized video floats in its own small window instead of the
/// bottom player bar. The bar is still used for anything without a
/// picture to show (audio, casting).
@override@JsonKey() final  bool minimizedVideoAsWindow;
/// How far one press of the subtitle timing keys or buttons moves the
/// lines, in milliseconds. VLC's 50 by default.
@override@JsonKey() final  int subtitleDelayStepMs;
/// On a television, the screen switches to the film's own refresh rate
/// while it plays (see DisplayModeMatch on the Android side).
@override@JsonKey() final  bool matchRefreshRate;
/// Other Jellyfin apps of the account may play on this one and control
/// it (see remoteControllableProvider). Off, it tells the server it takes
/// nothing, as incognito does.
@override@JsonKey() final  bool allowRemoteControl;
/// Surround formats sent to the receiver as they are (mpv's audio-spdif),
/// for the receiver to decode: Atmos and DTS:X only survive that way.
@override@JsonKey() final  bool audioPassthrough;
/// Which of them, as mpv names them: ac3, eac3, dts, dts-hd, truehd.
 final  List<String> _passthroughFormats;
/// Which of them, as mpv names them: ac3, eac3, dts, dts-hd, truehd.
@override@JsonKey() List<String> get passthroughFormats {
  if (_passthroughFormats is EqualUnmodifiableListView) return _passthroughFormats;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_passthroughFormats);
}

/// Who turns such a passed-through sound up and down (see
/// PassthroughVolume).
@override@JsonKey(unknownEnumValue: SurroundVolume.chudder) final  SurroundVolume surroundVolume;
/// "Reduce loud sounds": the loud parts of a film brought closer to the
/// quiet ones (see mpvSoundFor), for late evenings.
@override@JsonKey() final  bool nightMode;
/// The voices lifted over music and effects (see mpvSoundFor).
@override@JsonKey(unknownEnumValue: DialogueBoost.off) final  DialogueBoost dialogueBoost;
/// Films played at the loudness the server measured for them
/// (NormalizationGain), so one is not much louder than the next. Off by
/// default: Jellyfin measures music only, and films rarely carry it.
@override@JsonKey() final  bool matchFilmLoudness;
/// The sound moved against the picture, in milliseconds (later when
/// positive), for each output by its key (see audioDelayOutput): a TV
/// over HDMI and a Bluetooth headset each lag their own amount.
 final  Map<String, int> _audioDelays;
/// The sound moved against the picture, in milliseconds (later when
/// positive), for each output by its key (see audioDelayOutput): a TV
/// over HDMI and a Bluetooth headset each lag their own amount.
@override@JsonKey() Map<String, int> get audioDelays {
  if (_audioDelays is EqualUnmodifiableMapView) return _audioDelays;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_audioDelays);
}


/// Create a copy of VideoPlayerSettingsModel
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$VideoPlayerSettingsModelCopyWith<_VideoPlayerSettingsModel> get copyWith => __$VideoPlayerSettingsModelCopyWithImpl<_VideoPlayerSettingsModel>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$VideoPlayerSettingsModelToJson(this, );
}
@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'VideoPlayerSettingsModel'))
    ..add(DiagnosticsProperty('pictureSize', pictureSize))..add(DiagnosticsProperty('cameraArea', cameraArea))..add(DiagnosticsProperty('hardwareAccel', hardwareAccel))..add(DiagnosticsProperty('allowSoftwareDecoding', allowSoftwareDecoding))..add(DiagnosticsProperty('useLibass', useLibass))..add(DiagnosticsProperty('enableTunneling', enableTunneling))..add(DiagnosticsProperty('bufferSize', bufferSize))..add(DiagnosticsProperty('playerOptions', playerOptions))..add(DiagnosticsProperty('internalVolume', internalVolume))..add(DiagnosticsProperty('volumeLimit', volumeLimit))..add(DiagnosticsProperty('allowedOrientations', allowedOrientations))..add(DiagnosticsProperty('nextVideoType', nextVideoType))..add(DiagnosticsProperty('recommendNextItem', recommendNextItem))..add(DiagnosticsProperty('stillWatchingPrompt', stillWatchingPrompt))..add(DiagnosticsProperty('stillWatchingEpisodes', stillWatchingEpisodes))..add(DiagnosticsProperty('maxHomeBitrate', maxHomeBitrate))..add(DiagnosticsProperty('maxInternetBitrate', maxInternetBitrate))..add(DiagnosticsProperty('adaptiveQuality', adaptiveQuality))..add(DiagnosticsProperty('audioDevice', audioDevice))..add(DiagnosticsProperty('segmentSkipSettings', segmentSkipSettings))..add(DiagnosticsProperty('hotKeys', hotKeys))..add(DiagnosticsProperty('screensaver', screensaver))..add(DiagnosticsProperty('enableSpeedBoost', enableSpeedBoost))..add(DiagnosticsProperty('speedBoostRate', speedBoostRate))..add(DiagnosticsProperty('enableDoubleTapSeek', enableDoubleTapSeek))..add(DiagnosticsProperty('hdrVideo', hdrVideo))..add(DiagnosticsProperty('hdrBrightness', hdrBrightness))..add(DiagnosticsProperty('debanding', debanding))..add(DiagnosticsProperty('upscaling', upscaling))..add(DiagnosticsProperty('compatibilityRenderer', compatibilityRenderer))..add(DiagnosticsProperty('enableEdgeGestures', enableEdgeGestures))..add(DiagnosticsProperty('enablePictureInPicture', enablePictureInPicture))..add(DiagnosticsProperty('playVideoInBackground', playVideoInBackground))..add(DiagnosticsProperty('enableReplayGain', enableReplayGain))..add(DiagnosticsProperty('replayGainVolumeLevel', replayGainVolumeLevel))..add(DiagnosticsProperty('enablePlayPauseFade', enablePlayPauseFade))..add(DiagnosticsProperty('enableCrossfade', enableCrossfade))..add(DiagnosticsProperty('crossfadeDurationMs', crossfadeDurationMs))..add(DiagnosticsProperty('ambientBlur', ambientBlur))..add(DiagnosticsProperty('minimizedVideoAsWindow', minimizedVideoAsWindow))..add(DiagnosticsProperty('subtitleDelayStepMs', subtitleDelayStepMs))..add(DiagnosticsProperty('matchRefreshRate', matchRefreshRate))..add(DiagnosticsProperty('allowRemoteControl', allowRemoteControl))..add(DiagnosticsProperty('audioPassthrough', audioPassthrough))..add(DiagnosticsProperty('passthroughFormats', passthroughFormats))..add(DiagnosticsProperty('surroundVolume', surroundVolume))..add(DiagnosticsProperty('nightMode', nightMode))..add(DiagnosticsProperty('dialogueBoost', dialogueBoost))..add(DiagnosticsProperty('matchFilmLoudness', matchFilmLoudness))..add(DiagnosticsProperty('audioDelays', audioDelays));
}



@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'VideoPlayerSettingsModel(pictureSize: $pictureSize, cameraArea: $cameraArea, hardwareAccel: $hardwareAccel, allowSoftwareDecoding: $allowSoftwareDecoding, useLibass: $useLibass, enableTunneling: $enableTunneling, bufferSize: $bufferSize, playerOptions: $playerOptions, internalVolume: $internalVolume, volumeLimit: $volumeLimit, allowedOrientations: $allowedOrientations, nextVideoType: $nextVideoType, recommendNextItem: $recommendNextItem, stillWatchingPrompt: $stillWatchingPrompt, stillWatchingEpisodes: $stillWatchingEpisodes, maxHomeBitrate: $maxHomeBitrate, maxInternetBitrate: $maxInternetBitrate, adaptiveQuality: $adaptiveQuality, audioDevice: $audioDevice, segmentSkipSettings: $segmentSkipSettings, hotKeys: $hotKeys, screensaver: $screensaver, enableSpeedBoost: $enableSpeedBoost, speedBoostRate: $speedBoostRate, enableDoubleTapSeek: $enableDoubleTapSeek, hdrVideo: $hdrVideo, hdrBrightness: $hdrBrightness, debanding: $debanding, upscaling: $upscaling, compatibilityRenderer: $compatibilityRenderer, enableEdgeGestures: $enableEdgeGestures, enablePictureInPicture: $enablePictureInPicture, playVideoInBackground: $playVideoInBackground, enableReplayGain: $enableReplayGain, replayGainVolumeLevel: $replayGainVolumeLevel, enablePlayPauseFade: $enablePlayPauseFade, enableCrossfade: $enableCrossfade, crossfadeDurationMs: $crossfadeDurationMs, ambientBlur: $ambientBlur, minimizedVideoAsWindow: $minimizedVideoAsWindow, subtitleDelayStepMs: $subtitleDelayStepMs, matchRefreshRate: $matchRefreshRate, allowRemoteControl: $allowRemoteControl, audioPassthrough: $audioPassthrough, passthroughFormats: $passthroughFormats, surroundVolume: $surroundVolume, nightMode: $nightMode, dialogueBoost: $dialogueBoost, matchFilmLoudness: $matchFilmLoudness, audioDelays: $audioDelays)';
}


}

/// @nodoc
abstract mixin class _$VideoPlayerSettingsModelCopyWith<$Res> implements $VideoPlayerSettingsModelCopyWith<$Res> {
  factory _$VideoPlayerSettingsModelCopyWith(_VideoPlayerSettingsModel value, $Res Function(_VideoPlayerSettingsModel) _then) = __$VideoPlayerSettingsModelCopyWithImpl;
@override @useResult
$Res call({
@JsonKey(readValue: readPictureSize, unknownEnumValue: JsonKey.nullForUndefinedEnumValue) PictureSize? pictureSize,@JsonKey(readValue: readCameraArea) bool cameraArea, bool hardwareAccel, bool? allowSoftwareDecoding, bool useLibass, bool enableTunneling, int bufferSize,@JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue) PlayerOptions? playerOptions, double internalVolume, double volumeLimit, Set<DeviceOrientation>? allowedOrientations, AutoNextType nextVideoType, bool recommendNextItem, bool stillWatchingPrompt, int stillWatchingEpisodes, Bitrate maxHomeBitrate, Bitrate maxInternetBitrate, bool adaptiveQuality, String? audioDevice, Map<MediaSegmentType, SegmentSkip> segmentSkipSettings, Map<VideoHotKeys, KeyCombination> hotKeys, Screensaver screensaver, bool enableSpeedBoost, double speedBoostRate, bool enableDoubleTapSeek, bool hdrVideo, HdrBrightness hdrBrightness, bool debanding,@JsonKey(name: 'upscalingQuality', readValue: _readUpscaling, unknownEnumValue: VideoUpscaling.sharp) VideoUpscaling upscaling, bool compatibilityRenderer, bool enableEdgeGestures, bool enablePictureInPicture, bool playVideoInBackground, bool enableReplayGain, ReplayGainVolumeLevel replayGainVolumeLevel, bool enablePlayPauseFade, bool enableCrossfade, int crossfadeDurationMs, bool ambientBlur, bool minimizedVideoAsWindow, int subtitleDelayStepMs, bool matchRefreshRate, bool allowRemoteControl, bool audioPassthrough, List<String> passthroughFormats,@JsonKey(unknownEnumValue: SurroundVolume.chudder) SurroundVolume surroundVolume, bool nightMode,@JsonKey(unknownEnumValue: DialogueBoost.off) DialogueBoost dialogueBoost, bool matchFilmLoudness, Map<String, int> audioDelays
});




}
/// @nodoc
class __$VideoPlayerSettingsModelCopyWithImpl<$Res>
    implements _$VideoPlayerSettingsModelCopyWith<$Res> {
  __$VideoPlayerSettingsModelCopyWithImpl(this._self, this._then);

  final _VideoPlayerSettingsModel _self;
  final $Res Function(_VideoPlayerSettingsModel) _then;

/// Create a copy of VideoPlayerSettingsModel
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? pictureSize = freezed,Object? cameraArea = null,Object? hardwareAccel = null,Object? allowSoftwareDecoding = freezed,Object? useLibass = null,Object? enableTunneling = null,Object? bufferSize = null,Object? playerOptions = freezed,Object? internalVolume = null,Object? volumeLimit = null,Object? allowedOrientations = freezed,Object? nextVideoType = null,Object? recommendNextItem = null,Object? stillWatchingPrompt = null,Object? stillWatchingEpisodes = null,Object? maxHomeBitrate = null,Object? maxInternetBitrate = null,Object? adaptiveQuality = null,Object? audioDevice = freezed,Object? segmentSkipSettings = null,Object? hotKeys = null,Object? screensaver = null,Object? enableSpeedBoost = null,Object? speedBoostRate = null,Object? enableDoubleTapSeek = null,Object? hdrVideo = null,Object? hdrBrightness = null,Object? debanding = null,Object? upscaling = null,Object? compatibilityRenderer = null,Object? enableEdgeGestures = null,Object? enablePictureInPicture = null,Object? playVideoInBackground = null,Object? enableReplayGain = null,Object? replayGainVolumeLevel = null,Object? enablePlayPauseFade = null,Object? enableCrossfade = null,Object? crossfadeDurationMs = null,Object? ambientBlur = null,Object? minimizedVideoAsWindow = null,Object? subtitleDelayStepMs = null,Object? matchRefreshRate = null,Object? allowRemoteControl = null,Object? audioPassthrough = null,Object? passthroughFormats = null,Object? surroundVolume = null,Object? nightMode = null,Object? dialogueBoost = null,Object? matchFilmLoudness = null,Object? audioDelays = null,}) {
  return _then(_VideoPlayerSettingsModel(
pictureSize: freezed == pictureSize ? _self.pictureSize : pictureSize // ignore: cast_nullable_to_non_nullable
as PictureSize?,cameraArea: null == cameraArea ? _self.cameraArea : cameraArea // ignore: cast_nullable_to_non_nullable
as bool,hardwareAccel: null == hardwareAccel ? _self.hardwareAccel : hardwareAccel // ignore: cast_nullable_to_non_nullable
as bool,allowSoftwareDecoding: freezed == allowSoftwareDecoding ? _self.allowSoftwareDecoding : allowSoftwareDecoding // ignore: cast_nullable_to_non_nullable
as bool?,useLibass: null == useLibass ? _self.useLibass : useLibass // ignore: cast_nullable_to_non_nullable
as bool,enableTunneling: null == enableTunneling ? _self.enableTunneling : enableTunneling // ignore: cast_nullable_to_non_nullable
as bool,bufferSize: null == bufferSize ? _self.bufferSize : bufferSize // ignore: cast_nullable_to_non_nullable
as int,playerOptions: freezed == playerOptions ? _self.playerOptions : playerOptions // ignore: cast_nullable_to_non_nullable
as PlayerOptions?,internalVolume: null == internalVolume ? _self.internalVolume : internalVolume // ignore: cast_nullable_to_non_nullable
as double,volumeLimit: null == volumeLimit ? _self.volumeLimit : volumeLimit // ignore: cast_nullable_to_non_nullable
as double,allowedOrientations: freezed == allowedOrientations ? _self._allowedOrientations : allowedOrientations // ignore: cast_nullable_to_non_nullable
as Set<DeviceOrientation>?,nextVideoType: null == nextVideoType ? _self.nextVideoType : nextVideoType // ignore: cast_nullable_to_non_nullable
as AutoNextType,recommendNextItem: null == recommendNextItem ? _self.recommendNextItem : recommendNextItem // ignore: cast_nullable_to_non_nullable
as bool,stillWatchingPrompt: null == stillWatchingPrompt ? _self.stillWatchingPrompt : stillWatchingPrompt // ignore: cast_nullable_to_non_nullable
as bool,stillWatchingEpisodes: null == stillWatchingEpisodes ? _self.stillWatchingEpisodes : stillWatchingEpisodes // ignore: cast_nullable_to_non_nullable
as int,maxHomeBitrate: null == maxHomeBitrate ? _self.maxHomeBitrate : maxHomeBitrate // ignore: cast_nullable_to_non_nullable
as Bitrate,maxInternetBitrate: null == maxInternetBitrate ? _self.maxInternetBitrate : maxInternetBitrate // ignore: cast_nullable_to_non_nullable
as Bitrate,adaptiveQuality: null == adaptiveQuality ? _self.adaptiveQuality : adaptiveQuality // ignore: cast_nullable_to_non_nullable
as bool,audioDevice: freezed == audioDevice ? _self.audioDevice : audioDevice // ignore: cast_nullable_to_non_nullable
as String?,segmentSkipSettings: null == segmentSkipSettings ? _self._segmentSkipSettings : segmentSkipSettings // ignore: cast_nullable_to_non_nullable
as Map<MediaSegmentType, SegmentSkip>,hotKeys: null == hotKeys ? _self._hotKeys : hotKeys // ignore: cast_nullable_to_non_nullable
as Map<VideoHotKeys, KeyCombination>,screensaver: null == screensaver ? _self.screensaver : screensaver // ignore: cast_nullable_to_non_nullable
as Screensaver,enableSpeedBoost: null == enableSpeedBoost ? _self.enableSpeedBoost : enableSpeedBoost // ignore: cast_nullable_to_non_nullable
as bool,speedBoostRate: null == speedBoostRate ? _self.speedBoostRate : speedBoostRate // ignore: cast_nullable_to_non_nullable
as double,enableDoubleTapSeek: null == enableDoubleTapSeek ? _self.enableDoubleTapSeek : enableDoubleTapSeek // ignore: cast_nullable_to_non_nullable
as bool,hdrVideo: null == hdrVideo ? _self.hdrVideo : hdrVideo // ignore: cast_nullable_to_non_nullable
as bool,hdrBrightness: null == hdrBrightness ? _self.hdrBrightness : hdrBrightness // ignore: cast_nullable_to_non_nullable
as HdrBrightness,debanding: null == debanding ? _self.debanding : debanding // ignore: cast_nullable_to_non_nullable
as bool,upscaling: null == upscaling ? _self.upscaling : upscaling // ignore: cast_nullable_to_non_nullable
as VideoUpscaling,compatibilityRenderer: null == compatibilityRenderer ? _self.compatibilityRenderer : compatibilityRenderer // ignore: cast_nullable_to_non_nullable
as bool,enableEdgeGestures: null == enableEdgeGestures ? _self.enableEdgeGestures : enableEdgeGestures // ignore: cast_nullable_to_non_nullable
as bool,enablePictureInPicture: null == enablePictureInPicture ? _self.enablePictureInPicture : enablePictureInPicture // ignore: cast_nullable_to_non_nullable
as bool,playVideoInBackground: null == playVideoInBackground ? _self.playVideoInBackground : playVideoInBackground // ignore: cast_nullable_to_non_nullable
as bool,enableReplayGain: null == enableReplayGain ? _self.enableReplayGain : enableReplayGain // ignore: cast_nullable_to_non_nullable
as bool,replayGainVolumeLevel: null == replayGainVolumeLevel ? _self.replayGainVolumeLevel : replayGainVolumeLevel // ignore: cast_nullable_to_non_nullable
as ReplayGainVolumeLevel,enablePlayPauseFade: null == enablePlayPauseFade ? _self.enablePlayPauseFade : enablePlayPauseFade // ignore: cast_nullable_to_non_nullable
as bool,enableCrossfade: null == enableCrossfade ? _self.enableCrossfade : enableCrossfade // ignore: cast_nullable_to_non_nullable
as bool,crossfadeDurationMs: null == crossfadeDurationMs ? _self.crossfadeDurationMs : crossfadeDurationMs // ignore: cast_nullable_to_non_nullable
as int,ambientBlur: null == ambientBlur ? _self.ambientBlur : ambientBlur // ignore: cast_nullable_to_non_nullable
as bool,minimizedVideoAsWindow: null == minimizedVideoAsWindow ? _self.minimizedVideoAsWindow : minimizedVideoAsWindow // ignore: cast_nullable_to_non_nullable
as bool,subtitleDelayStepMs: null == subtitleDelayStepMs ? _self.subtitleDelayStepMs : subtitleDelayStepMs // ignore: cast_nullable_to_non_nullable
as int,matchRefreshRate: null == matchRefreshRate ? _self.matchRefreshRate : matchRefreshRate // ignore: cast_nullable_to_non_nullable
as bool,allowRemoteControl: null == allowRemoteControl ? _self.allowRemoteControl : allowRemoteControl // ignore: cast_nullable_to_non_nullable
as bool,audioPassthrough: null == audioPassthrough ? _self.audioPassthrough : audioPassthrough // ignore: cast_nullable_to_non_nullable
as bool,passthroughFormats: null == passthroughFormats ? _self._passthroughFormats : passthroughFormats // ignore: cast_nullable_to_non_nullable
as List<String>,surroundVolume: null == surroundVolume ? _self.surroundVolume : surroundVolume // ignore: cast_nullable_to_non_nullable
as SurroundVolume,nightMode: null == nightMode ? _self.nightMode : nightMode // ignore: cast_nullable_to_non_nullable
as bool,dialogueBoost: null == dialogueBoost ? _self.dialogueBoost : dialogueBoost // ignore: cast_nullable_to_non_nullable
as DialogueBoost,matchFilmLoudness: null == matchFilmLoudness ? _self.matchFilmLoudness : matchFilmLoudness // ignore: cast_nullable_to_non_nullable
as bool,audioDelays: null == audioDelays ? _self._audioDelays : audioDelays // ignore: cast_nullable_to_non_nullable
as Map<String, int>,
  ));
}


}

// dart format on
