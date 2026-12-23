// What the server is told this device decodes: from the decoders the
// platform reports to the conditions in the profile.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/decoder_capabilities.dart';
import 'package:chudder/profiles/default_profile.dart';

import 'helpers/jellyfin_conditions.dart';

/// A 1080p television box (Amlogic-like), as DecoderCapabilities.kt reports
/// it: H.264, HEVC Main 10 with HDR10, VP9 profiles 0 and 2, MPEG-2, VC-1,
/// Dolby Vision profiles 5 and 8 - all to 1080p - and AV1 in software only.
const _box = '''
{
  "format": 1,
  "video": {
    "h264": [{"name": "OMX.amlogic.avc.decoder.awesome2", "hardware": true,
      "profiles": {"baseline": 51, "main": 51, "high": 51},
      "hdr": [], "dolbyVision": [],
      "sizes": [{"width": 1920, "height": 1080, "fps": 60}, {"width": 1280, "height": 720, "fps": 60}]}],
    "hevc": [{"name": "OMX.amlogic.hevc.decoder.awesome2", "hardware": true,
      "profiles": {"main": 153, "main 10": 153},
      "hdr": ["hdr10"], "dolbyVision": [],
      "sizes": [{"width": 1920, "height": 1080, "fps": 60}, {"width": 1280, "height": 720, "fps": 60}]}],
    "vp9": [{"name": "OMX.amlogic.vp9.decoder.awesome2", "hardware": true,
      "profiles": {"profile 0": 0, "profile 2": 0},
      "hdr": ["hdr10"], "dolbyVision": [],
      "sizes": [{"width": 1920, "height": 1080, "fps": 60}]}],
    "av1": [{"name": "c2.android.av1.decoder", "hardware": false,
      "profiles": {"main": 8, "main 10": 8},
      "hdr": [], "dolbyVision": [],
      "sizes": [{"width": 1920, "height": 1080, "fps": 30}]}],
    "mpeg2video": [{"name": "OMX.amlogic.mpeg2.decoder.awesome", "hardware": true,
      "profiles": {"main": 0}, "hdr": [], "dolbyVision": [],
      "sizes": [{"width": 1920, "height": 1080, "fps": 60}]}],
    "vc1": [{"name": "OMX.amlogic.wvc1.decoder.awesome", "hardware": true,
      "profiles": {}, "hdr": [], "dolbyVision": [],
      "sizes": [{"width": 1920, "height": 1080, "fps": 60}]}],
    "dolbyvision": [{"name": "OMX.amlogic.dolby-vision.decoder", "hardware": true,
      "profiles": {}, "hdr": [], "dolbyVision": [5, 8], "sizes": []}]
  },
  "displayHdr": ["hdr10", "hlg"]
}
''';

final _boxCapabilities = DecoderCapabilities.fromJson(jsonDecode(_box) as Map<String, dynamic>);

DecoderCapabilities _with(Map<String, List<VideoDecoder>> video) => DecoderCapabilities(video: video);

DeviceProfile _profile(
  PlayerOptions player, {
  DecoderCapabilities? capabilities,
  bool softwareDecoding = false,
  TargetPlatform platform = TargetPlatform.android,
}) => defaultProfile(
  player,
  capabilities: capabilities ?? _boxCapabilities,
  softwareDecoding: softwareDecoding,
  platform: platform,
);

/// The conditions of [codec]'s profile that applies to everything (a profile
/// may name several codecs, as the server reads them: comma separated).
Map<ProfileConditionValue, ProfileCondition> _main(DeviceProfile profile, String codec) {
  final codecProfile = profile.codecProfiles!.singleWhere(
    (p) => p.codec!.split(',').contains(codec) && (p.applyConditions == null || p.applyConditions!.isEmpty),
  );
  return {for (final condition in codecProfile.conditions!) condition.property!: condition};
}

/// [codec]'s profile for streams labelled above the decoder's level, with no
/// profile or size of its own: what applies to every such stream.
CodecProfile _aboveLevel(DeviceProfile profile, String codec) => profile.codecProfiles!.singleWhere(
  (p) =>
      p.codec == codec &&
      (p.applyConditions?.length ?? 0) == 1 &&
      p.applyConditions!.single.property == ProfileConditionValue.videolevel &&
      p.conditions!.any((c) => c.property == ProfileConditionValue.width),
);

List<String> _directPlayCodecs(DeviceProfile profile) =>
    profile.directPlayProfiles!.firstWhere((p) => p.type == DlnaProfileType.video).videoCodec!.split(',');

List<String> _rangeTypes(DeviceProfile profile, String codec) =>
    _main(profile, codec)[ProfileConditionValue.videorangetype]!.value!.split('|');

void main() {
  group('limits for separate decoders', () {
    const uhd = DecodeSize(3840, 2160, 60);
    const hd = DecodeSize(1920, 1080, 60);
    const main = VideoDecoder(profiles: {'main': 0}, sizes: [uhd, hd]);
    const ten = VideoDecoder(profiles: {'main 10': 0}, sizes: [hd]);

    for (final (codec, standard, deep) in [
      ('hevc', 'main', 'main 10'),
      ('h264', 'high', 'high 10'),
      ('vp9', 'profile 0', 'profile 2'),
      ('av1', 'main', 'main 10'),
    ]) {
      test('$codec uses the matching decoder and ignores disabled software alternatives', () {
        final profile = _profile(
          PlayerOptions.libMPV,
          capabilities: _with({
            codec: [
              VideoDecoder(profiles: {standard: 0}, sizes: const [uhd, hd]),
              VideoDecoder(profiles: {deep: 0}, sizes: const [hd]),
              VideoDecoder(hardware: false, profiles: {deep: 0}, sizes: const [uhd, hd]),
            ],
          }),
        );
        final file = VideoFile(
          codec: codec,
          profile: codec == 'av1' ? standard : deep,
          bitDepth: 10,
          width: 3840,
          height: 1608,
        );
        expect(playsDirectly(profile, file), isFalse);
        expect(playsDirectly(profile, file.copyWith(width: 1920, height: 1080)), isTrue);
        expect(playsDirectly(profile, VideoFile(codec: codec, profile: standard, bitDepth: 8, width: 3840)), isTrue);
        expect(playsDirectly(profile, VideoFile(codec: codec, width: 3840)), isTrue);
      });
    }

    for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
      test('only Main 10 is limited to HD on $platform', () {
        final profile = _profile(
          PlayerOptions.libMPV,
          platform: platform,
          capabilities: _with({
            'hevc': [main, ten],
          }),
        );
        expect(_main(profile, 'hevc')[ProfileConditionValue.width]!.value, '3840');
        final rule = profile.codecProfiles!.singleWhere(
          (p) => p.codec == 'hevc' && (p.applyConditions?.isNotEmpty ?? false),
        );
        expect(rule.applyConditions!.single.property, ProfileConditionValue.videoprofile);
        expect(rule.applyConditions!.single.value, 'main 10');
        expect(rule.applyConditions!.single.isRequired, isTrue);
        expect({for (final c in rule.conditions!) c.property: c.value}, {
          ProfileConditionValue.width: '1920',
          ProfileConditionValue.height: '1080',
        });
      });
    }

    test('AV1 selects by bit depth and keeps the lower rate specific to UHD', () {
      const slow = VideoDecoder(profiles: {'main 10': 0}, sizes: [DecodeSize(3840, 2160, 30), hd]);
      final profile = _profile(
        PlayerOptions.nativePlayer,
        capabilities: _with({
          'av1': [main, slow],
        }),
      );
      final rate = profile.codecProfiles!.singleWhere(
        (p) => p.codec == 'av1' && (p.applyConditions?.isNotEmpty ?? false),
      );
      expect(rate.applyConditions!.first.property, ProfileConditionValue.videobitdepth);
      expect(rate.applyConditions!.first.value, '10');
      expect(rate.applyConditions!.last.value, '1921');
      expect(rate.conditions!.single.value, '30');
    });

    test('unknown sizes, a capable alternative and unrestricted mpv keep the shared profile', () {
      const unknown = VideoDecoder(profiles: {'main 10': 0});
      const both = VideoDecoder(profiles: {'main': 0, 'main 10': 0}, sizes: [uhd, hd]);
      for (final (decoders, software) in [
        ([main, unknown], false),
        ([main, ten, both], false),
        ([main, ten], true),
      ]) {
        final profile = _profile(
          PlayerOptions.libMPV,
          capabilities: _with({'hevc': decoders}),
          softwareDecoding: software,
        );
        expect(profile.codecProfiles!.where((p) => p.codec == 'hevc'), hasLength(1));
      }
    });
  });

  group('a 1080p box with HEVC Main 10', () {
    final profile = _profile(PlayerOptions.libMPV);

    test('HEVC plays directly up to 1080p, Main and Main 10, labels above 5.1 held to what 5.1 allows', () {
      final hevc = _main(profile, 'hevc');
      expect(hevc[ProfileConditionValue.width]!.condition, ProfileConditionType.lessthanequal);
      expect(hevc[ProfileConditionValue.width]!.value, '1920');
      expect(hevc[ProfileConditionValue.height]!.value, '1080');
      expect(hevc[ProfileConditionValue.videoprofile]!.value, 'main|main 10');
      // mpv does not refuse a stream for its label: no plain level condition.
      expect(hevc.containsKey(ProfileConditionValue.videolevel), isFalse);
      expect(hevc[ProfileConditionValue.videobitdepth]!.value, '10');
      // None of it is required: a file the server knows less about still plays.
      expect(hevc.values.every((condition) => condition.isRequired == false), isTrue);
      final above = _aboveLevel(profile, 'hevc');
      expect(above.applyConditions!.single.value, '154');
      expect(above.applyConditions!.single.isRequired, isTrue);
      expect(above.conditions!.map((c) => (c.property, c.value)), [
        (ProfileConditionValue.width, '1920'),
        (ProfileConditionValue.height, '1080'),
        (ProfileConditionValue.videobitrate, '40000000'),
      ]);
    });

    test('H.264 to High, no Hi10P; labels above 5.1 held to what 5.1 allows', () {
      final h264 = _main(profile, 'h264');
      expect(h264[ProfileConditionValue.videoprofile]!.value!.split('|'), [
        'high',
        'main',
        'baseline',
        'constrained baseline',
      ]);
      expect(h264.containsKey(ProfileConditionValue.videolevel), isFalse);
      expect(_aboveLevel(profile, 'h264').applyConditions!.single.value, '52');
      expect(h264[ProfileConditionValue.videobitdepth]!.value, '8');
    });

    test('AV1 with only a software decoder is not played directly', () {
      expect(_directPlayCodecs(profile), isNot(contains('av1')));
      expect(profile.codecProfiles!.where((p) => p.codec!.split(',').contains('av1')), isEmpty);
      expect(_directPlayCodecs(profile), containsAll(['h264', 'hevc', 'vp9', 'mpeg2video']));
    });

    test('VC-1 goes to mpv in software whatever the box has: only up to 720p', () {
      // mpv hands MediaCodec only its hwdec-codecs; VC-1 is not one of them.
      expect(_directPlayCodecs(profile), contains('vc1'));
      final vc1 = _main(profile, 'vc1');
      expect(vc1[ProfileConditionValue.width]!.value, '1280');
      expect(vc1[ProfileConditionValue.height]!.value, '720');
    });

    test('transcodes to HEVC, which it decodes at 1080p', () {
      expect(profile.transcodingProfiles!.single.videoCodec, 'hevc,h264');
    });
  });

  group('Dolby Vision', () {
    test('mpv never takes profile 5; profiles with an HDR10 base layer it does', () {
      final types = _rangeTypes(_profile(PlayerOptions.libMPV), 'hevc');
      expect(types, isNot(contains('DOVI')));
      expect(types, isNot(contains('DOVIInvalid')));
      expect(types, containsAll(['SDR', 'HDR10', 'HDR10Plus', 'HLG', 'DOVIWithHDR10', 'DOVIWithHLG']));
      // An enhancement layer in the same stream is not for every Android decoder.
      expect(types, isNot(contains('DOVIWithEL')));
    });

    test('mpv allowed to decode in software still sends profile 5 to the server', () {
      final profile = _profile(PlayerOptions.libMPV, softwareDecoding: true);
      for (final codec in ['hevc', 'av1']) {
        final types = _rangeTypes(profile, codec);
        expect(types, isNot(contains('DOVI')), reason: codec);
        expect(types, containsAll(['SDR', 'HDR10', 'DOVIWithHDR10', 'DOVIWithEL']), reason: codec);
      }
    });

    test('mpv drawing with gpu-next takes profile 5 in HEVC as it is, and only there', () {
      for (final software in [true, false]) {
        final profile = defaultProfile(
          PlayerOptions.libMPV,
          capabilities: _boxCapabilities,
          softwareDecoding: software,
          dolbyVisionColours: true,
          platform: TargetPlatform.windows,
        );
        expect(_rangeTypes(profile, 'hevc'), containsAll(['DOVI', 'HDR10', 'DOVIWithHDR10']), reason: '$software');
      }
      final unlimited = defaultProfile(PlayerOptions.libMPV, dolbyVisionColours: true, platform: TargetPlatform.windows);
      expect(_rangeTypes(unlimited, 'hevc'), contains('DOVI'));
      expect(_rangeTypes(unlimited, 'av1'), isNot(contains('DOVI')));
    });

    test('a decoder without ten bits still sends profile 5 to the server', () {
      final eightBit = _with({
        'hevc': const [
          VideoDecoder(profiles: {'main': 153}, sizes: [DecodeSize(3840, 2160, 60)]),
        ],
      });
      final profile = defaultProfile(
        PlayerOptions.libMPV,
        capabilities: eightBit,
        softwareDecoding: false,
        dolbyVisionColours: true,
        platform: TargetPlatform.windows,
      );
      expect(_rangeTypes(profile, 'hevc'), isNot(contains('DOVI')));
    });

    test('the native player takes profile 5 through the box\'s Dolby Vision decoder', () {
      expect(_rangeTypes(_profile(PlayerOptions.nativePlayer), 'hevc'), contains('DOVI'));
    });

    test('the native player without a Dolby Vision decoder does not', () {
      final noDolbyVision = _with({..._boxCapabilities.video}..remove('dolbyvision'));
      final types = _rangeTypes(_profile(PlayerOptions.nativePlayer, capabilities: noDolbyVision), 'hevc');
      expect(types, isNot(contains('DOVI')));
      // The HDR10 base layer of profile 8 plays on the HDR10 decoder.
      expect(types, containsAll(['HDR10', 'DOVIWithHDR10']));
    });
  });

  group('sizes and frame rates', () {
    const fourK30 = VideoDecoder(
      profiles: {'main': 153, 'main 10': 153},
      sizes: [DecodeSize(3840, 2160, 30), DecodeSize(1920, 1080, 60)],
    );

    test('4K at 30 only: above 1080p wide, no more than 30 fps', () {
      final profile = _profile(
        PlayerOptions.libMPV,
        capabilities: _with({
          'hevc': [fourK30],
        }),
      );
      expect(_main(profile, 'hevc')[ProfileConditionValue.width]!.value, '3840');
      final rate = profile.codecProfiles!.singleWhere(
        (p) =>
            p.codec == 'hevc' &&
            (p.applyConditions?.length ?? 0) == 1 &&
            p.applyConditions!.single.property == ProfileConditionValue.width,
      );
      expect(rate.applyConditions!.single.condition, ProfileConditionType.greaterthanequal);
      expect(rate.applyConditions!.single.value, '1921');
      expect(rate.conditions!.single.property, ProfileConditionValue.videoframerate);
      expect(rate.conditions!.single.value, '30');
    });

    test('a profile decoded to a lower level gets a condition of its own', () {
      const decoder = VideoDecoder(profiles: {'high': 51, 'high 10': 41}, sizes: [DecodeSize(1920, 1080, 60)]);
      final profile = _profile(
        PlayerOptions.nativePlayer,
        capabilities: _with({
          'h264': [decoder],
        }),
      );
      final hi10 = profile.codecProfiles!.singleWhere(
        (p) => p.codec == 'h264' && (p.applyConditions?.isNotEmpty ?? false),
      );
      expect(hi10.applyConditions!.single.value, 'high 10');
      expect(hi10.conditions!.single.property, ProfileConditionValue.videolevel);
      expect(hi10.conditions!.single.value, '41');
    });
  });

  group('the transcoding target', () {
    test('H.264 only where HEVC does not decode at 1080p', () {
      const hevc720 = VideoDecoder(profiles: {'main': 123}, sizes: [DecodeSize(1280, 720, 60)]);
      final profile = _profile(
        PlayerOptions.libMPV,
        capabilities: _with({
          'hevc': [hevc720],
        }),
      );
      expect(profile.transcodingProfiles!.single.videoCodec, 'h264');
    });

    test('H.264 only where the HEVC decoder is software', () {
      const software = VideoDecoder(hardware: false, profiles: {'main': 153}, sizes: [DecodeSize(1920, 1080, 30)]);
      final profile = _profile(
        PlayerOptions.libMPV,
        capabilities: _with({
          'hevc': [software],
        }),
      );
      expect(profile.transcodingProfiles!.single.videoCodec, 'h264');
      expect(_directPlayCodecs(profile), isNot(contains('hevc')));
    });

    test('the native player gets HEVC once the box says it has it', () {
      expect(_profile(PlayerOptions.nativePlayer).transcodingProfiles!.single.videoCodec, 'hevc,h264');
    });

    test('without the decoders known, as before', () {
      expect(defaultProfile(PlayerOptions.libMPV).transcodingProfiles!.single.videoCodec, 'hevc,h264');
      expect(defaultProfile(PlayerOptions.nativePlayer).transcodingProfiles!.single.videoCodec, 'h264');
    });
  });

  group('allow software decoding', () {
    test('on, mpv plays every codec directly again', () {
      final profile = _profile(PlayerOptions.libMPV, softwareDecoding: true);
      expect(profile.directPlayProfiles!.first.videoCodec, isNull);
      expect(profile.transcodingProfiles!.single.videoCodec, 'hevc,h264');
      // Only the Dolby Vision profile 5 rule is left.
      expect(profile.codecProfiles!.map((p) => p.codec), ['hevc', 'av1']);
    });

    test('on, the native player may use the system\'s software decoders, but no more', () {
      final profile = _profile(PlayerOptions.nativePlayer, softwareDecoding: true);
      expect(_directPlayCodecs(profile), contains('av1'));
      // ExoPlayer has no decoder of its own: a codec with none stays out.
      expect(_directPlayCodecs(profile), isNot(contains('wmv3')));
    });

    test('off by default on Android, on for a computer; the choice wins', () {
      final settings = VideoPlayerSettingsModel();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(settings.softwareDecodingAllowed, isFalse);
      expect(settings.copyWith(allowSoftwareDecoding: true).softwareDecodingAllowed, isTrue);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(settings.softwareDecodingAllowed, isTrue);
      expect(settings.copyWith(allowSoftwareDecoding: false).softwareDecodingAllowed, isFalse);
      debugDefaultTargetPlatformOverride = null;
    });

    test('mpv with hardware decoding switched off decodes in software anyway', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final settings = VideoPlayerSettingsModel(hardwareAccel: false);
      expect(settings.softwareDecodingFor(PlayerOptions.libMPV), isTrue);
      expect(settings.softwareDecodingFor(PlayerOptions.nativePlayer), isFalse);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  test('Windows: MPEG-2 has no D3D11VA in mpv, so it is held to 1080p in software', () {
    const d3d11 = VideoDecoder(name: 'd3d11va', profiles: {'main': 0}, sizes: [DecodeSize(3840, 2160)]);
    final profile = _profile(
      PlayerOptions.libMPV,
      capabilities: _with({
        'hevc': [d3d11],
        'mpeg2video': [d3d11],
      }),
      platform: TargetPlatform.windows,
    );
    final hevc = _main(profile, 'hevc');
    expect(hevc[ProfileConditionValue.width]!.value, '3840');
    // D3D11 gives no level and no frame rate.
    expect(hevc.containsKey(ProfileConditionValue.videolevel), isFalse);
    expect(
      profile.codecProfiles!.where((p) => p.conditions!.any((c) => c.property == ProfileConditionValue.videoframerate)),
      isEmpty,
    );
    expect(_main(profile, 'mpeg2video')[ProfileConditionValue.width]!.value, '1920');
  });
}
