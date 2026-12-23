import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';

/// What the viewer says about a format on one device, over what the app
/// works out by itself.
enum FormatChoice {
  /// What the device reports, or is known for.
  automatic,

  /// Sent as it is, whatever the device says it takes.
  original,

  /// Never sent as it is: the server converts it.
  convert,
}

/// The formats a choice can be made for. H.264, AAC and MP3 are left out:
/// they are what everything else is converted to.
enum PlaybackFormat {
  hevc('HEVC', video: ['hevc', 'h265']),
  av1('AV1', video: ['av1']),
  vp9('VP9', video: ['vp9']),
  uhd('4K'),
  hdr('HDR'),
  dolby('Dolby Digital', audio: ['ac3', 'eac3']),
  dts('DTS', audio: ['dts']),
  trueHd('Dolby TrueHD', audio: ['truehd']),
  flac('FLAC', audio: ['flac']);

  const PlaybackFormat(this.label, {this.video = const [], this.audio = const []});

  /// Names that are the same in every language.
  final String label;

  /// Jellyfin's names for the codecs meant.
  final List<String> video;
  final List<String> audio;

  bool get isSound => audio.isNotEmpty;
}

/// The choices for one device.
typedef FormatChoices = Map<PlaybackFormat, FormatChoice>;

/// Choices per device as they are stored: by names, so a format or an answer
/// from a newer version is passed over here and kept.
typedef StoredFormatChoices = Map<String, Map<String, String>>;

extension StoredFormatChoicesExtension on StoredFormatChoices {
  /// What was chosen for [device]; without the formats left on automatic.
  FormatChoices of(String device) => {
    for (final MapEntry(:key, :value) in (this[device] ?? const <String, String>{}).entries)
      if (PlaybackFormat.values.asNameMap()[key] case final format?)
        if (FormatChoice.values.asNameMap()[value] case final choice? when choice != FormatChoice.automatic)
          format: choice,
  };

  StoredFormatChoices choosing(String device, PlaybackFormat format, FormatChoice choice) {
    final chosen = {...?this[device]}..remove(format.name);
    if (choice != FormatChoice.automatic) chosen[format.name] = choice.name;
    return {
      for (final entry in entries)
        if (entry.key != device) entry.key: entry.value,
      if (chosen.isNotEmpty) device: chosen,
    };
  }

  StoredFormatChoices withoutChoicesFor(String device) => {
    for (final entry in entries)
      if (entry.key != device) entry.key: entry.value,
  };
}

/// The codecs that come in sizes and HDR a choice is about.
const _pictureCodecs = {'h264', 'hevc', 'av1', 'vp9'};

const _hdrTypes = [
  'HDR10',
  'HDR10Plus',
  'HLG',
  'DOVIWithHDR10',
  'DOVIWithHDR10Plus',
  'DOVIWithHLG',
  'DOVIWithEL',
  'DOVIWithELHDR10Plus',
];

/// The question to the server with the viewer's choices in it, and what that
/// question says about a format: the same for this device's own players and
/// for anything it casts to.
extension FormatChoicesProfile on DeviceProfile {
  DeviceProfile withFormatChoices(FormatChoices choices) {
    var profile = this;
    // Codecs first: "original" for one lifts the limits on its kind, and the
    // size and HDR choices then say what they say about all of them.
    for (final format in PlaybackFormat.values) {
      profile = switch (choices[format] ?? FormatChoice.automatic) {
        FormatChoice.automatic => profile,
        FormatChoice.original => profile._sent(format),
        FormatChoice.convert => profile._converted(format),
      };
    }
    return profile;
  }

  /// Whether a file in [format] goes out as it is, as far as that format is
  /// concerned.
  bool plays(PlaybackFormat format) {
    final direct = _videoFormats;
    if (format.audio.isNotEmpty) {
      return direct.any((entry) => _lists(entry.audioCodec, format.audio.first));
    }
    if (format.video.isNotEmpty) return direct.any((entry) => _lists(entry.videoCodec, format.video.first));
    final codecs = _pictureCodecs.where((codec) => direct.any((entry) => _lists(entry.videoCodec, codec)));
    return codecs.any(
      (codec) => (format == PlaybackFormat.hdr
          ? codec != 'h264' && _allows(codec, ProfileConditionValue.videorangetype, 'HDR10')
          : _allows(codec, ProfileConditionValue.width, '3840') &&
                _allows(codec, ProfileConditionValue.height, '2160')),
    );
  }

  Iterable<DirectPlayProfile> get _videoFormats =>
      (directPlayProfiles ?? const []).where((entry) => entry.type == DlnaProfileType.video);

  bool _allows(String codec, ProfileConditionValue property, String value) => (codecProfiles ?? const [])
      .where((rule) => rule.type == CodecType.video && _lists(rule.codec, codec))
      .where((rule) => rule.applyConditions?.isEmpty ?? true)
      .expand((rule) => rule.conditions ?? const <ProfileCondition>[])
      .where((condition) => condition.property == property)
      .every(
        (condition) => switch (condition.condition) {
          ProfileConditionType.lessthanequal => int.parse(value) <= int.parse(condition.value!),
          ProfileConditionType.equalsany => condition.value!.split('|').contains(value),
          _ => true,
        },
      );

  DeviceProfile _converted(PlaybackFormat format) => switch (format) {
    PlaybackFormat.uhd => _with(const [
      ProfileCondition(
        condition: ProfileConditionType.lessthanequal,
        property: ProfileConditionValue.width,
        value: '1920',
        isRequired: false,
      ),
      ProfileCondition(
        condition: ProfileConditionType.lessthanequal,
        property: ProfileConditionValue.height,
        value: '1080',
        isRequired: false,
      ),
    ]),
    PlaybackFormat.hdr => _with(const [
      ProfileCondition(
        condition: ProfileConditionType.equalsany,
        property: ProfileConditionValue.videorangetype,
        value: 'SDR',
        isRequired: false,
      ),
    ]),
    _ => _codecs((list) => _without(list, [...format.video, ...format.audio]), sound: format.isSound),
  };

  DeviceProfile _with(List<ProfileCondition> conditions) => copyWith(
    codecProfiles: [
      ...?codecProfiles,
      CodecProfile(type: CodecType.video, codec: _pictureCodecs.join(','), conditions: conditions),
    ],
  );

  DeviceProfile _sent(PlaybackFormat format) => switch (format) {
    PlaybackFormat.uhd => _conditions((codec, condition) {
      final least = switch (condition.property) {
        ProfileConditionValue.width => 4096,
        ProfileConditionValue.height => 2304,
        _ => null,
      };
      if (least == null || condition.condition != ProfileConditionType.lessthanequal) return condition;
      return int.parse(condition.value!) >= least ? condition : condition.copyWith(value: '$least');
    }),
    PlaybackFormat.hdr => _conditions((codec, condition) {
      if (condition.property != ProfileConditionValue.videorangetype) return condition;
      return condition.copyWith(value: {...condition.value!.split('|'), ..._hdrTypes}.join('|'));
    }),
    _ when format.isSound => _codecs((list) => _having(list, format.audio), sound: true),
    // The profile, the level and the rest of what the decoder claims go; the
    // size and the HDR are choices of their own.
    _ => _codecs((list) => _having(list, format.video), sound: false)._conditions((codec, condition) {
      if (!format.video.contains(codec)) return condition;
      const kept = {ProfileConditionValue.width, ProfileConditionValue.height, ProfileConditionValue.videorangetype};
      return kept.contains(condition.property) ? condition : null;
    }),
  };

  /// Every codec rule about a picture, with each of its conditions put
  /// through [change]; null drops one. A rule left with nothing to say goes.
  DeviceProfile _conditions(ProfileCondition? Function(String codec, ProfileCondition condition) change) => copyWith(
    codecProfiles: [
      for (final rule in codecProfiles ?? const <CodecProfile>[])
        if (rule.type != CodecType.video || !(rule.codec ?? '').split(',').any(_pictureCodecs.contains))
          rule
        else
          // A rule for several codecs falls apart into one each: only one of
          // them may change.
          for (final codec in rule.codec!.split(','))
            if ([for (final condition in rule.conditions ?? const <ProfileCondition>[]) ?change(codec, condition)]
                case final left when left.isNotEmpty)
              rule.copyWith(codec: codec, conditions: left),
    ],
  );

  /// The codecs of either kind in what is played as it is and in what a file
  /// is repacked to, put through [change].
  DeviceProfile _codecs(String? Function(String? list) change, {required bool sound}) => copyWith(
    directPlayProfiles: [
      for (final entry in directPlayProfiles ?? const <DirectPlayProfile>[])
        if (entry.type != DlnaProfileType.video)
          entry
        else
          sound
              ? entry.copyWith(audioCodec: change(entry.audioCodec))
              : entry.copyWith(videoCodec: change(entry.videoCodec)),
    ],
    transcodingProfiles: [
      for (final entry in transcodingProfiles ?? const <TranscodingProfile>[])
        if (entry.type != DlnaProfileType.video)
          entry
        else
          sound
              ? entry.copyWith(audioCodec: _target(change(entry.audioCodec), entry, entry.audioCodec, 'aac'))
              // One of several containers, with no picture left for it.
              : change(entry.videoCodec) == '' && _targets.length > 1
              ? null
              : entry.copyWith(videoCodec: _target(change(entry.videoCodec), entry, entry.videoCodec, 'h264')),
    ].nonNulls.toList(),
  );

  Iterable<TranscodingProfile> get _targets =>
      (transcodingProfiles ?? const []).where((entry) => entry.type == DlnaProfileType.video);

  /// What a file is converted to, in the order it had, and never nothing.
  /// More codecs only in Matroska, which takes every one, and in MP4 the
  /// sounds that belong there.
  static String _target(String? changed, TranscodingProfile entry, String? before, String last) {
    final allowed = {...?changed?.split(',')};
    final known = [
      ...(before ?? last).split(','),
      if (entry.container == 'mp4') ...['ac3', 'eac3', 'flac'],
    ];
    final left = entry.container == 'mkv' ? allowed : known.toSet().where(allowed.contains);
    return left.isEmpty ? last : left.join(',');
  }

  /// Whether a codec list names [codec]. None at all is every codec, and one
  /// that starts with a dash every codec but these.
  static bool _lists(String? list, String codec) {
    if (list == null || list.isEmpty) return true;
    return list.startsWith('-') ? !list.substring(1).split(',').contains(codec) : list.split(',').contains(codec);
  }

  static String _without(String? list, List<String> codecs) {
    if (list == null || list.isEmpty) return '-${codecs.join(',')}';
    if (list.startsWith('-')) return '-${{...list.substring(1).split(','), ...codecs}.join(',')}';
    return list.split(',').where((codec) => !codecs.contains(codec)).join(',');
  }

  static String? _having(String? list, List<String> codecs) {
    if (list == null || list.isEmpty) return list;
    if (!list.startsWith('-')) return {...list.split(','), ...codecs}.join(',');
    final left = list.substring(1).split(',').where((codec) => !codecs.contains(codec));
    return left.isEmpty ? null : '-${left.join(',')}';
  }
}
