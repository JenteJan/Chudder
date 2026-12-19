import 'package:chopper/chopper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/playback/original_playback.dart';
import 'package:chudder/util/bitrate_helper.dart';

void main() {
  const body = PlaybackInfoDto(
    enableDirectPlay: true,
    mediaSourceId: 'film',
    audioStreamIndex: 2,
    subtitleStreamIndex: -1,
    startTimeTicks: 12345,
    deviceProfile: DeviceProfile(maxStreamingBitrate: 120000000, maxStaticBitrate: 100000000),
  );
  Response<PlaybackInfoResponse> plan({
    String id = 'film',
    int rate = 128032672,
    String reason = 'ContainerBitrateExceedsLimit',
    bool direct = false,
    String bitrates = 'VideoBitrate=119808000',
    List<MediaStream>? streams,
  }) => Response(
    http.Response('', 200),
    PlaybackInfoResponse(
      mediaSources: [
        MediaSourceInfo(
          id: id,
          bitrate: rate,
          supportsDirectPlay: direct,
          supportsDirectStream: direct,
          mediaStreams: streams,
          transcodingUrl: direct ? null : '/master.m3u8?$bitrates&TranscodeReasons=$reason',
        ),
      ],
    ),
  );

  test('Original retries the same source at its indexed rate and preserves track and position choices', () async {
    final calls = <PlaybackInfoDto>[];
    final direct = plan(direct: true);
    final result = await negotiatePlayback(
      body: body,
      quality: Bitrate.original,
      request: (request) async {
        calls.add(request);
        return calls.length == 1 ? plan() : direct;
      },
    );
    expect(result, same(direct));
    expect(calls, [body, body.copyWith(deviceProfile: body.deviceProfile!.copyWith(maxStreamingBitrate: 128032672))]);
  });

  test('no retry for forced conversion, caps, incompatible formats or smaller files', () async {
    for (final (request, quality, first) in [
      (body.copyWith(enableDirectPlay: false), Bitrate.original, plan()),
      (body.copyWith(maxStreamingBitrate: 80000000), Bitrate.original, plan()),
      (body, Bitrate.b120Mbps, plan()),
      (body, Bitrate.auto, plan()),
      (body, Bitrate.original, plan(reason: 'VideoRangeTypeNotSupported')),
      (body, Bitrate.original, plan(reason: 'ContainerBitrateExceedsLimit%2CVideoCodecNotSupported')),
      (body, Bitrate.original, plan(rate: 110000000)),
      (body, Bitrate.original, plan(direct: true)),
    ]) {
      var calls = 0;
      final result = await negotiatePlayback(
        body: request,
        quality: quality,
        request: (_) async {
          calls++;
          return first;
        },
      );
      expect(calls, 1);
      expect(result, same(first));
    }
  });

  test('no retry when the server held the plan to its own lower limit (a remote bitrate limit)', () async {
    for (final bitrates in ['VideoBitrate=19808000&AudioBitrate=192000', 'videoBitrate=8000000']) {
      final first = plan(bitrates: bitrates);
      var calls = 0;
      final result = await negotiatePlayback(
        body: body,
        quality: Bitrate.original,
        request: (_) async {
          calls++;
          return first;
        },
      );
      expect(calls, 1, reason: bitrates);
      expect(result, same(first));
    }
  });

  test('a copied lossless sound track below the ceiling is not mistaken for a server limit', () async {
    final first = plan(
      bitrates: 'VideoBitrate=104000000',
      streams: const [
        MediaStream(type: MediaStreamType.video, index: 0, bitRate: 120000000),
        MediaStream(type: MediaStreamType.audio, index: 1, bitRate: 640000),
        MediaStream(type: MediaStreamType.audio, index: 2, bitRate: 7500000),
      ],
    );
    final direct = plan(direct: true);
    var calls = 0;
    final result = await negotiatePlayback(
      body: body,
      quality: Bitrate.original,
      request: (_) async => ++calls == 1 ? first : direct,
    );
    expect(calls, 2);
    expect(result, same(direct));
  });

  test('preserves the original transcode if retry fails, changes versions or still needs conversion', () async {
    for (final retry in [null, plan(), plan(id: 'another', direct: true)]) {
      final first = plan();
      var calls = 0;
      final result = await negotiatePlayback(
        body: body,
        quality: Bitrate.original,
        request: (_) async {
          if (++calls == 1) return first;
          if (retry == null) throw Exception('offline');
          return retry;
        },
      );
      expect(calls, 2);
      expect(result, same(first));
    }
  });
}
