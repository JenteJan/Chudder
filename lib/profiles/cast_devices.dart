import 'package:flutter/foundation.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/format_choices.dart';

/// Containers and what plays in them; a pair the device plays as it is.
typedef CastFormat = ({String containers, String video, String audio});

/// The largest picture a device takes in one codec.
@immutable
class CastVideoLimit {
  const CastVideoLimit(
    this.codec, {
    this.width = 3840,
    this.height = 2160,
    this.bitDepth,
    this.level,
    this.ranges,
    this.interlaced = true,
  });

  final String codec;
  final int width;
  final int height;
  final int? bitDepth;

  /// Only for a decoder that really stops there. A label alone is no reason:
  /// 1080p films marked 5.1 play on devices that name 4.1.
  final int? level;

  /// The HDR kinds it shows, in Jellyfin's names; null for all.
  final List<String>? ranges;

  /// Whether it plays interlaced video (broadcast recordings).
  final bool interlaced;
}

/// What a device that is cast to plays, and what the server makes for it when
/// that is not enough. One record per kind of device; [CastStreamRequest]
/// turns it into the question for the server.
@immutable
class CastDeviceProfile {
  const CastDeviceProfile({
    required this.name,
    required this.plays,
    required this.limits,
    required this.convertsTo,
    this.maxBitrate = 80000000,
    this.maxEncodeBitrate = 20000000,
    this.music = 'mp3,flac,m4a,aac,ogg,wav',
    this.choices = const {},
  });

  final String name;
  final List<CastFormat> plays;
  final List<CastVideoLimit> limits;

  /// Where a file is repacked into: the picture is kept in any of the video
  /// codecs named, the sound in any of the audio codecs. The first of each is
  /// what the server encodes to.
  final CastTarget convertsTo;

  /// Up to where the original goes out.
  final int maxBitrate;

  /// The most an encode gets.
  final int maxEncodeBitrate;
  final String music;

  /// What the viewer or a test on this very device says over all of it.
  final FormatChoices choices;

  CastDeviceProfile withChoices(FormatChoices choices) => CastDeviceProfile(
    name: name,
    plays: plays,
    limits: limits,
    convertsTo: convertsTo,
    maxBitrate: maxBitrate,
    maxEncodeBitrate: maxEncodeBitrate,
    music: music,
    choices: choices,
  );

  /// Whether the server can hand over a picture in [codec] in another
  /// container without touching it.
  bool repacksVideo(String codec) => deviceProfile(CastStreamStep.keepVideo).transcodingProfiles!
      .where((target) => target.type == DlnaProfileType.video)
      .any((target) => target.videoCodec!.split(',').contains(codec.toLowerCase()));

  /// The rate to encode at with no quality picked. Allowed more, the server
  /// spends it, whatever the source: a 2.5 Mbps HEVC film went out as 20 Mbps
  /// of H.264. Twice the source keeps what the file has, within a floor that
  /// keeps a small source clean.
  int encodeBitrateFor(int? sourceVideoBitrate) {
    if (sourceVideoBitrate == null || sourceVideoBitrate <= 0) return maxEncodeBitrate;
    return (sourceVideoBitrate * 2 + 1000000).clamp(6000000, maxEncodeBitrate);
  }

  /// The profile for [step]. [encodesVideo] when the picture is encoded anew
  /// whatever the device takes: 1080p H.264 then, as every device plays it
  /// and a server keeps up with.
  DeviceProfile deviceProfile(CastStreamStep step, {bool encodesVideo = false}) {
    final safe = step == CastStreamStep.safe;
    final encodes = safe || encodesVideo;
    final profile = DeviceProfile(
      maxStreamingBitrate: maxBitrate,
      maxStaticBitrate: maxBitrate,
      musicStreamingTranscodingBitrate: 384000,
      directPlayProfiles: [
        for (final format in plays)
          DirectPlayProfile(
            type: DlnaProfileType.video,
            container: format.containers,
            videoCodec: format.video,
            audioCodec: format.audio,
          ),
        DirectPlayProfile(type: DlnaProfileType.audio, container: music),
      ],
      transcodingProfiles: [
        const TranscodingProfile(
          type: DlnaProfileType.audio,
          container: 'mp3',
          audioCodec: 'mp3',
          maxAudioChannels: '2',
          protocol: MediaStreamProtocol.http,
          context: EncodingContext.streaming,
        ),
        TranscodingProfile(
          type: DlnaProfileType.video,
          container: convertsTo.container,
          videoCodec: encodes ? 'h264' : convertsTo.video,
          audioCodec: safe ? 'aac' : convertsTo.audio,
          maxAudioChannels: safe ? '2' : '${convertsTo.channels}',
          protocol: MediaStreamProtocol.http,
          context: EncodingContext.streaming,
        ),
      ],
      codecProfiles: [
        if (encodes)
          _codecProfile(const CastVideoLimit('h264', width: 1920, height: 1080, bitDepth: 8, level: 41))
        else
          for (final limit in limits) _codecProfile(limit),
      ],
      containerProfiles: const [],
      subtitleProfiles: const [SubtitleProfile(format: 'vtt', method: SubtitleDeliveryMethod.$external)],
    );
    return encodes ? profile : profile.withFormatChoices(choices);
  }

  static CodecProfile _codecProfile(CastVideoLimit limit) {
    ProfileCondition atMost(ProfileConditionValue property, int value) => ProfileCondition(
      condition: ProfileConditionType.lessthanequal,
      property: property,
      value: '$value',
      isRequired: false,
    );
    return CodecProfile(
      type: CodecType.video,
      codec: limit.codec,
      conditions: [
        atMost(ProfileConditionValue.width, limit.width),
        atMost(ProfileConditionValue.height, limit.height),
        if (limit.bitDepth case final depth?) atMost(ProfileConditionValue.videobitdepth, depth),
        if (limit.level case final level?) atMost(ProfileConditionValue.videolevel, level),
        if (!limit.interlaced)
          const ProfileCondition(
            condition: ProfileConditionType.notequals,
            property: ProfileConditionValue.isinterlaced,
            value: 'true',
            isRequired: false,
          ),
        if (limit.ranges case final ranges?)
          ProfileCondition(
            condition: ProfileConditionType.equalsany,
            property: ProfileConditionValue.videorangetype,
            value: ranges.join('|'),
            isRequired: false,
          ),
      ],
    );
  }
}

/// What the server repacks or encodes into for a device.
typedef CastTarget = ({String container, String video, String audio, int channels});

/// Dolby Vision with a picture under it that any HDR (or SDR) screen shows.
/// Profile 5 (`DOVI`) is left out: without Dolby Vision it is green and
/// purple, or refused.
const _hdr = [
  'SDR',
  'HDR10',
  'HDR10Plus',
  'HLG',
  'DOVIWithHDR10',
  'DOVIWithHDR10Plus',
  'DOVIWithHLG',
  'DOVIWithSDR',
  'DOVIWithEL',
  'DOVIWithELHDR10Plus',
];

/// Matroska: it can be sent while it is still being made, where MP4 has its
/// index at the end, and televisions refuse MPEG-TS at the door.
const _tvTarget = (container: 'mkv', video: 'h264,hevc,av1,vp9', audio: 'ac3,eac3,aac,mp3', channels: 6);

const _tvContainers = 'mp4,mkv,ts,avi,mov,m4v,mpegts,m2ts,wmv';
const _tvVideo = 'h264,hevc,h265,mpeg2video,mpeg4,vc1,vp8,vp9,av1';
const _tvAudio = 'aac,mp3,mp2,ac3,eac3,pcm_s16le,pcm_s24le,wmav2,wmapro';
const _webm = (containers: 'webm', video: 'vp8,vp9,av1', audio: 'opus,vorbis');

const _tvLimits = [
  CastVideoLimit('h264', bitDepth: 8),
  CastVideoLimit('hevc', bitDepth: 10, ranges: _hdr),
  CastVideoLimit('vp9', bitDepth: 10),
  CastVideoLimit('av1', bitDepth: 10, ranges: _hdr),
];

/// LG, Samsung and any other television on the network. DTS, TrueHD, and FLAC
/// or Opus in a film are left out: most sets lack them, and one that does
/// shows the picture without a sound and reports nothing wrong.
const televisionCastProfile = CastDeviceProfile(
  name: 'television',
  plays: [(containers: _tvContainers, video: _tvVideo, audio: _tvAudio), _webm],
  limits: _tvLimits,
  convertsTo: _tvTarget,
);

/// Sony's televisions play DTS, its core at least.
const sonyTelevisionCastProfile = CastDeviceProfile(
  name: 'Sony television',
  plays: [(containers: _tvContainers, video: _tvVideo, audio: '$_tvAudio,dts'), _webm],
  limits: _tvLimits,
  convertsTo: _tvTarget,
);

/// Players that decode for themselves (Kodi, VLC, a box running one of the
/// free renderers): everything.
const softwareRendererCastProfile = CastDeviceProfile(
  name: 'software player',
  plays: [(containers: '$_tvContainers,webm', video: _tvVideo, audio: '$_tvAudio,dts,truehd,flac,opus,vorbis')],
  limits: [],
  convertsTo: _tvTarget,
);

/// The profile for a DLNA renderer that describes itself as [manufacturer]
/// and [model].
CastDeviceProfile dlnaCastProfile({String? manufacturer, String? model}) {
  final about = '${manufacturer ?? ''} ${model ?? ''}'.toLowerCase();
  const software = ['kodi', 'xbmc', 'vlc', 'videolan', 'gmediarender', 'gmrender', 'mpv', 'bubbleupnp', 'macast'];
  if (software.any(about.contains)) return softwareRendererCastProfile;
  if (about.contains('sony') && about.contains('bravia')) return sonyTelevisionCastProfile;
  return televisionCastProfile;
}

/// Google's own receiver plays a file as it is, Matroska too, but its sound
/// goes out over HDMI: Dolby and DTS play in silence where the screen takes
/// only plain sound, and nothing reports it. So the sound is made AAC unless
/// the viewer's [choices] say their television takes Dolby.
CastDeviceProfile chromecastCastProfile(String? model, {FormatChoices choices = const {}}) {
  final dolbySound = choices[PlaybackFormat.dolby] == FormatChoice.original;
  final name = (model ?? '').toLowerCase();
  const hd = 1920;
  CastDeviceProfile device({
    required String name,
    required String video,
    required List<CastVideoLimit> limits,
    required int maxBitrate,
  }) => CastDeviceProfile(
    name: name,
    plays: [
      (
        containers: 'mp4,m4v,mov,mkv,webm',
        video: video,
        audio: 'aac,mp3,flac,opus,vorbis${dolbySound ? ',ac3,eac3' : ''}',
      ),
    ],
    limits: limits,
    convertsTo: (
      container: 'mkv',
      video: video.split(',').where((codec) => codec != 'vp8' && codec != 'h265').join(','),
      audio: dolbySound ? 'ac3,eac3,aac,mp3' : 'aac,mp3',
      channels: dolbySound ? 6 : 2,
    ),
    maxBitrate: maxBitrate,
    maxEncodeBitrate: 12000000,
    choices: choices,
  );

  List<CastVideoLimit> upTo(int width, int height) => [
    CastVideoLimit('h264', width: width, height: height, bitDepth: 8, interlaced: false),
    CastVideoLimit('hevc', width: width, height: height, bitDepth: 10, ranges: _hdr, interlaced: false),
    CastVideoLimit('vp9', width: width, height: height, bitDepth: 10),
    CastVideoLimit('av1', width: width, height: height, bitDepth: 10, ranges: _hdr),
  ];

  // The dongles up to the third generation all call themselves this (or by
  // the name they were built under): H.264 only. HEVC and VP9 films play
  // there with sound and a black screen.
  if (name == 'chromecast' || name == 'eureka dongle') {
    return device(
      name: 'Chromecast',
      video: 'h264,vp8',
      limits: const [CastVideoLimit('h264', width: hd, height: 1080, bitDepth: 8)],
      maxBitrate: 25000000,
    );
  }
  if (name.contains('chromecast hd')) {
    return device(
      name: 'Chromecast HD',
      video: 'h264,hevc,h265,vp8,vp9,av1',
      limits: upTo(hd, 1080),
      maxBitrate: 30000000,
    );
  }
  if (name.contains('ultra') || name.contains('google tv')) {
    final streamer = name.contains('streamer');
    return device(
      name: model!,
      video: 'h264,hevc,h265,vp8,vp9${streamer ? ',av1' : ''}',
      limits: upTo(3840, 2160),
      maxBitrate: 80000000,
    );
  }
  // A television or box with Google Cast in it. What it lacks shows in the
  // first seconds, and the stream after that fits.
  return device(
    name: model ?? 'Google Cast',
    video: 'h264,hevc,h265,vp8,vp9,av1',
    limits: upTo(3840, 2160),
    maxBitrate: 80000000,
  );
}
