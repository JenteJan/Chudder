import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/browser_video.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/profiles/web_profile.dart';
import 'package:chudder/util/subtitle_track_selection.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';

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
      final cache = BrowserAnswers<BrowserVideo>();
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
        final cache = BrowserAnswers<BrowserVideo>();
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
      // A no from the browser holds for these too; a yes changes nothing.
      expect(browserVideoQuery(source(sdr.copyWith(videoRangeType: range)))!.certain, isFalse);
      expect(browserStreamQuery(source(sdr.copyWith(videoRangeType: range))), isNull);
    }
    expect(browserVideoQuery(source(sdr))!.certain, isTrue);
    expect(browserVideoQuery(source(sdr.copyWith(level: 255))), isNull);
    expect(browserVideoQuery(source(sdr.copyWith(isInterlaced: true))), isNull);
    expect(browserVideoQuery(source(sdr.copyWith(bitRate: 0)))!.certain, isFalse);
    expect(browserStreamQuery(source(sdr.copyWith(bitRate: 0))), isNull);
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

  group('only the sound is converted', () {
    const surround = (
      mkv: true,
      mkvSound: <String>[],
      mp4Sound: <String>[],
      streamSound: ['opus', 'flac'],
      channels: 6,
    );
    const stereo = assumedAbilities;
    final main = sdr.copyWith(profile: 'Main', level: 120, bitDepth: 8, pixelFormat: 'yuv420p');
    TranscodingProfile target(DeviceProfile p) =>
        p.transcodingProfiles!.singleWhere((t) => t.type == DlnaProfileType.video);
    bool asksForFile(DeviceProfile p, String codec) => p.directPlayProfiles!
        .where((d) => d.type == DlnaProfileType.video)
        .any((d) => d.videoCodec!.split(',').contains(codec));
    String? rule(DeviceProfile p, ProfileConditionValue key) => p.codecProfiles!
        .singleWhere((r) => r.codec == 'hevc')
        .conditions!
        .singleWhere((c) => c.property == key)
        .value;

    test('the picture is asked about whatever file it is in', () {
      for (final container in ['mkv', 'mp4', 'ts', 'avi']) {
        expect(browserStreamQuery(source(sdr, container: container))?.codec, 'hvc1.2.4.L150.B0', reason: container);
      }
      // As it is in the file it may not play, the server marks it anew.
      expect(browserFormats(source(sdr.copyWith(codecTag: 'dvh1'), container: 'mp4')).file, isNull);
      expect(browserFormats(source(sdr.copyWith(codecTag: 'dvh1'), container: 'mp4')).stream, isNotNull);
      expect(browserStreamQuery(source(sdr.copyWith(videoRangeType: VideoRangeType.hdr10))), isNull);
      expect(browserStreamQuery(source(sdr.copyWith(codec: 'h264'))), isNull);
    });

    test('HEVC and AV1 go along as they are, H.264 stays the one to convert to', () {
      for (final (video, codec) in [(main, 'hevc'), (sdr.copyWith(codec: 'av1', profile: 'Main', level: 8), 'av1')]) {
        final kept = withPictureKept(webProfile, browserStreamQuery(source(video))!, surround, playsFile: true);
        expect(target(kept).container, 'mp4');
        expect(target(kept).videoCodec, 'h264,$codec');
        expect(target(kept).audioCodec, 'aac,opus,flac');
        expect(target(kept).maxAudioChannels, '6');
        expect(kept.directPlayProfiles, webProfile.directPlayProfiles);
        expect(kept.codecProfiles, webProfile.codecProfiles);
        // Music is left alone.
        expect(
          kept.transcodingProfiles!.where((t) => t.type == DlnaProfileType.audio),
          webProfile.transcodingProfiles!.where((t) => t.type == DlnaProfileType.audio),
        );
      }
    });

    test('two speakers get stereo, and only sound the browser takes', () {
      final kept = withPictureKept(webProfile, browserStreamQuery(source(main))!, stereo, playsFile: true);
      expect(target(kept).audioCodec, 'aac');
      expect(target(kept).maxAudioChannels, '2');
    });

    test('limits widened for the stream let no file through that may not play', () {
      final query = browserStreamQuery(source(sdr))!;
      final unknown = withPictureKept(webProfile, query, surround, playsFile: false);
      expect(rule(unknown, ProfileConditionValue.videoprofile), 'main|main 10');
      expect(rule(unknown, ProfileConditionValue.videolevel), '150');
      expect(asksForFile(unknown, 'hevc'), isFalse);
      expect(asksForFile(unknown, 'h264'), isTrue);
      final plays = withPictureKept(webProfile, query, surround, playsFile: true);
      expect(asksForFile(plays, 'hevc'), isTrue);
      // Within the ordinary limits nothing changes for the file.
      final ordinary = withPictureKept(webProfile, browserStreamQuery(source(main))!, surround, playsFile: false);
      expect(asksForFile(ordinary, 'hevc'), isTrue);
    });

    test('a browser that gives no answer keeps the conversion it had', () async {
      expect(await browserPlaybackProfile(browserFormats(source(sdr))), same(webProfile));
      expect(await browserPlaybackProfile((file: null, stream: null)), same(webProfile));
    });
  });

  group('what the browser says it plays', () {
    const edge = (
      mkv: true,
      mkvSound: ['flac', 'mp3', 'ac3', 'eac3'],
      mp4Sound: ['flac', 'mp3', 'ac3', 'eac3'],
      streamSound: ['opus', 'flac', 'ac3', 'eac3'],
      channels: 2,
    );
    Iterable<DirectPlayProfile> video(DeviceProfile p) =>
        p.directPlayProfiles!.where((d) => d.type == DlnaProfileType.video);

    test('sound it plays in an MKV or MP4 is asked for as it is', () {
      final profile = webProfileForBrowser(edge);
      expect(video(profile).first.container, 'mkv,webm');
      expect(video(profile).first.audioCodec, 'vorbis,opus,aac,flac,mp3,ac3,eac3');
      expect(
        video(profile).singleWhere((d) => d.container == 'mp4,m4v').audioCodec,
        'aac,mp3,mp2,opus,flac,vorbis,ac3,eac3',
      );
      expect(webProfileForBrowser(assumedAbilities), same(webProfile));
    });

    test('a browser without MKV is not sent one', () {
      final profile = webProfileForBrowser((
        mkv: false,
        mkvSound: const [],
        mp4Sound: const [],
        streamSound: const [],
        channels: 2,
      ));
      expect(video(profile).any((d) => d.container!.contains('mkv')), isFalse);
      expect(video(profile).any((d) => d.container!.contains('webm')), isTrue);
    });

    test('H.264 is asked about too: 10-bit it does not play is converted, not passed on', () {
      final high10 = sdr.copyWith(codec: 'h264', profile: 'High 10', level: 31);
      final query = browserVideoQuery(source(high10))!;
      expect(query.codec, 'avc1.6e001f');
      expect(browserStreamQuery(source(high10)), isNull);
      bool eightBitOnly(DeviceProfile p) => p.codecProfiles!
          .where((r) => r.codec == 'h264')
          .expand((r) => r.conditions!)
          .any((c) => c.property == ProfileConditionValue.videobitdepth);
      expect(eightBitOnly(webProfileForSupport(query, false)), isTrue);
      expect(eightBitOnly(webProfileForSupport(query, true)), isFalse);
      final high = browserVideoQuery(source(sdr.copyWith(codec: 'h264', profile: 'High', level: 40, bitDepth: 8)))!;
      expect(high.codec, 'avc1.640028');
      expect(eightBitOnly(webProfileForSupport(high, false)), isFalse);
    });

    test('the sound codecs fit in the address the server takes', () {
      final query = browserStreamQuery(source(sdr))!;
      final target = withPictureKept(
        webProfile,
        query,
        edge,
        playsFile: true,
      ).transcodingProfiles!.singleWhere((t) => t.type == DlnaProfileType.video);
      expect(target.audioCodec, 'aac,opus,flac,ac3,eac3');
      expect(target.audioCodec!.length, lessThanOrEqualTo(40));
    });
  });

  group('subtitles', () {
    test('text tracks come as files and nothing is declared inside the stream', () {
      final profiles = webProfile.subtitleProfiles!;
      expect(profiles.where((p) => p.method == SubtitleDeliveryMethod.embed), isEmpty);
      expect(
        {for (final p in profiles) p.format: p.method},
        {
          'vtt': SubtitleDeliveryMethod.$external,
          'ass': SubtitleDeliveryMethod.$external,
          'ssa': SubtitleDeliveryMethod.$external,
          // Pictures the app reads and draws itself: the film is not
          // transcoded to have them drawn in.
          'pgssub': SubtitleDeliveryMethod.$external,
          'dvdsub': SubtitleDeliveryMethod.$external,
        },
      );
      // DVB the app cannot read: it stays drawn in by the server.
      expect(profiles.map((p) => p.format), isNot(contains('dvbsub')));
      expect(webProfileForSupport(browserVideoQuery(source(sdr))!, false).subtitleProfiles, profiles);
      expect(webProfileForSupport(browserVideoQuery(source(sdr))!, true).subtitleProfiles, profiles);
    });

    test('a picture track the app could not read: drawn in by the server, as before', () {
      for (final profile in [webProfile, webProfileForSupport(browserVideoQuery(source(sdr))!, false)]) {
        final drawnIn = withPictureSubtitlesDrawnIn(profile, serverDraws: true);
        expect(drawnIn.subtitleProfiles!.map((p) => p.format), ['vtt', 'ass', 'ssa']);
        // Only the subtitles change: the film is still played as before.
        expect(drawnIn.copyWith(subtitleProfiles: profile.subtitleProfiles), profile);
        expect(withPictureSubtitlesDrawnIn(profile, serverDraws: false), same(profile));
      }
      // A profile without them is left alone.
      final text = webProfile.copyWith(subtitleProfiles: webProfile.subtitleProfiles!.take(3).toList());
      expect(withPictureSubtitlesDrawnIn(text, serverDraws: true), same(text));
    });

    test('the other platforms keep their own subtitle profile', () {
      for (final player in PlayerOptions.values) {
        for (final platform in [TargetPlatform.android, TargetPlatform.windows, TargetPlatform.iOS]) {
          expect(
            [
              for (final p in defaultProfile(player, platform: platform).subtitleProfiles!) '${p.format}:${p.method}',
            ],
            [
              'vtt:${SubtitleDeliveryMethod.$external}',
              'ass:${SubtitleDeliveryMethod.$external}',
              'ssa:${SubtitleDeliveryMethod.$external}',
              // Read from a file by the app, which is not over the native player.
              'pgssub:${player == PlayerOptions.nativePlayer ? SubtitleDeliveryMethod.embed : SubtitleDeliveryMethod.$external}',
              'dvdsub:${SubtitleDeliveryMethod.embed}',
              'dvbsub:${SubtitleDeliveryMethod.embed}',
            ],
            reason: '$player on $platform',
          );
        }
      }
    });

    test('a browser draws no picture subtitle: the app draws DVD as well as PGS there', () {
      const tv = VideoOutputPlan(textureVo: 'mediacodec_embed');
      expect(appDrawsPictureSubtitles(browser: true, plan: VideoOutputPlan.plain), isTrue);
      expect(appDrawsPictureSubtitles(browser: false, plan: tv), isTrue);
      // A computer or a phone: mpv draws them, as before.
      expect(appDrawsPictureSubtitles(browser: false, plan: VideoOutputPlan.plain), isFalse);
      expect(appDrawsPictureSubtitles(browser: false, plan: const VideoOutputPlan(hwdec: 'mediacodec')), isFalse);
    });

    const base = '/Videos/item/source/Subtitles/3/0/Stream';

    test('a browser and mpv are given the same file, key and all', () {
      for (final browser in [true, false]) {
        expect(subtitleDeliveryPath('$base.vtt?ApiKey=k', browser: browser), '$base.srt?ApiKey=k');
        expect(subtitleDeliveryPath('$base.ass?ApiKey=k', browser: browser), '$base.ass?ApiKey=k');
        expect(subtitleDeliveryPath('$base.ssa', browser: browser), '$base.ssa');
      }
    });

    test('a browser gets no address for a track the server did not hand out', () {
      expect(subtitleDeliveryPath(null, browser: true), isNull);
      expect(subtitleDeliveryPath('', browser: true), isNull);
    });

    test('mpv keeps the empty address it always had', () {
      expect(subtitleDeliveryPath(null, browser: false), '');
      expect(subtitleDeliveryPath('', browser: false), '');
    });

    SubStreamModel sub(int index, {String? url, bool external = false, String codec = 'subrip'}) => SubStreamModel(
      name: '',
      id: '$index',
      title: '',
      displayTitle: '',
      language: 'eng',
      codec: codec,
      isDefault: false,
      isExternal: external,
      index: index,
      url: url,
    );

    test('the browser lists no tracks, so a track inside the film is loaded as a file', () {
      final embedded = sub(2, url: 'https://server$base.vtt');
      final file = sub(3, url: 'https://server$base.vtt', external: true);
      final streams = [SubStreamModel.no(), embedded, file];
      expect(resolveSubtitlePick(streams: streams, wanted: embedded, playerTrackCount: 0), const SubtitlePick.file());
      expect(resolveSubtitlePick(streams: streams, wanted: file, playerTrackCount: 0), const SubtitlePick.file());
      // Burned into the picture: nothing to load, nothing to guess.
      final burned = sub(2);
      expect(
        resolveSubtitlePick(streams: [SubStreamModel.no(), burned], wanted: burned, playerTrackCount: 0),
        const SubtitlePick.none(),
      );
    });

    test('a picture track handed out as a file is not read as text by the browser', () {
      expect(browserReadsSubtitleFile(sub(2, url: 'https://server$base.srt')), isTrue);
      for (final codec in ['PGSSUB', 'dvdsub', 'dvbsub']) {
        final picture = sub(2, url: 'https://server$base.$codec', codec: codec);
        // Still a file to the pick; the app draws it (PgsSubtitlesNotifier).
        expect(resolveSubtitlePick(streams: [picture], wanted: picture, playerTrackCount: 0), const SubtitlePick.file());
        expect(browserReadsSubtitleFile(picture), isFalse, reason: codec);
      }
      expect(browserReadsSubtitleFile(sub(2)), isFalse);
      expect(browserReadsSubtitleFile(sub(2, url: '')), isFalse);
    });
  });
}
