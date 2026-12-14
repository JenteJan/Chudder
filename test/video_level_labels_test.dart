// A file's level is a label its encoder wrote. mpv hands MediaCodec the
// stream without asking about it, so a stream labelled above the decoder's
// level plays directly when what it really needs - size, frame rate, bit
// rate, reference frames - fits the decoder's level; the native player
// (ExoPlayer) still goes by the label. Checked with the server's own way of
// reading a profile (helpers/jellyfin_conditions.dart) across devices and a
// grid of files.

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/decoder_capabilities.dart';
import 'package:chudder/profiles/default_profile.dart';
import 'package:chudder/profiles/video_levels.dart';

import 'helpers/jellyfin_conditions.dart';

DecoderCapabilities _device(Map<String, VideoDecoder> video) => DecoderCapabilities(
  video: {
    for (final MapEntry(:key, :value) in video.entries) key: [value],
  },
);

const _p1080 = [DecodeSize(1920, 1080, 60), DecodeSize(1280, 720, 60)];

/// Chromecast with Google TV HD (Amlogic c2 decoders, 1080p): the box that
/// transcoded Severance for VideoLevelNotSupported on 2026-12-09. Its H.264
/// level is the 4.2 the server's transcode asked for (-level 42); its HEVC
/// level is under the file's 5.1, 4.1 being what a 1080p decoder names.
final _chromecastHd = _device({
  'h264': const VideoDecoder(profiles: {'baseline': 42, 'main': 42, 'high': 42}, sizes: _p1080),
  'hevc': const VideoDecoder(profiles: {'main': 123, 'main 10': 123}, sizes: _p1080),
});

/// A 4K box at 5.1 (Shield-like).
final _box4k = _device({
  'h264': const VideoDecoder(
    profiles: {'baseline': 52, 'main': 52, 'high': 52},
    sizes: [DecodeSize(3840, 2160, 30), DecodeSize(1920, 1080, 60), DecodeSize(1280, 720, 60)],
  ),
  'hevc': const VideoDecoder(
    profiles: {'main': 153, 'main 10': 153},
    sizes: [DecodeSize(3840, 2160, 60), DecodeSize(1920, 1080, 120), DecodeSize(1280, 720, 120)],
  ),
});

/// An old 720p stick: H.264 to 3.1, no HEVC.
final _stick720 = _device({
  'h264': const VideoDecoder(profiles: {'main': 31, 'high': 31}, sizes: [DecodeSize(1280, 720, 30)]),
});

/// Whose vendor tables name 4K sizes but whose decoder names level 4.1.
final _sizesOverLevel = _device({
  'hevc': const VideoDecoder(
    profiles: {'main': 123, 'main 10': 123},
    sizes: [DecodeSize(3840, 2160, 30), DecodeSize(1920, 1080, 60)],
  ),
});

/// A decoder that names its levels but no sizes.
final _noSizes = _device({
  'hevc': const VideoDecoder(profiles: {'main': 123, 'main 10': 123}),
});

/// Hi10P decoded to a lower level than High.
final _hi10Lower = _device({
  'h264': const VideoDecoder(profiles: {'high': 51, 'high 10': 41}, sizes: _p1080),
});

/// Sizes the decoder could not give a frame rate for.
final _noRates = _device({
  'h264': const VideoDecoder(
    profiles: {'high': 41, 'main': 41},
    sizes: [DecodeSize(1920, 1080), DecodeSize(1280, 720)],
  ),
});

final _devices = {
  'Chromecast HD': _chromecastHd,
  '4K box': _box4k,
  '720p stick': _stick720,
  'sizes over level': _sizesOverLevel,
  'no sizes': _noSizes,
  'Hi10P lower': _hi10Lower,
  'no frame rates': _noRates,
};

DeviceProfile _profile(DecoderCapabilities capabilities, {PlayerOptions player = PlayerOptions.libMPV}) =>
    defaultProfile(player, capabilities: capabilities, softwareDecoding: false, platform: TargetPlatform.android);

/// S02E02 as the server has it: HEVC Main 10, level 5.1, 1920x804.
const _severance = VideoFile(
  label: 'Severance',
  codec: 'hevc',
  profile: 'Main 10',
  level: 153,
  width: 1920,
  height: 804,
  fps: 23.976,
  bitrate: 4700000,
  refFrames: 1,
  bitDepth: 10,
);

void main() {
  group('the files that started it', () {
    final mpv = _profile(_chromecastHd);

    test('Severance plays directly on the Chromecast HD', () {
      expect(transcodeReasons(mpv, _severance), isEmpty);
      // The server often does not know a Matroska stream's bit rate.
      expect(transcodeReasons(mpv, _severance.copyWith(clearBitrate: true)), isEmpty);
    });

    test('the native player still goes by the label', () {
      final native = _profile(_chromecastHd, player: PlayerOptions.nativePlayer);
      expect(transcodeReasons(native, _severance), {ProfileConditionValue.videolevel});
    });
  });

  group('what the label stood for is still checked', () {
    // [device, file, expected reasons (empty: plays directly)]
    final cases = <(String, DecoderCapabilities, VideoFile, Set<ProfileConditionValue?>)>[
      (
        '4K labelled 5.1 on a 1080p 4.1 decoder: too big',
        _chromecastHd,
        _severance.copyWith(width: 3840, height: 2160),
        {ProfileConditionValue.width, ProfileConditionValue.height},
      ),
      (
        '1080p remux at 35 Mbit/s labelled 5.1: over 4.1\'s 20 Mbit/s',
        _chromecastHd,
        _severance.copyWith(height: 1080, bitrate: 35000000),
        {ProfileConditionValue.videobitrate},
      ),
      (
        '1080p at 120 fps labelled 5.1: the decoder keeps up at 60',
        _chromecastHd,
        _severance.copyWith(fps: 119.88),
        {ProfileConditionValue.videoframerate},
      ),
      (
        '1080p H.264 labelled 5.1 with 4 reference frames: 4.2 holds 4 at 1080p',
        _chromecastHd,
        const VideoFile(
          codec: 'h264',
          profile: 'High',
          level: 51,
          width: 1920,
          height: 1080,
          fps: 23.976,
          bitrate: 10000000,
          refFrames: 4,
          bitDepth: 8,
        ),
        {},
      ),
      (
        '1080p H.264 anime labelled 5.1 with 16 reference frames: more than 4.2 holds',
        _chromecastHd,
        const VideoFile(
          codec: 'h264',
          profile: 'High',
          level: 51,
          width: 1920,
          height: 1080,
          fps: 23.976,
          bitrate: 8000000,
          refFrames: 16,
          bitDepth: 8,
        ),
        {ProfileConditionValue.refframes},
      ),
      (
        '720p H.264 labelled 5.1 with 9 reference frames: 4.2 holds 9 at 720p',
        _chromecastHd,
        const VideoFile(
          codec: 'h264',
          profile: 'High',
          level: 51,
          width: 1280,
          height: 720,
          fps: 23.976,
          bitrate: 5000000,
          refFrames: 9,
          bitDepth: 8,
        ),
        {},
      ),
      (
        'a label under the level plays as before, reference frames unchecked',
        _chromecastHd,
        const VideoFile(
          codec: 'h264',
          profile: 'High',
          level: 41,
          width: 1920,
          height: 1080,
          fps: 23.976,
          bitrate: 8000000,
          refFrames: 16,
          bitDepth: 8,
        ),
        {},
      ),
      (
        '4K labelled 5.1 on a decoder whose tables say 4K but whose level is 4.1',
        _sizesOverLevel,
        _severance.copyWith(width: 3840, height: 2160, bitrate: 15000000),
        {ProfileConditionValue.width, ProfileConditionValue.height},
      ),
      (
        'a decoder with no sizes keeps the plain level condition',
        _noSizes,
        _severance,
        {ProfileConditionValue.videolevel},
      ),
      (
        'Hi10P labelled 5.1 on a 4.1 Hi10P decoder, small enough: plays',
        _hi10Lower,
        const VideoFile(
          codec: 'h264',
          profile: 'High 10',
          level: 51,
          width: 1920,
          height: 1080,
          fps: 23.976,
          bitrate: 6000000,
          refFrames: 4,
          bitDepth: 10,
        ),
        {},
      ),
      (
        '4K HEVC labelled 5.2 on a 5.1 4K box: fits 5.1',
        _box4k,
        _severance.copyWith(level: 156, width: 3840, height: 2160, fps: 23.976, bitrate: 30000000),
        {},
      ),
      (
        '4K60 H.264 labelled 5.2 on the 4K box: it keeps up at 30 there',
        _box4k,
        const VideoFile(
          codec: 'h264',
          profile: 'High',
          level: 52,
          width: 3840,
          height: 2160,
          fps: 60,
          bitrate: 40000000,
          refFrames: 4,
          bitDepth: 8,
        ),
        {ProfileConditionValue.videoframerate},
      ),
      (
        '1080p labelled 4.1 on a 3.1 stick: too big as before',
        _stick720,
        const VideoFile(
          codec: 'h264',
          profile: 'High',
          level: 41,
          width: 1920,
          height: 1080,
          fps: 23.976,
          bitrate: 8000000,
          refFrames: 4,
          bitDepth: 8,
        ),
        {ProfileConditionValue.width, ProfileConditionValue.height},
      ),
      (
        '720p labelled 4.0 on a 3.1 stick, 4 reference frames: fits 3.1',
        _stick720,
        const VideoFile(
          codec: 'h264',
          profile: 'High',
          level: 40,
          width: 1280,
          height: 720,
          fps: 23.976,
          bitrate: 3000000,
          refFrames: 4,
          bitDepth: 8,
        ),
        {},
      ),
      (
        'no frame rate from the decoder: the level\'s own (4.1 holds 1080p at 30)',
        _noRates,
        const VideoFile(
          codec: 'h264',
          profile: 'High',
          level: 51,
          width: 1920,
          height: 1080,
          fps: 50,
          bitrate: 8000000,
          refFrames: 4,
          bitDepth: 8,
        ),
        {ProfileConditionValue.videoframerate},
      ),
    ];
    for (final (name, device, file, expected) in cases) {
      test(name, () => expect(transcodeReasons(_profile(device), file), expected, reason: '$file'));
    }
  });

  group('across a grid of files', () {
    final files = _grid();

    test('the grid is big enough to mean something', () => expect(files.length, greaterThan(20000)));

    for (final MapEntry(key: name, value: device) in _devices.entries) {
      final mpv = _profile(device);
      final native = _profile(device, player: PlayerOptions.nativePlayer);

      test('$name: a label at or under the decoder\'s level, or none, plays as it did', () {
        for (final file in files) {
          final level = _levelFor(device, file);
          if (level == null || (file.level != null && file.level! > level)) continue;
          // With a label the decoder takes for the file's profile, the
          // verdict is the one without any label: the profiles for higher
          // labels never apply.
          expect(transcodeReasons(mpv, file), transcodeReasons(mpv, file.copyWith(clearLevel: true)), reason: '$file');
        }
      });

      test('$name: the native player refuses every label above the level', () {
        for (final file in files) {
          final top = _topLevel(device, file);
          if (top == null || file.level == null || file.level! <= top) continue;
          expect(transcodeReasons(native, file), contains(ProfileConditionValue.videolevel), reason: '$file');
        }
      });

      test('$name: a label above the level plays only inside what the level allows', () {
        for (final file in files) {
          final level = _levelFor(device, file);
          if (level == null || file.level == null || file.level! <= level) continue;
          if (!playsDirectly(mpv, file)) continue;
          final limits = LevelLimits.of(file.codec, level);
          if (limits == null) {
            fail('played directly with no table for the level: $file');
          }
          final width = file.width!, height = file.height!;
          expect(limits.fits(width, height), isTrue, reason: 'too big for $level: $file');
          if (file.bitrate != null) expect(file.bitrate, lessThanOrEqualTo(limits.maxBitrate), reason: '$file');
          // Reference frames, against the level at the smallest of the
          // decoder's sizes that is at least as wide (conservative).
          final refs = file.refFrames;
          if (refs != null && file.codec == 'h264') {
            final at = _bandFor(device, file);
            expect(refs, lessThanOrEqualTo(limits.referenceFrames(at.width, at.height)!), reason: '$file');
          }
          // Frame rate: what the decoder keeps up at at that size.
          final at = _bandFor(device, file);
          final fps = at.fps > 0 ? at.fps : limits.frameRate(at.width, at.height);
          if (fps < 120) expect(file.fps, lessThanOrEqualTo(fps), reason: '$file');
        }
      });

      test('$name: asking for less never turns playing directly into a transcode', () {
        for (final file in files) {
          if (!playsDirectly(mpv, file)) continue;
          for (final smaller in _smaller(file)) {
            expect(playsDirectly(mpv, smaller), isTrue, reason: 'plays: $file\nbut not: $smaller');
          }
        }
      });
    }
  });

  test('level tables: the numbers the standards give', () {
    final hevc41 = LevelLimits.of('hevc', 123)!;
    expect(hevc41.fits(1920, 1080), isTrue);
    expect(hevc41.fits(2560, 1440), isFalse);
    expect(hevc41.frameRate(1920, 1080), 64);
    expect(hevc41.maxBitrate, 20000000);
    expect(hevc41.referenceFrames(1920, 1080), isNull);
    final avc41 = LevelLimits.of('h264', 41)!;
    expect(avc41.fits(1920, 1080), isTrue);
    expect(avc41.frameRate(1920, 1080), 30);
    expect(avc41.referenceFrames(1920, 1080), 4);
    expect(avc41.referenceFrames(1280, 720), 9);
    expect(LevelLimits.of('h264', 51)!.referenceFrames(1920, 1080), 16);
    // A level between the table's steps reads as the one under it.
    expect(LevelLimits.of('hevc', 125)!.level, 123);
    expect(LevelLimits.of('hevc', 10), isNull);
    expect(LevelLimits.of('av1', 13), isNull);
    // A long thin picture inside the area is still out (sqrt(8 x area)).
    expect(LevelLimits.of('hevc', 123)!.fits(4300, 200), isFalse);
  });
}

/// The decoder's level for [file]'s codec and profile, as the profile
/// carries it; null where the device has none.
int? _levelFor(DecoderCapabilities device, VideoFile file) {
  final decoders = device.video[file.codec];
  if (decoders == null) return null;
  final profiles = decoders.first.profiles;
  final name = file.profile?.toLowerCase();
  if (file.codec == 'h264' && name != null && !name.startsWith('high ')) {
    final eightBit = ['high', 'main', 'baseline', 'constrained baseline'].map((p) => profiles[p] ?? 0);
    final level = eightBit.reduce((a, b) => a > b ? a : b);
    return level > 0 ? level : null;
  }
  final level = profiles[name];
  return level == null || level == 0 ? null : level;
}

/// The highest level the decoder names for [file]'s codec.
int? _topLevel(DecoderCapabilities device, VideoFile file) {
  final profiles = device.video[file.codec]?.first.profiles;
  if (profiles == null || profiles.isEmpty) return null;
  final top = profiles.values.reduce((a, b) => a > b ? a : b);
  return top > 0 ? top : null;
}

/// The smallest of the decoder's sizes at least as wide as [file].
DecodeSize _bandFor(DecoderCapabilities device, VideoFile file) {
  final sizes = [...device.video[file.codec]!.first.sizes]..sort((a, b) => a.width.compareTo(b.width));
  return sizes.firstWhere((size) => size.width >= file.width!, orElse: () => sizes.last);
}

/// [file] asking for one thing less: a lower label, size, rate, bit rate or
/// number of reference frames.
Iterable<VideoFile> _smaller(VideoFile file) sync* {
  if (file.level != null) yield file.copyWith(level: file.level! - 3);
  if (file.width! > 640) yield file.copyWith(width: file.width! - 320);
  if (file.height! > 360) yield file.copyWith(height: file.height! - 180);
  if (file.fps! > 24) yield file.copyWith(fps: file.fps! / 2);
  if (file.bitrate != null && file.bitrate! > 1000000) yield file.copyWith(bitrate: file.bitrate! ~/ 2);
  if (file.refFrames != null && file.refFrames! > 1) yield file.copyWith(refFrames: file.refFrames! - 1);
}

List<VideoFile> _grid() {
  const sizes = [(720, 480), (1280, 720), (1920, 804), (1920, 1080), (2560, 1440), (3840, 1608), (3840, 2160)];
  const rates = [23.976, 30.0, 50.0, 60.0, 119.88];
  const bitrates = [null, 3000000, 12000000, 25000000, 45000000, 90000000];
  final h264 = [
    for (final level in [null, 30, 31, 40, 41, 42, 50, 51, 52])
      for (final profile in ['High', 'Main', 'High 10'])
        for (final refs in [null, 1, 4, 5, 9, 16]) (profile, level, refs, profile == 'High 10' ? 10 : 8),
  ];
  final hevc = [
    for (final level in [null, 93, 120, 123, 150, 153, 156, 183])
      for (final profile in ['Main', 'Main 10']) (profile, level, 1, profile == 'Main 10' ? 10 : 8),
  ];
  return [
    for (final (codec, kinds) in [('h264', h264), ('hevc', hevc)])
      for (final (profile, level, refs, depth) in kinds)
        for (final (width, height) in sizes)
          for (final fps in rates)
            for (final bitrate in bitrates)
              VideoFile(
                codec: codec,
                profile: profile,
                level: level?.toDouble(),
                width: width,
                height: height,
                fps: fps,
                bitrate: bitrate,
                refFrames: refs,
                bitDepth: depth,
              ),
  ];
}
