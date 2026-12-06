import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/web_profile.dart';
import 'package:chudder/providers/video_player_provider.dart';

final videoProfileProvider = StateProvider.autoDispose<DeviceProfile>((ref) =>
    defaultProfile(ref.read(videoPlayerProvider.select((value) => value.backend)) ?? PlayerOptions.platformDefaults));

DeviceProfile defaultProfile(PlayerOptions player) => kIsWeb
    ? webProfile
    : DeviceProfile(
        maxStreamingBitrate: 120000000,
        maxStaticBitrate: 120000000,
        musicStreamingTranscodingBitrate: 384000,
        directPlayProfiles: const [
          DirectPlayProfile(
            type: DlnaProfileType.video,
          ),
          DirectPlayProfile(
            type: DlnaProfileType.audio,
          )
        ],
        transcodingProfiles: [hlsTranscodingProfile(player)],
        containerProfiles: const [],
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

/// What the server transcodes to for [player]: HLS in MPEG-TS.
///
/// mpv - the player on every platform - decodes whatever FFmpeg does, in
/// software where the hardware cannot. So HEVC comes first: a source in HEVC
/// whose audio has to change keeps its picture as it is rather than being
/// encoded again as H.264, and a server allowed to encode HEVC sends a
/// smaller stream for the same picture. Surround stays surround up to 5.1
/// (AC-3 and E-AC-3 as they are, AAC encoded in six channels) instead of
/// being mixed down to stereo AAC on the server; mpv mixes it down itself for
/// a stereo output, and hands it on untouched with passthrough.
///
/// The native player (ExoPlayer, on a television) decodes the audio with
/// FFmpeg too (Jellyfin's media3 decoder), so it takes the same audio. Its
/// video only goes through the device's own decoders, which cannot be asked
/// from here, so it stays on H.264, which every one of them has.
TranscodingProfile hlsTranscodingProfile(PlayerOptions player) => TranscodingProfile(
      audioCodec: 'aac,mp3,mp2,ac3,eac3',
      container: 'ts',
      maxAudioChannels: '6',
      protocol: MediaStreamProtocol.hls,
      type: DlnaProfileType.video,
      videoCodec: player == PlayerOptions.nativePlayer ? 'h264' : 'hevc,h264',
    );
