// What the server is asked to transcode to for the app's own players.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/default_profile.dart';

void main() {
  TranscodingProfile hlsOf(PlayerOptions player) => defaultProfile(player).transcodingProfiles!.single;

  test('mpv takes HEVC before H.264, and surround up to 5.1', () {
    final hls = hlsOf(PlayerOptions.libMPV);
    expect(hls.protocol, MediaStreamProtocol.hls);
    expect(hls.container, 'ts');
    expect(hls.videoCodec, 'hevc,h264');
    expect(hls.audioCodec!.split(','), containsAll(['aac', 'mp3', 'mp2', 'ac3', 'eac3']));
    expect(hls.maxAudioChannels, '6');
  });

  test('the native player takes the same audio, but H.264 video only', () {
    // Its video goes through the device's own decoders, which may have no
    // HEVC; its audio through FFmpeg, which has everything listed.
    final hls = hlsOf(PlayerOptions.nativePlayer);
    expect(hls.videoCodec, 'h264');
    expect(hls.audioCodec, hlsOf(PlayerOptions.libMPV).audioCodec);
    expect(hls.maxAudioChannels, '6');
  });

  test('everything else in the profile is as it was', () {
    final profile = defaultProfile(PlayerOptions.libMPV);
    expect(profile.directPlayProfiles!.map((p) => p.type), [DlnaProfileType.video, DlnaProfileType.audio]);
    expect(profile.maxStreamingBitrate, 120000000);
    expect(
      profile.subtitleProfiles!.map((p) => p.format),
      containsAll(['vtt', 'ass', 'ssa', 'pgssub', 'dvdsub', 'dvbsub']),
    );
  });
}
