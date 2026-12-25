import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/profiles/cast_devices.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/profiles/format_choices.dart';

import 'helpers/jellyfin_conditions.dart';

const _dolby = {PlaybackFormat.dolby: FormatChoice.original};

final _devices = [
  televisionCastProfile,
  sonyTelevisionCastProfile,
  softwareRendererCastProfile,
  for (final model in ['Chromecast', 'Chromecast HD', 'Chromecast Ultra', 'Google TV Streamer', 'BRAVIA 4K'])
    chromecastCastProfile(model),
];

bool _playsSound(CastDeviceProfile device, String container, String codec) =>
    device.plays.any((f) => f.containers.split(',').contains(container) && f.audio.split(',').contains(codec));

TranscodingProfile _video(DeviceProfile profile) =>
    profile.transcodingProfiles!.singleWhere((p) => p.type == DlnaProfileType.video);

void main() {
  for (final device in _devices) {
    group(device.name, () {
      test('every step has a way to play films and music', () {
        for (final step in CastStreamStep.values) {
          final profile = device.deviceProfile(step);
          expect(
            profile.transcodingProfiles!.map((p) => p.type),
            containsAll([DlnaProfileType.audio, DlnaProfileType.video]),
          );
          expect(
            profile.directPlayProfiles!.map((p) => p.type),
            containsAll([DlnaProfileType.audio, DlnaProfileType.video]),
          );
        }
      });

      test('only the original step allows the file itself, and only as it is', () {
        for (final step in CastStreamStep.values) {
          final body = CastStreamRequest(device: device, step: step).playbackInfo();
          expect(body.enableDirectPlay, step == CastStreamStep.original);
        }
        for (final changed in [
          CastStreamRequest(device: device, audioStreamIndex: 2),
          CastStreamRequest(device: device, burnInSubtitle: 3),
          CastStreamRequest(device: device, maxBitrate: 4000000),
        ]) {
          expect(changed.playbackInfo().enableDirectPlay, isFalse);
        }
      });

      test('the server is told which sound the file starts with, and may still send the file', () {
        final body = CastStreamRequest(device: device, fileAudioIndex: 2).playbackInfo();
        expect(body.audioStreamIndex, 2);
        expect(body.enableDirectPlay, !device.hls);
        expect(CastStreamRequest(device: device, fileAudioIndex: 2, audioStreamIndex: 3).playbackInfo().audioStreamIndex, 3);
      });

      test('the last step encodes for real', () {
        final body = CastStreamRequest(device: device, step: CastStreamStep.safe).playbackInfo();
        expect(body.allowVideoStreamCopy, isFalse);
        expect(body.allowAudioStreamCopy, isFalse);
        expect(_video(body.deviceProfile!).videoCodec, 'h264');
        expect(_video(body.deviceProfile!).audioCodec, 'aac');
      });

      test('sound is not copied beside an encoded picture from the middle of a film', () {
        bool? copies({int? burnIn, Duration start = Duration.zero}) => CastStreamRequest(
          device: device,
          burnInSubtitle: burnIn,
          startPosition: start,
        ).playbackInfo().allowAudioStreamCopy;
        expect(copies(burnIn: 3, start: const Duration(minutes: 5)), isFalse);
        expect(copies(burnIn: 3), isNull);
        expect(copies(start: const Duration(minutes: 5)), isNull);
      });

      test('no subtitle is said out loud', () {
        expect(CastStreamRequest(device: device).playbackInfo().subtitleStreamIndex, -1);
        final drawn = CastStreamRequest(device: device, burnInSubtitle: 3).playbackInfo();
        expect(drawn.subtitleStreamIndex, 3);
        expect(drawn.alwaysBurnInSubtitleWhenTranscoding, isTrue);
      });
    });
  }

  group('a television', () {
    final profile = televisionCastProfile.deviceProfile(CastStreamStep.original);

    for (final file in const [
      VideoFile(
        codec: 'hevc',
        level: 153,
        width: 3840,
        height: 2160,
        bitDepth: 10,
        rangeType: 'HDR10',
        label: '4K HDR',
      ),
      VideoFile(codec: 'hevc', level: 153, width: 1920, height: 804, bitDepth: 10, label: '1080p marked 5.1'),
      VideoFile(codec: 'h264', level: 51, width: 1920, height: 1080, bitDepth: 8, label: 'remux'),
      VideoFile(codec: 'hevc', width: 3840, height: 2160, bitDepth: 10, rangeType: 'DOVIWithHDR10', label: 'DV 8.1'),
      VideoFile(codec: 'av1', width: 3840, height: 2160, bitDepth: 10, rangeType: 'HDR10'),
    ]) {
      test('gets $file as it is', () => expect(playsDirectly(profile, file), isTrue));
    }

    test('does not get Dolby Vision without a picture under it', () {
      const file = VideoFile(codec: 'hevc', width: 3840, height: 2160, bitDepth: 10, rangeType: 'DOVI');
      expect(playsDirectly(profile, file), isFalse);
    });

    test('gets DTS and TrueHD converted, with the picture kept', () {
      expect(_playsSound(televisionCastProfile, 'mkv', 'dts'), isFalse);
      expect(_playsSound(televisionCastProfile, 'mkv', 'truehd'), isFalse);
      final repack = _video(profile);
      expect(repack.videoCodec!.split(','), containsAll(['h264', 'hevc']));
      expect(repack.audioCodec!.split(',').first, 'ac3');
      expect(repack.maxAudioChannels, '6');
      const request = CastStreamRequest(device: televisionCastProfile, sourceVideoCodec: 'hevc');
      final decision = CastStreamDecision.fromTranscodingUrl('/v/stream.mkv?TranscodeReasons=AudioCodecNotSupported');
      expect(request.encodesVideo(decision), isFalse);
      expect(request.playbackInfo().maxStreamingBitrate, televisionCastProfile.maxBitrate);
    });
  });

  group('a Chromecast', () {
    bool plays(String model, VideoFile file) =>
        playsDirectly(chromecastCastProfile(model).deviceProfile(CastStreamStep.original), file);
    const film = VideoFile(codec: 'h264', level: 51, width: 1920, height: 1080, bitDepth: 8);
    const hdr = VideoFile(codec: 'hevc', level: 153, width: 1920, height: 804, bitDepth: 10, rangeType: 'HDR10');
    const uhd = VideoFile(codec: 'hevc', level: 153, width: 3840, height: 2160, bitDepth: 10, rangeType: 'HDR10');
    const broadcast = VideoFile(codec: 'h264', width: 1920, height: 1080, bitDepth: 8, interlaced: true);

    test('of the first three generations gets H.264 only: the rest plays there without a picture', () {
      for (final name in ['Chromecast', 'Eureka Dongle']) {
        expect(plays(name, film), isTrue);
        expect(plays(name, broadcast), isTrue);
        expect(plays(name, hdr), isFalse);
      }
    });

    test('HD gets HDR as it is, up to 1080p', () {
      expect(plays('Chromecast HD', film), isTrue);
      expect(plays('Chromecast HD', hdr), isTrue);
      expect(plays('Chromecast HD', uhd), isFalse);
      expect(plays('Chromecast HD', broadcast), isFalse);
    });

    test('made for 4K gets 4K, and so does a television with Cast in it', () {
      for (final name in ['Chromecast Ultra', 'Chromecast with Google TV', 'Google TV Streamer', 'BRAVIA 4K']) {
        expect(plays(name, uhd), isTrue, reason: name);
      }
    });

    test('gets Dolby only where the viewer says it sounds', () {
      expect(_playsSound(chromecastCastProfile('Chromecast HD'), 'mkv', 'eac3'), isFalse);
      expect(_playsSound(chromecastCastProfile('Chromecast HD', choices: _dolby), 'mkv', 'eac3'), isTrue);
      expect(_playsSound(chromecastCastProfile('Chromecast HD', choices: _dolby), 'mkv', 'dts'), isFalse);
      final repack = _video(chromecastCastProfile('Chromecast HD').deviceProfile(CastStreamStep.original));
      expect(repack.audioCodec, 'aac,mp3');
      expect(repack.videoCodec!.split(','), contains('hevc'));
    });
  });

  test('an encode is held to 1080p and a rate worth its source', () {
    const request = CastStreamRequest(
      device: televisionCastProfile,
      sourceVideoCodec: 'vc1',
      sourceVideoBitrate: 5000000,
    );
    // The server only names the sound; the picture cannot be repacked either.
    final decision = CastStreamDecision.fromTranscodingUrl('/v/stream.mkv?TranscodeReasons=AudioCodecNotSupported');
    expect(request.encodesVideo(decision), isTrue);
    final body = request.playbackInfo(encodesVideo: true);
    expect(body.maxStreamingBitrate, 11000000);
    expect(_video(body.deviceProfile!).videoCodec, 'h264');
    expect(
      playsDirectly(body.deviceProfile!, const VideoFile(codec: 'h264', level: 51, width: 3840, height: 2160)),
      isFalse,
    );
  });

  test('a quality the viewer picked is what is asked for', () {
    const request = CastStreamRequest(device: televisionCastProfile, maxBitrate: 4000000);
    expect(request.playbackInfo().maxStreamingBitrate, 4000000);
    expect(request.playbackInfo(encodesVideo: true).maxStreamingBitrate, 4000000);
  });

  test('the server says why', () {
    final decision = CastStreamDecision.fromTranscodingUrl(
      '/videos/1/stream.mkv?TranscodeReasons=ContainerNotSupported,%20VideoRangeTypeNotSupported',
    );
    expect(decision.reasons, {'ContainerNotSupported', 'VideoRangeTypeNotSupported'});
    expect(decision.encodesVideo, isTrue);
    expect(
      CastStreamDecision.fromTranscodingUrl('/v/s.mkv?TranscodeReasons=ContainerNotSupported').encodesVideo,
      isFalse,
    );
  });

  group('settling on a stream', () {
    late List<PlaybackInfoDto> asked;
    setUp(() => asked = []);

    Future<CastStream?> settle(CastStreamRequest request, MediaSourceInfo? answer) => resolveCastStream(
      request,
      (body) async {
        asked.add(body);
        return answer;
      },
      userId: 'user',
      mediaSourceId: 'source',
    );

    MediaSourceInfo converted(String reasons) =>
        MediaSourceInfo(id: 'source', transcodingUrl: '/v/stream.mkv?TranscodeReasons=$reasons');

    test('takes the original when offered', () async {
      final stream = await settle(
        const CastStreamRequest(device: televisionCastProfile),
        const MediaSourceInfo(id: 'source', supportsDirectPlay: true),
      );
      expect(stream!.decision.original, isTrue);
      expect(stream.step, CastStreamStep.original);
      expect(asked.single.mediaSourceId, 'source');
    });

    test('a converted sound is asked for once, and never twice in the same form', () async {
      final stream = await settle(
        const CastStreamRequest(device: televisionCastProfile, sourceVideoCodec: 'hevc'),
        converted('AudioCodecNotSupported'),
      );
      expect(asked, hasLength(1));
      expect(stream!.step.next, CastStreamStep.safe);
    });

    test('a picture that has to be encoded is asked for again with limits', () async {
      await settle(
        const CastStreamRequest(device: televisionCastProfile, sourceVideoCodec: 'hevc', sourceVideoBitrate: 4000000),
        converted('VideoRangeTypeNotSupported'),
      );
      expect(asked.map((body) => body.maxStreamingBitrate), [televisionCastProfile.maxBitrate, 9000000]);
    });

    test('a picture of unknown bitrate is not held against a limit', () async {
      Future<String> url(CastStreamRequest request) async => (await settle(
        request,
        const MediaSourceInfo(
          transcodingUrl: '/v/s.mkv?a=1&VideoBitrate=5000&b=2&TranscodeReasons=AudioCodecNotSupported',
        ),
      ))!.conversionUrl!;
      expect(
        await url(const CastStreamRequest(device: televisionCastProfile, sourceVideoCodec: 'hevc')),
        '/v/s.mkv?a=1&b=2&TranscodeReasons=AudioCodecNotSupported',
      );
      for (final limited in const [
        CastStreamRequest(device: televisionCastProfile, sourceVideoCodec: 'hevc', sourceVideoBitrate: 9),
        CastStreamRequest(device: televisionCastProfile, sourceVideoCodec: 'hevc', maxBitrate: 9),
        CastStreamRequest(device: televisionCastProfile, sourceVideoCodec: 'vc1'),
      ]) {
        expect(await url(limited), contains('VideoBitrate=5000'));
      }
    });

    test('an original offered to a step that ruled it out is not taken', () async {
      final stream = await settle(
        const CastStreamRequest(device: televisionCastProfile, step: CastStreamStep.safe),
        const MediaSourceInfo(id: 'source', supportsDirectPlay: true),
      );
      expect(stream, isNull);
    });

    test('no answer is no stream', () async {
      expect(await settle(const CastStreamRequest(device: televisionCastProfile), null), isNull);
    });
  });

  test('a renderer is known by what it says it is', () {
    expect(dlnaCastProfile(manufacturer: 'LG Electronics', model: 'LG TV'), televisionCastProfile);
    expect(dlnaCastProfile(manufacturer: 'Sony Corporation', model: 'BRAVIA 4K'), sonyTelevisionCastProfile);
    expect(dlnaCastProfile(manufacturer: 'XBMC Foundation', model: 'Kodi'), softwareRendererCastProfile);
    expect(dlnaCastProfile(), televisionCastProfile);
  });
}
