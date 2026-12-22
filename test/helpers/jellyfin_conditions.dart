// The server's verdict on a video stream for a device profile, the way
// Jellyfin's StreamBuilder/ConditionProcessor reach it (jellyfin master,
// MediaBrowser.Model/Dlna): the direct-play codec list, then every codec
// profile for the stream's codec whose apply conditions all hold, each of
// its conditions failing into a transcode reason. A value the server does
// not know passes a condition unless the condition is required (frame rate
// unknown counts as 0); a condition whose value does not parse fails.

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';

/// The parts of a video stream the profile's conditions look at.
class VideoFile {
  const VideoFile({
    required this.codec,
    this.profile,
    this.level,
    this.width,
    this.height,
    this.fps,
    this.bitrate,
    this.refFrames,
    this.bitDepth,
    this.rangeType = 'SDR',
    this.label = '',
    this.interlaced = false,
  });

  final String codec;
  final String? profile;
  final double? level;
  final int? width;
  final int? height;
  final double? fps;
  final int? bitrate;
  final int? refFrames;
  final int? bitDepth;
  final String rangeType;
  final String label;
  final bool interlaced;

  VideoFile copyWith({
    double? level,
    int? width,
    int? height,
    double? fps,
    int? bitrate,
    int? refFrames,
    bool clearLevel = false,
    bool clearBitrate = false,
  }) => VideoFile(
    codec: codec,
    profile: profile,
    level: clearLevel ? null : (level ?? this.level),
    width: width ?? this.width,
    height: height ?? this.height,
    fps: fps ?? this.fps,
    bitrate: clearBitrate ? null : (bitrate ?? this.bitrate),
    refFrames: refFrames ?? this.refFrames,
    bitDepth: bitDepth,
    rangeType: rangeType,
    label: label,
    interlaced: interlaced,
  );

  @override
  String toString() =>
      '$label $codec/$profile L$level ${width}x$height@$fps ${bitrate == null ? '?' : '${bitrate! ~/ 1000}k'} '
      'refs $refFrames ${bitDepth}bit $rangeType';
}

/// Empty when the server plays [file] directly; otherwise the properties
/// whose conditions failed (codec null for "codec not in the direct-play
/// list").
Set<ProfileConditionValue?> transcodeReasons(DeviceProfile profile, VideoFile file) {
  final direct = profile.directPlayProfiles!.firstWhere((p) => p.type == DlnaProfileType.video);
  final codecs = direct.videoCodec;
  if (codecs != null && codecs.isNotEmpty && !_list(codecs).contains(file.codec)) return {null};
  final reasons = <ProfileConditionValue?>{};
  for (final codecProfile in profile.codecProfiles ?? const <CodecProfile>[]) {
    if (codecProfile.type != CodecType.video) continue;
    final codec = codecProfile.codec;
    if (codec != null && codec.isNotEmpty && !_list(codec).contains(file.codec)) continue;
    if (!(codecProfile.applyConditions ?? const []).every((c) => satisfied(c, file))) continue;
    for (final condition in codecProfile.conditions ?? const <ProfileCondition>[]) {
      if (!satisfied(condition, file)) reasons.add(condition.property);
    }
  }
  return reasons;
}

bool playsDirectly(DeviceProfile profile, VideoFile file) => transcodeReasons(profile, file).isEmpty;

List<String> _list(String value) => value.split(',').map((s) => s.trim().toLowerCase()).toList();

bool satisfied(ProfileCondition condition, VideoFile file) => switch (condition.property) {
  ProfileConditionValue.videoprofile => _string(condition, file.profile),
  ProfileConditionValue.videorangetype => _string(condition, file.rangeType),
  ProfileConditionValue.videolevel => _number(condition, file.level),
  // StreamBuilder reads ReferenceFrameRate ?? 0: unknown is never null.
  ProfileConditionValue.videoframerate => _number(condition, file.fps ?? 0),
  ProfileConditionValue.width => _number(condition, file.width?.toDouble()),
  ProfileConditionValue.height => _number(condition, file.height?.toDouble()),
  ProfileConditionValue.videobitrate => _number(condition, file.bitrate?.toDouble()),
  ProfileConditionValue.refframes => _number(condition, file.refFrames?.toDouble()),
  ProfileConditionValue.videobitdepth => _number(condition, file.bitDepth?.toDouble()),
  ProfileConditionValue.isinterlaced => (condition.value == '${file.interlaced}') ==
      (condition.condition != ProfileConditionType.notequals),
  _ => throw UnsupportedError('no model of ${condition.property} here'),
};

bool _string(ProfileCondition condition, String? value) {
  if (value == null || value.isEmpty) return !(condition.isRequired ?? false);
  final expected = condition.value ?? '';
  return switch (condition.condition) {
    ProfileConditionType.equalsany => expected.split('|').any((e) => e.toLowerCase() == value.toLowerCase()),
    ProfileConditionType.equals => expected.toLowerCase() == value.toLowerCase(),
    ProfileConditionType.notequals => expected.toLowerCase() != value.toLowerCase(),
    _ => throw StateError('Unexpected ProfileConditionType ${condition.condition} for a string'),
  };
}

bool _number(ProfileCondition condition, double? value) {
  if (value == null) return !(condition.isRequired ?? false);
  final expected = double.tryParse(condition.value ?? '');
  if (expected == null) return false;
  return switch (condition.condition) {
    ProfileConditionType.equals => value == expected,
    ProfileConditionType.notequals => value != expected,
    ProfileConditionType.lessthanequal => value <= expected,
    ProfileConditionType.greaterthanequal => value >= expected,
    ProfileConditionType.equalsany => condition.value!.split('|').map(double.tryParse).contains(value),
    _ => throw StateError('Unexpected ProfileConditionType ${condition.condition}'),
  };
}
