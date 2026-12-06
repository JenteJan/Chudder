import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/decoder_capabilities.dart';
import 'package:chudder/profiles/hardware_codec_profiles.dart';
import 'package:chudder/profiles/web_profile.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';

/// The profile sent with every playback request: what the player that will
/// play takes, from what this device's decoders take (see [DecodePolicy]).
final videoProfileProvider = Provider.autoDispose<DeviceProfile>((ref) {
  final player = ref.watch(videoPlayerProvider.select((value) => value.backend)) ?? PlayerOptions.platformDefaults;
  final settings = ref.watch(videoPlayerSettingsProvider);
  return defaultProfile(
    player,
    capabilities: ref.watch(decoderCapabilitiesProvider).value ?? DecoderCapabilities.current,
    softwareDecoding: settings.softwareDecodingFor(player),
  );
});

/// [videoProfileProvider] once the decoders are known: asked as the app
/// starts, so this is normally at once. A platform that does not answer
/// within a few seconds gets the permissive profile rather than a film that
/// does not start.
Future<DeviceProfile> loadVideoProfile(Ref ref) async {
  await DecoderCapabilities.load().timeout(const Duration(seconds: 3), onTimeout: () => null);
  return ref.read(videoProfileProvider);
}

DeviceProfile defaultProfile(
  PlayerOptions player, {
  DecoderCapabilities? capabilities,
  bool softwareDecoding = true,
  TargetPlatform? platform,
}) {
  if (kIsWeb) return webProfile;
  final policy = DecodePolicy(
    player: player,
    capabilities: capabilities,
    softwareDecoding: softwareDecoding,
    platform: platform ?? defaultTargetPlatform,
  );
  return DeviceProfile(
    maxStreamingBitrate: 120000000,
    maxStaticBitrate: 120000000,
    musicStreamingTranscodingBitrate: 384000,
    directPlayProfiles: [
      DirectPlayProfile(
        type: DlnaProfileType.video,
        videoCodec: policy.directPlayVideoCodecs,
      ),
      const DirectPlayProfile(
        type: DlnaProfileType.audio,
      ),
    ],
    transcodingProfiles: [hlsTranscodingProfile(player, policy: policy)],
    containerProfiles: const [],
    codecProfiles: policy.codecProfiles,
    subtitleProfiles: const [
      SubtitleProfile(format: 'vtt', method: SubtitleDeliveryMethod.$external),
      SubtitleProfile(format: 'ass', method: SubtitleDeliveryMethod.$external),
      SubtitleProfile(format: 'ssa', method: SubtitleDeliveryMethod.$external),
      SubtitleProfile(format: 'pgssub', method: SubtitleDeliveryMethod.$external),
      // Picture subtitles stay in the file and the player draws them.
      //
      // A format the profile does not mention leaves the server no way to
      // deliver it, so it burns the track into the video instead - and a
      // burned-in track rules out direct play, so a DVD rip that would
      // have played untouched is transcoded end to end for its subtitle.
      SubtitleProfile(format: 'dvdsub', method: SubtitleDeliveryMethod.embed),
      SubtitleProfile(format: 'dvbsub', method: SubtitleDeliveryMethod.embed),
    ],
  );
}

/// What the server transcodes to for [player]: HLS in MPEG-TS.
///
/// HEVC comes first where the device decodes it in hardware at 1080p or more
/// (see [DecodePolicy.transcodeVideoCodecs]): a source in HEVC whose audio
/// has to change keeps its picture as it is rather than being encoded again
/// as H.264, and a server allowed to encode HEVC sends a smaller stream for
/// the same picture. Where software decoding is allowed mpv decodes HEVC
/// whatever the hardware, so it comes first there too; the native player
/// only goes through the device's own decoders, so without knowing them it
/// stays on H.264, which every one of them has.
///
/// Surround stays surround up to 5.1 (AC-3 and E-AC-3 as they are, AAC
/// encoded in six channels) instead of being mixed down to stereo AAC on the
/// server; mpv mixes it down itself for a stereo output, and hands it on
/// untouched with passthrough. The native player decodes the audio with
/// FFmpeg too (Jellyfin's media3 decoder), so it takes the same audio.
TranscodingProfile hlsTranscodingProfile(PlayerOptions player, {DecodePolicy? policy}) => TranscodingProfile(
  audioCodec: 'aac,mp3,mp2,ac3,eac3',
  container: 'ts',
  maxAudioChannels: '6',
  protocol: MediaStreamProtocol.hls,
  type: DlnaProfileType.video,
  videoCodec: (policy ?? DecodePolicy(player: player)).transcodeVideoCodecs,
);
