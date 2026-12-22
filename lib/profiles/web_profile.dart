import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/profiles/browser_video.dart' show BrowserAudio, BrowserFormats, BrowserStream, BrowserVideo;
import 'package:chudder/profiles/browser_video.dart'
    if (dart.library.js_interop) 'package:chudder/profiles/browser_video_web.dart'
    show browserAudio, browserStreams, browserSupports;

BrowserFormats browserFormats(MediaSourceInfo source) =>
    (file: browserVideoQuery(source), stream: browserStreamQuery(source));

/// Keep the query with the selected version. Jellyfin's playback response
/// may contain just that version, at a different index from the library item.
BrowserVideo? browserVideoQuery(MediaSourceInfo source) {
  final mime = switch (source.container?.toLowerCase()) {
    'mp4' || 'm4v' => 'video/mp4',
    'mkv' => 'video/x-matroska',
    'webm' => 'video/webm',
    _ => null,
  };
  final video = source.mediaStreams?.where((s) => s.type == MediaStreamType.video).singleOrNull;
  if (mime == null || video == null) return null;
  final name = video.codec?.toLowerCase();
  if (name == 'hevc' && mime == 'video/webm') return null;
  final tag = mime == 'video/mp4' ? video.codecTag?.toLowerCase() : 'hvc1';
  final stream = _pictureQuery(video, hevcTag: tag);
  if (stream == null) return null;
  return (
    mime: mime,
    codec: stream.codec,
    name: stream.name,
    bitDepth: stream.bitDepth,
    level: stream.level,
    width: stream.width,
    height: stream.height,
    bitrate: stream.bitrate,
    fps: stream.fps,
  );
}

/// The picture of [source] as the server passes it on in a stream; null for
/// one it is not asked to keep. The container does not matter then, and the
/// server marks HEVC as hvc1 itself.
BrowserStream? browserStreamQuery(MediaSourceInfo source) {
  final video = source.mediaStreams?.where((s) => s.type == MediaStreamType.video).singleOrNull;
  return video == null ? null : _pictureQuery(video, hevcTag: 'hvc1');
}

BrowserStream? _pictureQuery(MediaStream video, {required String? hevcTag}) {
  if (video.isInterlaced == true) return null;
  // Decoder support alone cannot establish HDR rendering. Also, the short
  // AV1 codec string below implies BT.709, which would misdescribe PQ/HLG.
  if (video.videoRangeType != VideoRangeType.sdr) return null;
  final width = video.width ?? 0;
  final height = video.height ?? 0;
  final bitrate = video.bitRate ?? 0;
  final fps = video.realFrameRate ?? video.averageFrameRate ?? 0.0;
  if (width <= 0 || height <= 0 || bitrate <= 0 || !fps.isFinite || fps <= 0) return null;

  final name = video.codec?.toLowerCase();
  final level = video.level?.toInt() ?? -1;
  if (level != video.level) return null;
  final depth = video.bitDepth;
  if (name == null || depth == null) return null;
  final profile = video.profile?.toLowerCase();
  final String codec;
  if (name == 'hevc' && const {30, 60, 63, 90, 93, 120, 123, 150, 153, 156}.contains(level)) {
    if (hevcTag != 'hvc1' && hevcTag != 'hev1') return null;
    if (profile == 'main 10' && depth == 10 && video.pixelFormat == 'yuv420p10le') {
      codec = '$hevcTag.2.4.L$level.B0';
    } else if (profile == 'main' && depth == 8 && video.pixelFormat == 'yuv420p') {
      codec = '$hevcTag.1.6.L$level.B0';
    } else {
      return null;
    }
  } else if (name == 'av1' && profile == 'main' && level >= 0 && level <= 19 && (depth == 8 || depth == 10)) {
    codec = 'av01.0.${level.toString().padLeft(2, '0')}M.${depth == 8 ? '08' : '10'}';
  } else {
    return null;
  }
  return (
    codec: codec,
    name: name,
    bitDepth: depth,
    level: level,
    width: width,
    height: height,
    bitrate: bitrate,
    fps: fps,
  );
}

Future<DeviceProfile> browserPlaybackProfile(BrowserFormats formats) async {
  final (:file, :stream) = formats;
  final (plays, streams) = await (
    file == null ? Future<bool?>.value() : browserSupports(file),
    stream == null ? Future<bool?>.value() : browserStreams(stream),
  ).wait;
  final profile = file == null ? webProfile : webProfileForSupport(file, plays);
  if (stream == null || streams != true) return profile;
  return withPictureKept(profile, stream, browserAudio(), playsFile: plays == true);
}

/// [profile] for a browser that plays [video] in a stream: when only the
/// sound, the container or the subtitle is in the way, the server passes the
/// picture on as it is instead of making H.264 of it.
///
/// H.264 stays first, so a picture that has to be converted after all (a
/// lower quality, a subtitle drawn in) becomes what every browser plays.
/// [playsFile] is whether the browser is known to play the file itself.
DeviceProfile withPictureKept(
  DeviceProfile profile,
  BrowserStream video,
  BrowserAudio audio, {
  required bool playsFile,
}) {
  final beyond = video.name == 'hevc' && (video.bitDepth == 10 || video.level > 120);
  return profile.copyWith(
    // The limits hold for a file and a stream alike. Widened for the stream,
    // they must not let through a file nobody said would play.
    directPlayProfiles: beyond && !playsFile ? _withoutVideo(profile, video.name) : profile.directPlayProfiles,
    codecProfiles: beyond ? _hevcRules(profile, bitDepth: video.bitDepth, level: video.level) : profile.codecProfiles,
    transcodingProfiles: [
      for (final entry in profile.transcodingProfiles!)
        if (entry.type == DlnaProfileType.video)
          entry.copyWith(
            // HEVC and AV1 only go in fMP4 pieces.
            container: 'mp4',
            videoCodec: 'h264,${video.name}',
            audioCodec: ['aac', if (audio.opus) 'opus', if (audio.flac) 'flac'].join(','),
            maxAudioChannels: audio.channels >= 6 ? '6' : '2',
          )
        else
          entry,
    ],
  );
}

List<DirectPlayProfile> _withoutVideo(DeviceProfile profile, String codec) => [
  for (final entry in profile.directPlayProfiles!)
    if (entry.type == DlnaProfileType.video && entry.videoCodec?.split(',').contains(codec) == true)
      entry.copyWith(videoCodec: (entry.videoCodec!.split(',')..remove(codec)).join(','))
    else
      entry,
];

List<CodecProfile> _hevcRules(DeviceProfile profile, {required int bitDepth, required int level}) => [
  for (final rule in profile.codecProfiles!)
    if (rule.codec == 'hevc')
      rule.copyWith(
        conditions: [
          for (final condition in rule.conditions!)
            if (condition.property == ProfileConditionValue.videoprofile && bitDepth == 10)
              condition.copyWith(value: 'main|main 10')
            else if (condition.property == ProfileConditionValue.videolevel && level > 120)
              condition.copyWith(value: '$level')
            else
              condition,
        ],
      )
    else
      rule,
];

DeviceProfile webProfileForSupport(BrowserVideo video, bool? supported) {
  if (supported == null) return webProfile;
  if (!supported) return webProfile.copyWith(directPlayProfiles: _withoutVideo(webProfile, video.name));
  if (video.name != 'hevc') return webProfile;
  return webProfile.copyWith(codecProfiles: _hevcRules(webProfile, bitDepth: video.bitDepth, level: video.level));
}

const DeviceProfile webProfile = DeviceProfile(
  maxStreamingBitrate: 120000000,
  maxStaticBitrate: 100000000,
  musicStreamingTranscodingBitrate: 384000,
  directPlayProfiles: [
    DirectPlayProfile(
      container: 'mkv,webm',
      type: DlnaProfileType.video,
      videoCodec: 'h264,hevc,vp8,vp9,av1',
      audioCodec: 'vorbis,opus,aac',
    ),
    DirectPlayProfile(
      container: 'mp4,m4v',
      type: DlnaProfileType.video,
      videoCodec: 'h264,hevc,vp8,vp9,av1',
      audioCodec: 'aac,mp3,mp2,opus,flac,vorbis',
    ),
    DirectPlayProfile(
      container: 'mov',
      type: DlnaProfileType.video,
      videoCodec: 'h264',
      audioCodec: 'aac,mp3,mp2,opus,flac,vorbis',
    ),
    DirectPlayProfile(container: 'opus', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'webm', audioCodec: 'opus', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'mp3', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'aac', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'm4a', audioCodec: 'aac', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'm4b', audioCodec: 'aac', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'flac', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'webma', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'webm', audioCodec: 'webma', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'wav', type: DlnaProfileType.audio),
    DirectPlayProfile(container: 'ogg', type: DlnaProfileType.audio),
    DirectPlayProfile(
      container: 'hls',
      type: DlnaProfileType.video,
      videoCodec: 'h264',
      audioCodec: 'aac,mp3,mp2',
    ),
  ],
  transcodingProfiles: [
    TranscodingProfile(
      container: 'ts',
      type: DlnaProfileType.audio,
      audioCodec: 'aac',
      context: EncodingContext.streaming,
      protocol: MediaStreamProtocol.hls,
      maxAudioChannels: '2',
      minSegments: 1,
      breakOnNonKeyFrames: true,
    ),
    TranscodingProfile(
      container: 'aac',
      type: DlnaProfileType.audio,
      audioCodec: 'aac',
      context: EncodingContext.streaming,
      protocol: MediaStreamProtocol.http,
      maxAudioChannels: '2',
    ),
    TranscodingProfile(
      container: 'mp3',
      type: DlnaProfileType.audio,
      audioCodec: 'mp3',
      context: EncodingContext.streaming,
      protocol: MediaStreamProtocol.http,
      maxAudioChannels: '2',
    ),
    TranscodingProfile(
      container: 'opus',
      type: DlnaProfileType.audio,
      audioCodec: 'opus',
      context: EncodingContext.streaming,
      protocol: MediaStreamProtocol.http,
      maxAudioChannels: '2',
    ),
    TranscodingProfile(
      container: 'wav',
      type: DlnaProfileType.audio,
      audioCodec: 'wav',
      context: EncodingContext.streaming,
      protocol: MediaStreamProtocol.http,
      maxAudioChannels: '2',
    ),
    TranscodingProfile(
      container: 'opus',
      type: DlnaProfileType.audio,
      audioCodec: 'opus',
      context: EncodingContext.$static,
      protocol: MediaStreamProtocol.http,
      maxAudioChannels: '2',
    ),
    TranscodingProfile(
      container: 'mp3',
      type: DlnaProfileType.audio,
      audioCodec: 'mp3',
      context: EncodingContext.$static,
      protocol: MediaStreamProtocol.http,
      maxAudioChannels: '2',
    ),
    TranscodingProfile(
      container: 'aac',
      type: DlnaProfileType.audio,
      audioCodec: 'aac',
      context: EncodingContext.$static,
      protocol: MediaStreamProtocol.http,
      maxAudioChannels: '2',
    ),
    TranscodingProfile(
      container: 'wav',
      type: DlnaProfileType.audio,
      audioCodec: 'wav',
      context: EncodingContext.$static,
      protocol: MediaStreamProtocol.http,
      maxAudioChannels: '2',
    ),
    TranscodingProfile(
      container: 'ts',
      type: DlnaProfileType.video,
      audioCodec: 'aac,mp3,mp2',
      videoCodec: 'h264',
      context: EncodingContext.streaming,
      protocol: MediaStreamProtocol.hls,
      maxAudioChannels: '2',
      minSegments: 1,
      breakOnNonKeyFrames: true,
    ),
  ],
  containerProfiles: [],
  codecProfiles: [
    CodecProfile(
      type: CodecType.videoaudio,
      codec: 'aac',
      conditions: [
        ProfileCondition(
          condition: ProfileConditionType.equals,
          property: ProfileConditionValue.issecondaryaudio,
          value: 'false',
          isRequired: false,
        ),
      ],
    ),
    CodecProfile(
      type: CodecType.videoaudio,
      conditions: [
        ProfileCondition(
          condition: ProfileConditionType.equals,
          property: ProfileConditionValue.issecondaryaudio,
          value: 'false',
          isRequired: false,
        ),
      ],
    ),
    CodecProfile(
      type: CodecType.video,
      codec: 'h264',
      conditions: [
        ProfileCondition(
          condition: ProfileConditionType.notequals,
          property: ProfileConditionValue.isanamorphic,
          value: 'true',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.equalsany,
          property: ProfileConditionValue.videorangetype,
          value: 'SDR',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.lessthanequal,
          property: ProfileConditionValue.videolevel,
          value: '52',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.notequals,
          property: ProfileConditionValue.isinterlaced,
          value: 'true',
          isRequired: false,
        ),
      ],
    ),
    CodecProfile(
      type: CodecType.video,
      codec: 'hevc',
      conditions: [
        ProfileCondition(
          condition: ProfileConditionType.notequals,
          property: ProfileConditionValue.isanamorphic,
          value: 'true',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.equalsany,
          property: ProfileConditionValue.videoprofile,
          value: 'main',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.equalsany,
          property: ProfileConditionValue.videorangetype,
          value: 'SDR|HDR10|HLG',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.lessthanequal,
          property: ProfileConditionValue.videolevel,
          value: '120',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.notequals,
          property: ProfileConditionValue.isinterlaced,
          value: 'true',
          isRequired: false,
        ),
      ],
    ),
    CodecProfile(
      type: CodecType.video,
      codec: 'vp9',
      conditions: [
        ProfileCondition(
          condition: ProfileConditionType.equalsany,
          property: ProfileConditionValue.videorangetype,
          value: 'SDR|HDR10|HLG',
          isRequired: false,
        ),
      ],
    ),
    CodecProfile(
      type: CodecType.video,
      codec: 'av1',
      conditions: [
        ProfileCondition(
          condition: ProfileConditionType.notequals,
          property: ProfileConditionValue.isanamorphic,
          value: 'true',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.equalsany,
          property: ProfileConditionValue.videoprofile,
          value: 'main',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.equalsany,
          property: ProfileConditionValue.videorangetype,
          value: 'SDR|HDR10|HLG',
          isRequired: false,
        ),
        ProfileCondition(
          condition: ProfileConditionType.lessthanequal,
          property: ProfileConditionValue.videolevel,
          value: '19',
          isRequired: false,
        ),
      ],
    ),
  ],
  // A browser shows no subtitle track from inside the file, so none is
  // declared Embed: the server took that as delivered, and the film played
  // without it. Every text track comes as a file of its own, which the app
  // reads and shows (see BrowserSubtitles). The server will not plan to
  // convert ASS or SSA, and drew them into a transcode instead, so they are
  // asked for as they are and shown as plain text, as elsewhere with libass
  // off. Blu-ray (PGS) and DVD pictures come as files too, which the app
  // reads and draws over the video (PgsSubtitlesNotifier), so the film is
  // not transcoded to have them drawn in. DVB is still drawn in by the
  // server: the app cannot read it.
  subtitleProfiles: [
    SubtitleProfile(format: 'vtt', method: SubtitleDeliveryMethod.$external),
    SubtitleProfile(format: 'ass', method: SubtitleDeliveryMethod.$external),
    SubtitleProfile(format: 'ssa', method: SubtitleDeliveryMethod.$external),
    SubtitleProfile(format: 'pgssub', method: SubtitleDeliveryMethod.$external),
    SubtitleProfile(format: 'dvdsub', method: SubtitleDeliveryMethod.$external),
  ],
);

/// The picture subtitle formats a browser has handed over as files
/// (see [webProfile]), for the app to draw.
const _pictureFiles = {'pgssub', 'dvdsub'};

/// [profile] with Blu-ray and DVD pictures drawn into the video by the
/// server, as before they came as files: for a track the app could not read
/// (see PgsSubtitlesNotifier.serverDraws). Unchanged when [serverDraws] is
/// false, or for a profile that has them drawn in already.
DeviceProfile withPictureSubtitlesDrawnIn(DeviceProfile profile, {required bool serverDraws}) {
  final subtitles = profile.subtitleProfiles;
  if (!serverDraws || subtitles == null) return profile;
  bool handedOver(SubtitleProfile entry) =>
      entry.method == SubtitleDeliveryMethod.$external && _pictureFiles.contains(entry.format?.toLowerCase());
  if (!subtitles.any(handedOver)) return profile;
  return profile.copyWith(subtitleProfiles: [for (final entry in subtitles) if (!handedOver(entry)) entry]);
}
