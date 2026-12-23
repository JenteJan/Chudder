import 'package:flutter/foundation.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/profiles/decoder_capabilities.dart';
import 'package:chudder/profiles/video_levels.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';

/// Codecs a weak device cannot decode at speed without its video hardware:
/// without a decoder for them they are not played directly at all.
const heavyVideoCodecs = ['h264', 'hevc', 'av1', 'vp9'];

/// Codecs cheap enough to decode on the processor at small sizes: with no
/// hardware decoder mpv plays them up to [DecodePolicy.softwareCeiling]
/// (a DVD's MPEG-2, an old XviD), and the server transcodes anything bigger.
const lightVideoCodecs = [
  'mpeg2video',
  'mpeg4',
  'vp8',
  'vc1',
  'mpeg1video',
  'msmpeg4v3',
  'msmpeg4v2',
  'msmpeg4v1',
  'wmv3',
  'wmv2',
  'wmv1',
  'h263',
  'theora',
  'mjpeg',
  'flv1',
  'vp6f',
];

/// Codecs mpv sends through D3D11VA on Windows: mpv's own default
/// `hwdec-codecs`, which leaves MPEG-2 to the processor.
const windowsHardwareDecodedCodecs = {'h264', 'vc1', 'hevc', 'vp8', 'vp9', 'av1'};

/// Every Jellyfin range type, in its spelling.
const _allRangeTypes = [
  'SDR',
  'HDR10',
  'HDR10Plus',
  'HLG',
  'DOVI',
  'DOVIWithHDR10',
  'DOVIWithHDR10Plus',
  'DOVIWithHLG',
  'DOVIWithSDR',
  'DOVIWithEL',
  'DOVIWithELHDR10Plus',
  'DOVIInvalid',
];

/// Dolby Vision without a picture under it that any other decoder shows
/// right: profile 5's base layer is in Dolby's own colours (IPTPQc2). mpv
/// decodes it as plain HEVC - MediaCodec's `video/hevc` on Android, FFmpeg
/// with D3D11VA on Windows - and its renderer gpu has no Dolby Vision
/// reshaping: the picture comes out green and purple, so the server maps it
/// to HDR10 or SDR. gpu-next does reshape it, and where that draws mpv takes
/// profile 5 as it is (see [DecodePolicy.dolbyVisionColours]). Profiles with
/// an HDR10, HLG or SDR base layer play as that base layer.
const mpvUnplayableRangeTypes = {'DOVI'};

/// How the server is told what this device decodes, for one player.
///
/// Software decoding not allowed (the default on Android), the profile holds
/// to what the hardware decodes - profiles, levels, sizes, frame rates, bit
/// depth, HDR - and the server transcodes the rest; allowed, mpv takes
/// everything as before. The native player (ExoPlayer) only plays through
/// the device's own decoders, so it is always held to them: hardware ones
/// only, or the system's software decoders too when software is allowed.
@immutable
class DecodePolicy {
  const DecodePolicy({
    required this.player,
    this.capabilities,
    this.softwareDecoding = true,
    this.platform = TargetPlatform.android,
    this.dolbyVisionColours = false,
  });

  final PlayerOptions player;

  /// Whether mpv's renderer turns Dolby Vision's own colours into the right
  /// ones: gpu-next, seen drawing (see mpv_renderer.dart).
  final bool dolbyVisionColours;

  /// The range types mpv cannot show right in [codec]. Only HEVC's profile 5
  /// was checked with gpu-next; AV1's profile 10 stays with the server.
  Set<String> _mpvUnplayable(String codec) =>
      dolbyVisionColours && codec == 'hevc' ? const {} : mpvUnplayableRangeTypes;

  /// What the decoders take; null where they could not be asked.
  final DecoderCapabilities? capabilities;

  /// The "Allow software decoding" setting.
  final bool softwareDecoding;

  final TargetPlatform platform;

  bool get _mpv => player == PlayerOptions.libMPV;

  /// Whether the profile holds to the decoders at all.
  bool get constrained => capabilities != null && (!_mpv || !softwareDecoding);

  /// The native player may use the system's software decoders when allowed.
  bool get _softwareDecoders => !_mpv && softwareDecoding;

  /// Largest picture a light codec without a hardware decoder plays at.
  (int, int) get softwareCeiling => platform == TargetPlatform.android ? (1280, 720) : (1920, 1080);

  /// Codecs mpv hands to the hardware on this platform; any other it decodes
  /// on the processor whatever the device has.
  Set<String>? get _mpvHardwareCodecs => switch (platform) {
    TargetPlatform.android => hardwareDecodedCodecs,
    TargetPlatform.windows => windowsHardwareDecodedCodecs,
    _ => null,
  };

  /// [codec]'s usable decoders together, or null when there is none.
  CodecSupport? support(String codec) {
    final capabilities = this.capabilities;
    if (capabilities == null) return null;
    final mpvHardware = _mpvHardwareCodecs;
    if (_mpv && mpvHardware != null && !mpvHardware.contains(codec)) return null;
    return capabilities.support(codec, software: _softwareDecoders);
  }

  /// The video codecs played directly; null for any.
  String? get directPlayVideoCodecs {
    if (!constrained) return null;
    return [
      for (final codec in heavyVideoCodecs)
        if (support(codec) != null) codec,
      for (final codec in lightVideoCodecs)
        if (support(codec) != null || _mpv) codec,
    ].join(',');
  }

  /// What the server may transcode to, best first.
  String get transcodeVideoCodecs {
    if (!constrained) return _mpv ? 'hevc,h264' : 'h264';
    final hevc = support('hevc');
    final hevcFits = hevc != null && hevc.has('main') && hevc.decodes(1920, 1080);
    return hevcFits ? 'hevc,h264' : 'h264';
  }

  List<CodecProfile> get codecProfiles {
    if (!constrained) {
      // Only the one thing mpv cannot show right whatever decodes it.
      if (!_mpv) return const [];
      return [
        for (final codec in ['hevc', 'av1'])
          CodecProfile(
            type: CodecType.video,
            codec: codec,
            conditions: [
              _condition(
                ProfileConditionValue.videorangetype,
                ProfileConditionType.equalsany,
                _allRangeTypes.where((type) => !_mpvUnplayable(codec).contains(type)).join('|'),
              ),
            ],
          ),
      ];
    }
    return [
      for (final codec in heavyVideoCodecs)
        if (support(codec) case final found?) ..._hardware(codec, found),
      for (final codec in lightVideoCodecs)
        if (support(codec) case final found?) ..._hardware(codec, found),
      // The rest, which mpv decodes on the processor, in one profile.
      if (_softwareOnly.isNotEmpty) _softwareCeiling(_softwareOnly),
    ];
  }

  /// Light codecs mpv plays on the processor here: no decoder it can use.
  List<String> get _softwareOnly => _mpv
      ? [
          for (final codec in lightVideoCodecs)
            if (support(codec) == null) codec,
        ]
      : const [];

  CodecProfile _softwareCeiling(List<String> codecs) {
    final (width, height) = softwareCeiling;
    return CodecProfile(
      type: CodecType.video,
      codec: codecs.join(','),
      conditions: [
        _condition(ProfileConditionValue.width, ProfileConditionType.lessthanequal, '$width'),
        _condition(ProfileConditionValue.height, ProfileConditionType.lessthanequal, '$height'),
      ],
    );
  }

  List<CodecProfile> _hardware(String codec, CodecSupport support) {
    final conditions = <ProfileCondition>[];
    final extra = <CodecProfile>[];

    // Profiles, and the level of each.
    final profiles = _profiles(codec, support);
    if (profiles != null) {
      conditions.add(
        _condition(ProfileConditionValue.videoprofile, ProfileConditionType.equalsany, profiles.join('|')),
      );
      final levels = {for (final profile in profiles) profile: _level(codec, profile, support)};
      final known = levels.values.where((level) => level > 0);
      if (known.isNotEmpty) {
        final top = known.reduce((a, b) => a > b ? a : b);
        final overTop = _aboveLevel(codec, top, support);
        if (overTop != null) {
          extra.addAll(overTop);
        } else {
          conditions.add(_condition(ProfileConditionValue.videolevel, ProfileConditionType.lessthanequal, '$top'));
        }
        // A profile decoded to a lower level than the rest gets its own.
        final lower = <int, List<String>>{};
        levels.forEach((profile, level) {
          if (level > 0 && level < top) (lower[level] ??= []).add(profile);
        });
        lower.forEach((level, names) {
          final over = _aboveLevel(codec, level, support, profiles: names);
          extra.addAll(
            over ??
                [
                  CodecProfile(
                    type: CodecType.video,
                    codec: codec,
                    applyConditions: [_profileIs(names)],
                    conditions: [
                      _condition(ProfileConditionValue.videolevel, ProfileConditionType.lessthanequal, '$level'),
                    ],
                  ),
                ],
          );
        });
      }
    }

    // Bit depth, for files whose profile the server does not know.
    final bitDepth = _bitDepth(codec, support);
    if (bitDepth != null) {
      conditions.add(_condition(ProfileConditionValue.videobitdepth, ProfileConditionType.lessthanequal, '$bitDepth'));
    }

    // HDR.
    final rangeTypes = _rangeTypes(codec, support);
    if (rangeTypes != null) {
      conditions.add(
        _condition(ProfileConditionValue.videorangetype, ProfileConditionType.equalsany, rangeTypes.join('|')),
      );
    }

    // Size, and the frame rate kept up at each size.
    final width = support.maxWidth, height = support.maxHeight;
    if (width != null && height != null) {
      conditions.add(_condition(ProfileConditionValue.width, ProfileConditionType.lessthanequal, '$width'));
      conditions.add(_condition(ProfileConditionValue.height, ProfileConditionType.lessthanequal, '$height'));
    }
    extra.addAll(_frameRates(codec, support.sizes));
    if (profiles != null) extra.addAll(_splitDecoderLimits(codec, support, profiles));

    return [
      if (conditions.isNotEmpty) CodecProfile(type: CodecType.video, codec: codec, conditions: conditions),
      ...extra,
    ];
  }

  /// A fast 8-bit decoder cannot supply the size or rate of a separate
  /// 10-bit decoder. Keep the shared limits and narrow only known variants.
  Iterable<CodecProfile> _splitDecoderLimits(String codec, CodecSupport all, List<String> profiles) sync* {
    final decoders = capabilities!.video[codec]!.where((d) => _softwareDecoders || d.hardware).toList();
    if (decoders.length < 2 || decoders.any((d) => d.profiles.isEmpty)) return;

    // ffprobe calls both AV1 depths Main. Use the actual depth as selector.
    final av1 = codec == 'av1';
    for (final name in av1 ? ['main', 'main 10'] : profiles) {
      final matching = decoders.where((d) {
        if (av1) return d.profiles.containsKey(name);
        return _profiles(codec, CodecSupport(profiles: d.profiles))!.contains(name);
      }).toList();
      if (matching.isEmpty || matching.length == decoders.length || matching.any((d) => d.sizes.isEmpty)) continue;
      final variant = CodecSupport.merge(matching);
      if (listEquals(variant.sizes, all.sizes)) continue;
      final selector = ProfileCondition(
        property: av1 ? ProfileConditionValue.videobitdepth : ProfileConditionValue.videoprofile,
        condition: av1 ? ProfileConditionType.equals : ProfileConditionType.equalsany,
        value: av1 ? (name == 'main' ? '8' : '10') : name,
        isRequired: true,
      );
      final limits = [
        if (variant.maxWidth! < all.maxWidth!)
          _condition(ProfileConditionValue.width, ProfileConditionType.lessthanequal, '${variant.maxWidth}'),
        if (variant.maxHeight! < all.maxHeight!)
          _condition(ProfileConditionValue.height, ProfileConditionType.lessthanequal, '${variant.maxHeight}'),
      ];
      if (limits.isNotEmpty) {
        yield CodecProfile(type: CodecType.video, codec: codec, applyConditions: [selector], conditions: limits);
      }
      for (final rule in _frameRates(codec, variant.sizes)) {
        yield rule.copyWith(applyConditions: [selector, ...?rule.applyConditions]);
      }
    }
  }

  /// For mpv: a stream whose level label is above [level] - the highest the
  /// decoder names, for [profiles] or for every profile - is held to what
  /// [level] allows of its real size, frame rate, bit rate and (H.264)
  /// reference frames, rather than refused for the label. Encoders put
  /// labels higher than the picture needs (x265 WEBRips mark 1080p as 5.1),
  /// and mpv hands MediaCodec the stream without asking about the level; a
  /// decoder good for a level decodes what fits in it, whatever the label.
  ///
  /// A stream labelled at or under [level] is left to the other conditions,
  /// as before, and so is one with no level known (the condition that picks
  /// these profiles out is required). Null, for a plain level condition
  /// instead, for the native player (ExoPlayer weighs the label itself), a
  /// codec without a level table here, or a decoder that names no size the
  /// level allows.
  List<CodecProfile>? _aboveLevel(String codec, int level, CodecSupport support, {List<String>? profiles}) {
    if (!_mpv) return null;
    final limits = LevelLimits.of(codec, level);
    if (limits == null) return null;
    final sizes = [...support.sizes.where((size) => limits.fits(size.width, size.height))]
      ..sort((a, b) => b.width.compareTo(a.width));
    if (sizes.isEmpty) return null;

    final picks = [
      if (profiles != null) _profileIs(profiles),
      ProfileCondition(
        property: ProfileConditionValue.videolevel,
        condition: ProfileConditionType.greaterthanequal,
        value: '${level + 1}',
        isRequired: true,
      ),
    ];
    final maxWidth = sizes.map((size) => size.width).reduce((a, b) => a > b ? a : b);
    final maxHeight = sizes.map((size) => size.height).reduce((a, b) => a > b ? a : b);
    return [
      CodecProfile(
        type: CodecType.video,
        codec: codec,
        applyConditions: picks,
        conditions: [
          _condition(ProfileConditionValue.width, ProfileConditionType.lessthanequal, '$maxWidth'),
          _condition(ProfileConditionValue.height, ProfileConditionType.lessthanequal, '$maxHeight'),
          _condition(ProfileConditionValue.videobitrate, ProfileConditionType.lessthanequal, '${limits.maxBitrate}'),
        ],
      ),
      // Per size, up to the next smaller one: the frame rate the decoder
      // keeps up at there (the level's own where the decoder did not say),
      // and the reference frames the level holds at that size.
      for (var i = 0; i < sizes.length; i++)
        if (_aboveLevelAt(sizes[i], limits) case final conditions when conditions.isNotEmpty)
          CodecProfile(
            type: CodecType.video,
            codec: codec,
            applyConditions: [
              ...picks,
              if (i + 1 < sizes.length)
                _condition(
                  ProfileConditionValue.width,
                  ProfileConditionType.greaterthanequal,
                  '${sizes[i + 1].width + 1}',
                ),
            ],
            conditions: conditions,
          ),
    ];
  }

  List<ProfileCondition> _aboveLevelAt(DecodeSize size, LevelLimits limits) {
    final fps = size.fps > 0 ? size.fps : limits.frameRate(size.width, size.height);
    final references = limits.referenceFrames(size.width, size.height);
    return [
      // 120 is the most DecoderCapabilities.kt asks about: at that, no limit.
      if (fps < 120) _condition(ProfileConditionValue.videoframerate, ProfileConditionType.lessthanequal, '$fps'),
      if (references != null)
        _condition(ProfileConditionValue.refframes, ProfileConditionType.lessthanequal, '$references'),
    ];
  }

  /// Above each size's next smaller one, the frame rate it keeps up at there,
  /// where that is under 60: a decoder that does 4K at 30 only still plays a
  /// 60 fps 1080p film directly.
  List<CodecProfile> _frameRates(String codec, List<DecodeSize> sizes) {
    final byWidth = [...sizes.where((size) => size.fps > 0)]..sort((a, b) => b.width.compareTo(a.width));
    return [
      for (var i = 0; i < byWidth.length; i++)
        if (byWidth[i].fps < 60)
          CodecProfile(
            type: CodecType.video,
            codec: codec,
            applyConditions: [
              if (i + 1 < byWidth.length)
                _condition(
                  ProfileConditionValue.width,
                  ProfileConditionType.greaterthanequal,
                  '${byWidth[i + 1].width + 1}',
                ),
            ],
            conditions: [
              _condition(ProfileConditionValue.videoframerate, ProfileConditionType.lessthanequal, '${byWidth[i].fps}'),
            ],
          ),
    ];
  }

  /// The profiles played directly, as the server names them; null for no
  /// condition on them.
  List<String>? _profiles(String codec, CodecSupport support) {
    switch (codec) {
      case 'h264':
        // A decoder names its best profile; the ones under it come along.
        return [
          if (support.has('high')) 'high',
          if (support.has('high') || support.has('main')) 'main',
          if (support.has('high') || support.has('main') || support.has('baseline')) 'baseline',
          if (support.profiles.isNotEmpty) 'constrained baseline',
          if (support.has('high 10')) 'high 10',
          if (support.has('high 4:2:2')) 'high 4:2:2',
          if (support.has('high 4:4:4 predictive')) 'high 4:4:4 predictive',
        ];
      case 'hevc':
        return [if (support.has('main') || support.profiles.isEmpty) 'main', if (support.has('main 10')) 'main 10'];
      case 'av1':
        // ffprobe calls 8 and 10 bit alike "Main"; High and Professional
        // (4:4:4, 12 bit) are left out.
        return ['main'];
      case 'vp9':
        final named = support.profiles.keys.where((name) => name.startsWith('profile ')).toList()..sort();
        return named.isEmpty ? ['profile 0'] : named;
      default:
        return null;
    }
  }

  int _level(String codec, String profile, CodecSupport support) {
    switch (codec) {
      case 'h264':
        // The 8-bit profiles share the decoder's best 8-bit level.
        if (profile == 'high 10' || profile.startsWith('high 4')) return support.profiles[profile] ?? 0;
        return [
          'high',
          'main',
          'baseline',
          'constrained baseline',
        ].map((name) => support.profiles[name] ?? 0).fold(0, (a, b) => a > b ? a : b);
      case 'av1':
        return [support.profiles['main'] ?? 0, support.profiles['main 10'] ?? 0].fold(0, (a, b) => a > b ? a : b);
      case 'vp9':
        // ffprobe gives VP9 no level the server can compare.
        return 0;
      default:
        return support.profiles[profile] ?? 0;
    }
  }

  int? _bitDepth(String codec, CodecSupport support) => switch (codec) {
    'hevc' => support.has('main 10') ? 10 : 8,
    'av1' => support.has('main 10') ? 10 : 8,
    'vp9' => support.has('profile 2') || support.has('profile 3') ? 10 : 8,
    'h264' => support.has('high 10') ? 10 : 8,
    _ => null,
  };

  /// The range types played directly; null for no condition.
  List<String>? _rangeTypes(String codec, CodecSupport support) {
    if (!const {'hevc', 'av1', 'vp9'}.contains(codec)) return null;
    final tenBit = (_bitDepth(codec, support) ?? 8) >= 10;
    final allowed = <String>{'SDR'};
    if (_mpv) {
      // mpv shows any HDR base layer itself (tone-mapped where the screen
      // is SDR); the Dolby Vision layers on top are left aside.
      if (tenBit) {
        allowed.addAll(['HDR10', 'HDR10Plus', 'HLG']);
        if (codec != 'vp9') allowed.addAll(['DOVIWithHDR10', 'DOVIWithHDR10Plus', 'DOVIWithHLG', 'DOVIWithSDR']);
        // A second (enhancement) layer in the same stream: FFmpeg skips it,
        // but not every Android hardware decoder takes it.
        if (codec == 'hevc' && platform != TargetPlatform.android) {
          allowed.addAll(['DOVIWithEL', 'DOVIWithELHDR10Plus']);
        }
      }
      if (tenBit && codec == 'hevc') allowed.add('DOVI');
      allowed.removeAll(_mpvUnplayable(codec));
    } else {
      // ExoPlayer: HDR as the decoders name it, Dolby Vision through the
      // device's Dolby Vision decoder (jellyfin-androidtv's rules).
      final hdr10 = support.hdr.contains('hdr10');
      final hdr10Plus = support.hdr.contains('hdr10plus');
      final dolbyVision = capabilities?.support('dolbyvision', software: _softwareDecoders)?.dolbyVision ?? const {};
      if (tenBit) allowed.add('HLG');
      if (hdr10 || hdr10Plus) allowed.add('HDR10');
      if (hdr10Plus) allowed.add('HDR10Plus');
      if (codec == 'hevc') {
        final p8 = dolbyVision.contains(8);
        if (dolbyVision.contains(5)) allowed.add('DOVI');
        if (p8 || hdr10) allowed.add('DOVIWithHDR10');
        if (p8 || hdr10Plus) allowed.add('DOVIWithHDR10Plus');
        if (p8 || tenBit) allowed.addAll(['DOVIWithHLG', 'DOVIWithSDR']);
        if (dolbyVision.contains(7)) allowed.addAll(['DOVIWithEL', 'DOVIWithELHDR10Plus']);
      } else if (codec == 'av1') {
        final p10 = dolbyVision.contains(10);
        if (p10) allowed.add('DOVI');
        if (p10 || hdr10) allowed.add('DOVIWithHDR10');
        if (p10 || hdr10Plus) allowed.add('DOVIWithHDR10Plus');
        if (p10 || tenBit) allowed.addAll(['DOVIWithHLG', 'DOVIWithSDR']);
      }
    }
    return [
      for (final type in _allRangeTypes)
        if (allowed.contains(type)) type,
    ];
  }
}

ProfileCondition _profileIs(List<String> names) =>
    _condition(ProfileConditionValue.videoprofile, ProfileConditionType.equalsany, names.join('|'));

ProfileCondition _condition(ProfileConditionValue property, ProfileConditionType condition, String value) =>
    ProfileCondition(property: property, condition: condition, value: value, isRequired: false);
