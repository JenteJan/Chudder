// What the server is asked to transcode to for the app's own players.

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/default_profile.dart';

void main() {
  TranscodingProfile hlsOf(PlayerOptions player) => defaultProfile(player).transcodingProfiles!.single;

  test('mpv takes HEVC before H.264, in fMP4 segments', () {
    final hls = hlsOf(PlayerOptions.libMPV);
    expect(hls.protocol, MediaStreamProtocol.hls);
    expect(hls.container, 'mp4');
    expect(hls.videoCodec, 'hevc,h264');
  });

  test('mpv keeps lossless and object audio as it is, up to 7.1', () {
    // Jellyfin copies these into fMP4 segments when the picture alone has
    // to be encoded; MPEG-TS carries none of TrueHD, DTS or FLAC.
    final hls = hlsOf(PlayerOptions.libMPV);
    expect(hls.audioCodec!.split(','), containsAll(['truehd', 'dts', 'eac3', 'ac3', 'flac']));
    expect(hls.maxAudioChannels, '8');
  });

  test('audio mpv has to have encoded is AAC, never a lossless codec', () {
    // The server encodes to the first codec it can when a track is not
    // copied (a TrueHD track over the audio bitrate it allows).
    final codecs = hlsOf(PlayerOptions.libMPV).audioCodec!.split(',');
    expect(codecs.first, 'aac');
    // Only what Jellyfin puts in an fMP4 segment: it drops the rest anyway.
    expect(codecs, everyElement(isIn(['aac', 'ac3', 'eac3', 'mp3', 'alac', 'flac', 'opus', 'dts', 'truehd'])));
  });

  test('the audio list fits the 40 characters Jellyfin takes in a stream address', () {
    // When the server encodes the audio it puts the whole list in the
    // playlist's AudioCodec, and answers 400 to one any longer.
    for (final player in PlayerOptions.values) {
      expect(hlsOf(player).audioCodec!.length, lessThanOrEqualTo(40), reason: '$player');
    }
  });

  test('the native player keeps MPEG-TS, surround up to 5.1 and H.264 video', () {
    // Its video goes through the device's own decoders, which may have no
    // HEVC; its audio through FFmpeg, which has everything listed. Its MP4
    // reader is not known to take TrueHD or DTS, so it stays on TS.
    final hls = hlsOf(PlayerOptions.nativePlayer);
    expect(hls.container, 'ts');
    expect(hls.videoCodec, 'h264');
    expect(hls.audioCodec!.split(','), containsAll(['aac', 'mp3', 'mp2', 'ac3', 'eac3']));
    expect(hls.audioCodec!.split(','), isNot(contains('truehd')));
    expect(hls.maxAudioChannels, '6');
  });

  test('on Linux mpv gets MPEG-TS too', () {
    // The system's mpv there: FFmpeg 6.1 does not find a place further on in
    // the server's fMP4, and the film was over without a picture.
    TranscodingProfile on(TargetPlatform platform) =>
        defaultProfile(PlayerOptions.libMPV, platform: platform).transcodingProfiles!.single;
    expect(on(TargetPlatform.linux).container, 'ts');
    expect(on(TargetPlatform.linux).videoCodec, 'hevc,h264');
    expect(on(TargetPlatform.linux).audioCodec!.split(',').first, 'aac');
    for (final platform in TargetPlatform.values.where((platform) => platform != TargetPlatform.linux)) {
      expect(on(platform).container, 'mp4', reason: '$platform');
    }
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
