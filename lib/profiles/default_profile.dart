import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/browser_video.dart' show BrowserFormats;
import 'package:chudder/profiles/decoder_capabilities.dart';
import 'package:chudder/profiles/format_choices.dart';
import 'package:chudder/profiles/hardware_codec_profiles.dart';
import 'package:chudder/profiles/web_profile.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/wrappers/players/mpv_renderer.dart';

/// The profile sent with every playback request: what the player that will
/// play takes, from what this device's decoders take (see [DecodePolicy]).
final videoProfileProvider = Provider.autoDispose<DeviceProfile>((ref) {
  final player = ref.watch(videoPlayerSettingsProvider.select((value) => value.wantedPlayer));
  return ref.watch(playerProfileProvider(player));
});

/// Whether mpv shows Dolby Vision profile 5 in its right colours: the next
/// film is to be drawn with gpu-next, and gpu-next is what mpv last came up
/// with ([inUse]). Until a player was made, or where gpu-next could not start
/// and gpu took over, the server converts it.
bool showsDolbyVisionColours(VideoPlayerSettingsModel settings, String? inUse) =>
    settings.hardwareAccel && settings.mpvRenderer == mpvGpuNext && inUse == mpvGpuNext;

/// [showsDolbyVisionColours] as it is now.
final dolbyVisionColoursProvider = Provider.autoDispose<bool>((ref) {
  void changed() => ref.invalidateSelf();
  mpvRendererInUse.addListener(changed);
  ref.onDispose(() => mpvRendererInUse.removeListener(changed));
  return ref.watch(
    videoPlayerSettingsProvider.select((value) => showsDolbyVisionColours(value, mpvRendererInUse.value)),
  );
});

/// What one of this device's players takes, with what the viewer or a test
/// says about a format over what the decoders claim.
final playerProfileProvider = Provider.autoDispose.family<DeviceProfile, PlayerOptions>((ref, player) {
  final profile = defaultProfile(
    player,
    capabilities: ref.watch(decoderCapabilitiesProvider).value ?? DecoderCapabilities.current,
    softwareDecoding: ref.watch(videoPlayerSettingsProvider.select((value) => value.softwareDecodingFor(player))),
    dolbyVisionColours: player == PlayerOptions.libMPV && ref.watch(dolbyVisionColoursProvider),
  );
  if (kIsWeb) return profile;
  final settings = ref.watch(clientSettingsProvider);
  return profile.withFormatChoices(settings.playerFormatChoices(player.name));
});

/// [videoProfileProvider] once the decoders are known: asked as the app
/// starts, so this is normally at once. A platform that does not answer
/// within a few seconds gets the permissive profile rather than a film that
/// does not start.
Future<DeviceProfile> loadVideoProfile(Ref ref, {BrowserFormats? browser}) async {
  if (kIsWeb && browser != null) return browserPlaybackProfile(browser);
  await DecoderCapabilities.load().timeout(const Duration(seconds: 3), onTimeout: () => null);
  return ref.read(videoProfileProvider);
}

DeviceProfile defaultProfile(
  PlayerOptions player, {
  DecoderCapabilities? capabilities,
  bool softwareDecoding = true,
  bool dolbyVisionColours = false,
  TargetPlatform? platform,
}) {
  if (kIsWeb) return thisBrowserProfile();
  final policy = DecodePolicy(
    player: player,
    capabilities: capabilities,
    softwareDecoding: softwareDecoding,
    platform: platform ?? defaultTargetPlatform,
    dolbyVisionColours: dolbyVisionColours,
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
    transcodingProfiles: [hlsTranscodingProfile(player, policy: policy, platform: platform)],
    containerProfiles: const [],
    codecProfiles: policy.codecProfiles,
    subtitleProfiles: [
      const SubtitleProfile(format: 'vtt', method: SubtitleDeliveryMethod.$external),
      const SubtitleProfile(format: 'ass', method: SubtitleDeliveryMethod.$external),
      const SubtitleProfile(format: 'ssa', method: SubtitleDeliveryMethod.$external),
      // The app draws one from its file, but is not over the native player,
      // which reads it only inside the film. Of a conversion the server then
      // draws it into the picture.
      SubtitleProfile(
        format: 'pgssub',
        method:
            player == PlayerOptions.nativePlayer ? SubtitleDeliveryMethod.embed : SubtitleDeliveryMethod.$external,
      ),
      // Picture subtitles stay in the file and the player draws them.
      //
      // A format the profile does not mention leaves the server no way to
      // deliver it, so it burns the track into the video instead - and a
      // burned-in track rules out direct play, so a DVD rip that would
      // have played untouched is transcoded end to end for its subtitle.
      const SubtitleProfile(format: 'dvdsub', method: SubtitleDeliveryMethod.embed),
      const SubtitleProfile(format: 'dvbsub', method: SubtitleDeliveryMethod.embed),
    ],
  );
}

/// Audio taken in an MPEG-TS segment; the server sends no lossless audio
/// there.
const tsAudioCodecs = 'aac,mp3,mp2,ac3,eac3';

/// Audio the server may send in an fMP4 segment, first the one it encodes
/// to when the track cannot go as it is.
///
/// Jellyfin (10.9 on, DTS from 10.10) stream-copies each of these into fMP4
/// HLS, lossless and object audio included: TrueHD (Atmos rides inside it),
/// DTS with its HD and DTS:X extensions, E-AC-3 with JOC. In TS segments the
/// server encodes TrueHD and DTS to AAC.
///
/// The list goes into the stream's address as it is whenever the server
/// encodes the audio, and Jellyfin turns away an AudioCodec over 40
/// characters (400 on the playlist, so the film does not start): ALAC, the
/// rarest, is left out to keep it under.
const fmp4AudioCodecs = 'aac,ac3,eac3,dts,truehd,flac,opus,mp3';

/// What the server transcodes to for [player]: HLS, in fMP4 segments for
/// mpv and MPEG-TS for the native player.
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
/// mpv gets fMP4 segments so that a film whose picture has to be encoded
/// keeps its sound exactly as it is: TrueHD, DTS(-HD) and FLAC are copied
/// bit for bit next to the new picture, up to 7.1, and passthrough hands
/// them to the receiver as before. The server only copies a track whose
/// bitrate fits what it sets aside for audio, which for TrueHD usually takes
/// a quality setting above 20 Mbps; under that it encodes AAC, as in TS.
/// Audio that is encoded stays surround (AAC in as many channels, AC-3 and
/// E-AC-3 up to 5.1); mpv mixes it down itself for a stereo output.
///
/// The native player keeps MPEG-TS and 5.1: its own MP4 reader is not known
/// to take TrueHD or DTS in fMP4. It decodes the audio with FFmpeg too
/// (Jellyfin's media3 decoder), so it takes the same TS audio.
///
/// On Linux mpv gets TS as well. It is the system's own there, and the FFmpeg
/// 6.1 under the one of Ubuntu 24.04 does not find a place further on in the
/// server's fMP4: it ran through every piece to the end without a picture,
/// and the film was over.
TranscodingProfile hlsTranscodingProfile(PlayerOptions player, {DecodePolicy? policy, TargetPlatform? platform}) {
  final fmp4 = player == PlayerOptions.libMPV && (platform ?? defaultTargetPlatform) != TargetPlatform.linux;
  return TranscodingProfile(
    audioCodec: fmp4 ? fmp4AudioCodecs : tsAudioCodecs,
    container: fmp4 ? 'mp4' : 'ts',
    maxAudioChannels: fmp4 ? '8' : '6',
    protocol: MediaStreamProtocol.hls,
    type: DlnaProfileType.video,
    videoCodec: (policy ?? DecodePolicy(player: player)).transcodeVideoCodecs,
  );
}
