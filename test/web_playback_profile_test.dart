import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/profiles/browser_video.dart';
import 'package:chudder/profiles/web_profile.dart';

const sdr = MediaStream(
  type: MediaStreamType.video,
  codec: 'hevc',
  videoRangeType: VideoRangeType.sdr,
  profile: 'Main 10',
  level: 150,
  bitDepth: 10,
  pixelFormat: 'yuv420p10le',
  width: 3840,
  height: 2160,
  bitRate: 1083264,
  realFrameRate: 24,
);

MediaSourceInfo source(MediaStream video, {String container = 'mkv'}) =>
    MediaSourceInfo(container: container, mediaStreams: [video]);

void main() {
  test('a timed-out result cannot overwrite a newer probe after eviction', () {
    fakeAsync((clock) {
      final cache = BrowserVideoCache();
      final query = browserVideoQuery(source(sdr))!;
      final old = Completer<bool?>();
      cache.lookup(query, (_) => old.future);
      clock.elapse(const Duration(milliseconds: 50));
      for (var i = 1; i <= 64; i++) {
        final other = browserVideoQuery(source(sdr.copyWith(bitRate: i)))!;
        cache.lookup(other, (_) async => true);
      }
      final fresh = cache.lookup(query, (_) async => false);
      old.complete(true);
      clock.flushMicrotasks();
      expect(cache.lookup(query, (_) => fail('missing probe')), same(fresh));
    });
  });

  for (final answer in [true, false]) {
    test('late $answer affects only subsequent decisions with no second wait', () {
      fakeAsync((clock) {
        final cache = BrowserVideoCache();
        final query = browserVideoQuery(source(sdr))!;
        final pending = Completer<bool?>();
        final answers = <bool?>[];
        final first = cache.lookup(query, (_) => pending.future);
        first.then(answers.add);
        expect(cache.lookup(query, (_) => fail('duplicate probe')), same(first));
        clock.elapse(const Duration(milliseconds: 49));
        expect(answers, isEmpty);
        clock.elapse(const Duration(milliseconds: 1));
        expect(answers, [null]);
        cache.lookup(query, (_) => fail('repeated probe')).then(answers.add);
        clock.flushMicrotasks();
        expect(answers, [null, null]);
        pending.complete(answer);
        clock.flushMicrotasks();
        cache.lookup(query, (_) => fail('late answer lost')).then(answers.add);
        clock.flushMicrotasks();
        expect(answers, [null, null, answer]);
      });
    });
  }

  test('query uses the container and selected SDR stream', () {
    final query = browserVideoQuery(source(sdr))!;
    expect(query.mime, 'video/x-matroska');
    expect(query.codec, 'hvc1.2.4.L150.B0');
    expect((query.width, query.height, query.bitrate, query.fps), (3840, 2160, 1083264, 24.0));
    final mp4 = browserVideoQuery(source(sdr.copyWith(codecTag: 'hev1'), container: 'mp4'))!;
    expect(mp4.codec, 'hev1.2.4.L150.B0');
    expect(browserVideoQuery(source(sdr.copyWith(codec: 'av1', profile: 'Main', level: 5)))!.codec, 'av01.0.05M.10');
  });

  test('no guesses for Dolby Vision, HDR10+, unknown levels, interlacing or missing metadata', () {
    for (final range in [
      VideoRangeType.hdr10,
      VideoRangeType.hlg,
      VideoRangeType.dovi,
      VideoRangeType.doviwithhdr10,
      VideoRangeType.hdr10plus,
    ]) {
      expect(browserVideoQuery(source(sdr.copyWith(videoRangeType: range))), isNull);
    }
    expect(browserVideoQuery(source(sdr.copyWith(level: 255))), isNull);
    expect(browserVideoQuery(source(sdr.copyWith(isInterlaced: true))), isNull);
    expect(browserVideoQuery(source(sdr.copyWith(bitRate: 0))), isNull);
    expect(browserVideoQuery(source(sdr, container: 'mp4')), isNull);
    expect(browserVideoQuery(source(sdr, container: 'webm')), isNull);
  });

  test('positive HEVC result changes only the relevant profile and level limits', () {
    final query = browserVideoQuery(source(sdr))!;
    final updated = webProfileForSupport(query, true);
    final rules = updated.codecProfiles!.singleWhere((r) => r.codec == 'hevc').conditions!;
    String? value(ProfileConditionValue key) => rules.singleWhere((c) => c.property == key).value;
    expect(value(ProfileConditionValue.videoprofile), 'main|main 10');
    expect(value(ProfileConditionValue.videolevel), '150');
    expect(value(ProfileConditionValue.videorangetype), 'SDR|HDR10|HLG');
    expect(updated.directPlayProfiles, webProfile.directPlayProfiles);
    expect(updated.transcodingProfiles, webProfile.transcodingProfiles);
    expect(updated.maxStreamingBitrate, webProfile.maxStreamingBitrate);
    expect(webProfileForSupport(query, null), same(webProfile));
  });

  test('unsupported HEVC leaves HLS fallback, AV1 and other codecs available', () {
    final query = browserVideoQuery(source(sdr))!;
    final updated = webProfileForSupport(query, false);
    final video = updated.directPlayProfiles!.where((p) => p.type == DlnaProfileType.video);
    expect(video.any((p) => p.videoCodec!.contains('hevc')), isFalse);
    expect(video.any((p) => p.videoCodec!.contains('av1')), isTrue);
    expect(updated.transcodingProfiles, webProfile.transcodingProfiles);
    expect(webProfile.directPlayProfiles!.first.videoCodec, contains('hevc'));
  });
}
