import 'package:clock/clock.dart';

import 'package:chudder/models/items/media_streams_model.dart';

/// Which kinds of film a television would not play through Jellyfin's receiver
/// and did through Google's, by when that has to be found out again. The
/// server picks the stream for the first, and what it picks can be refused:
/// that takes some ten seconds of a dark screen every time.
extension ReceiverRefusals on Map<String, DateTime> {
  /// An update of either end can make it play after all.
  static const keptFor = Duration(days: 14);

  // Not beginning with the device, as the servers it does not reach do.
  static String _key(String device, String receiver, String kind) => 'receiver $receiver $device $kind';

  bool refuses(String device, String receiver, String? kind) {
    final until = this[_key(device, receiver, kind ?? '')];
    return kind != null && until != null && clock.now().isBefore(until);
  }

  /// With [kind] refused from now on, and without what has run out.
  Map<String, DateTime> refusing(String device, String receiver, String kind) => {
    for (final MapEntry(:key, :value) in entries)
      if (clock.now().isBefore(value)) key: value,
    _key(device, receiver, kind): clock.now().add(keptFor),
  };

  Map<String, DateTime> withoutRefusalsOf(String device) => {
    for (final MapEntry(:key, :value) in entries)
      if (!key.startsWith('receiver ') || !key.contains(' $device ')) key: value,
  };
}

/// What a receiver goes by of [streams]: the picture and the sound that plays.
/// Null where the picture is not known.
String? castKindOf(MediaStreamsModel? streams) {
  final video = streams?.videoStreams.firstOrNull;
  if (video == null || video.codec.isEmpty) return null;
  final audio = streams?.currentAudioStream;
  return [
    video.codec,
    video.videoRangeType?.name,
    '${video.width}x${video.height}',
    if (audio != null && audio.codec.isNotEmpty) '${audio.codec} ${audio.channels}',
  ].nonNulls.join('/');
}
