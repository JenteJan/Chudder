import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/profiles/browser_video.dart'
    show BrowserAbilities, BrowserFormats, BrowserStream, BrowserVideo, assumedAbilities;
import 'package:chudder/profiles/browser_video.dart'
    if (dart.library.js_interop) 'package:chudder/profiles/browser_video_web.dart'
    show browserAbilities, browserStreams, browserSupports;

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
  return _pictureQuery(video, mime: mime, hevcTag: tag);
}

/// The picture of [source] as the server passes it on in a stream; null for
/// one it is not asked to keep. The container does not matter then, and the
/// server marks HEVC as hvc1 itself.
BrowserStream? browserStreamQuery(MediaSourceInfo source) {
  final video = source.mediaStreams?.where((s) => s.type == MediaStreamType.video).singleOrNull;
  final picture = video == null ? null : _pictureQuery(video, mime: 'video/mp4', hevcTag: 'hvc1');
  // H.264 is what every stream is made of already.
  if (picture == null || !picture.certain || picture.name == 'h264') return null;
  return (
    codec: picture.codec,
    name: picture.name,
    bitDepth: picture.bitDepth,
    level: picture.level,
    width: picture.width,
    height: picture.height,
    bitrate: picture.bitrate,
    fps: picture.fps,
  );
}

/// The two digits of an H.264 profile and those of its constraints.
const _h264Profiles = {
  'baseline': '4200',
  'constrained baseline': '42e0',
  'main': '4d40',
  'high': '6400',
  'high 10': '6e00',
  'high 4:2:2': '7a00',
  'high 4:4:4 predictive': 'f400',
};

BrowserVideo? _pictureQuery(MediaStream video, {required String mime, required String? hevcTag}) {
  if (video.isInterlaced == true) return null;
  final width = video.width ?? 0;
  final height = video.height ?? 0;
  final bitrate = video.bitRate ?? 0;
  final fps = video.realFrameRate ?? video.averageFrameRate ?? 0.0;
  // The short AV1 codec string below implies BT.709, which misdescribes PQ
  // and HLG: enough to hear that there is no decoder, not that it looks right.
  final certain =
      video.videoRangeType == VideoRangeType.sdr && width > 0 && height > 0 && bitrate > 0 && fps.isFinite && fps > 0;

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
  } else if (name == 'h264' && level >= 9 && level <= 62 && _h264Profiles.containsKey(profile)) {
    codec = 'avc1.${_h264Profiles[profile]}${level.toRadixString(16).padLeft(2, '0')}';
  } else {
    return null;
  }
  return (
    mime: mime,
    codec: codec,
    name: name,
    bitDepth: depth,
    level: level,
    width: width,
    height: height,
    bitrate: bitrate,
    fps: fps,
    certain: certain,
  );
}

Future<DeviceProfile> browserPlaybackProfile(BrowserFormats formats) async {
  final (:file, :stream) = formats;
  final (plays, streams) = await (
    file == null ? Future<bool?>.value() : browserSupports(file),
    stream == null ? Future<bool?>.value() : browserStreams(stream),
  ).wait;
  final browser = browserAbilities();
  final profile = webProfileForBrowser(browser, file == null ? webProfile : webProfileForSupport(file, plays));
  if (stream == null || streams != true) return profile;
  return withPictureKept(profile, stream, browser, playsFile: plays == true);
}

/// What this browser plays, before anything is known about the film.
DeviceProfile thisBrowserProfile() => webProfileForBrowser(browserAbilities());

/// [profile] for [browser], whatever the film: no MKV where it is not
/// played, the sound it says it plays, and surround where it has the output.
DeviceProfile webProfileForBrowser(BrowserAbilities browser, [DeviceProfile profile = webProfile]) {
  if (browser == assumedAbilities) return profile;
  String? also(String? codecs, List<String> more) => {...?codecs?.split(','), ...more}.join(',');
  return profile.copyWith(
    directPlayProfiles: [
      for (final entry in profile.directPlayProfiles!)
        switch (entry.container) {
          'mkv,webm' when entry.type == DlnaProfileType.video && !browser.mkv => entry.copyWith(container: 'webm'),
          'mkv,webm' when entry.type == DlnaProfileType.video =>
            entry.copyWith(audioCodec: also(entry.audioCodec, browser.mkvSound)),
          'mp4,m4v' when entry.type == DlnaProfileType.video =>
            entry.copyWith(audioCodec: also(entry.audioCodec, browser.mp4Sound)),
          _ => entry,
        },
    ],
    transcodingProfiles: [
      for (final entry in profile.transcodingProfiles!)
        if (entry.type == DlnaProfileType.video)
          entry.copyWith(maxAudioChannels: browser.channels >= 6 ? '6' : '2')
        else
          entry,
    ],
  );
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
  BrowserAbilities browser, {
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
            audioCodec: ['aac', ...browser.streamSound].join(','),
            maxAudioChannels: browser.channels >= 6 ? '6' : '2',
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

final _eightBitH264 = [
  for (final rule in webProfile.codecProfiles!)
    if (rule.codec == 'h264')
      rule.copyWith(
        conditions: [
          ...rule.conditions!,
          const ProfileCondition(
            condition: ProfileConditionType.lessthanequal,
            property: ProfileConditionValue.videobitdepth,
            value: '8',
            isRequired: false,
          ),
        ],
      )
    else
      rule,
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
  if (!supported) {
    // The server would pass 10-bit H.264 on as it is, to the same decoder.
    if (video.name == 'h264' && video.bitDepth > 8) return webProfile.copyWith(codecProfiles: _eightBitH264);
    return webProfile.copyWith(directPlayProfiles: _withoutVideo(webProfile, video.name));
  }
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
