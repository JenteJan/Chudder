import 'package:flutter/foundation.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/profiles/cast_devices.dart';

/// How much of a file the server may change for a device it is cast to, from
/// nothing to everything. A device that turns out not to play one step gets
/// the next (see [next]); no step is tried twice for one play.
enum CastStreamStep {
  /// The least work the device needs: the file as it is where it plays that,
  /// otherwise repacked, or only its sound converted.
  original,

  /// Not the file itself, but still its picture where the device takes that:
  /// repacked, with the sound converted when it has to be.
  keepVideo,

  /// Everything encoded anew into what every device plays.
  safe;

  /// The step after this one failed; null when nothing is left.
  CastStreamStep? get next => switch (this) {
    original => keepVideo,
    keepVideo => safe,
    safe => null,
  };
}

/// What is asked of the server for one cast stream: the same question for
/// every kind of device, with only [device] telling them apart.
@immutable
class CastStreamRequest {
  const CastStreamRequest({
    required this.device,
    this.step = CastStreamStep.original,
    this.audioStreamIndex,
    this.fileAudioIndex,
    this.burnInSubtitle,
    this.playlistSubtitle,
    this.maxBitrate,
    this.startPosition = Duration.zero,
    this.sourceVideoCodec,
    this.sourceVideoBitrate,
  });

  final CastDeviceProfile device;
  final CastStreamStep step;

  /// Another audio track than the one the file starts with, which no device
  /// here can switch to by itself.
  final int? audioStreamIndex;

  /// The audio track the file starts with. The server is told even when nothing
  /// else was picked: left to find it itself it says that a file with a
  /// subtitle beside it plays, whatever its sound is, and the television then
  /// shows it in silence.
  final int? fileAudioIndex;

  /// A subtitle that has to be drawn into the picture; null for none.
  final int? burnInSubtitle;

  /// A text subtitle for the playlist of a device that is fed one
  /// ([CastDeviceProfile.hls]).
  final int? playlistSubtitle;

  /// The quality the viewer picked; null for the best the device takes.
  final int? maxBitrate;

  final Duration startPosition;
  final String? sourceVideoCodec;
  final int? sourceVideoBitrate;

  /// Whether the file can go out as it is with what was picked.
  bool get allowsOriginal =>
      !device.hls &&
      step == CastStreamStep.original &&
      audioStreamIndex == null &&
      burnInSubtitle == null &&
      maxBitrate == null;

  /// Whether the picture is encoded anew, given what the server [decided].
  /// A codec that cannot be repacked is, without the server giving it as the
  /// reason: it only names what kept the original from going out.
  bool encodesVideo(CastStreamDecision decided) =>
      !decided.original &&
      (_encodes || decided.encodesVideo || (sourceVideoCodec != null && !device.repacksVideo(sourceVideoCodec!)));

  bool get _encodes => step == CastStreamStep.safe || burnInSubtitle != null;

  /// The body for `POST /Items/{id}/PlaybackInfo`.
  ///
  /// [encodesVideo] once the server said it cannot keep the picture: it
  /// spends every bit it is allowed when it encodes, so it then gets a rate
  /// worth encoding at instead of the ceiling the original is held to.
  PlaybackInfoDto playbackInfo({String? userId, String? mediaSourceId, bool encodesVideo = false}) {
    final encodes = encodesVideo || _encodes;
    return PlaybackInfoDto(
      userId: userId,
      autoOpenLiveStream: true,
      enableTranscoding: true,
      enableDirectPlay: allowsOriginal,
      enableDirectStream: allowsOriginal,
      // Without these the server sends the very same video again when it is
      // told that the original does not play.
      allowVideoStreamCopy: step == CastStreamStep.safe ? false : null,
      // Copied beside an encoded picture, the sound of a conversion begun in
      // the middle starts at the keyframe before it, seconds ahead of the
      // first picture.
      allowAudioStreamCopy: step == CastStreamStep.safe || (encodes && startPosition > Duration.zero) ? false : null,
      startTimeTicks: startPosition > Duration.zero ? startPosition.inMicroseconds * 10 : null,
      maxStreamingBitrate: maxBitrate ?? (encodes ? device.encodeBitrateFor(sourceVideoBitrate) : device.maxBitrate),
      deviceProfile: device.deviceProfile(step, encodesVideo: encodes, drawsSubtitle: burnInSubtitle != null),
      // Without the source the server ignores the track indexes.
      mediaSourceId: mediaSourceId,
      audioStreamIndex: audioStreamIndex ?? fileAudioIndex,
      // "None" has to be said: given no index the server picks a subtitle by
      // the account's preferences, and draws an image one into the picture.
      subtitleStreamIndex: burnInSubtitle ?? playlistSubtitle ?? -1,
      alwaysBurnInSubtitleWhenTranscoding: burnInSubtitle != null,
    );
  }
}

/// What the server says it will do to a file, for the log and the player's
/// playback information.
@immutable
class CastStreamDecision {
  const CastStreamDecision({required this.original, this.reasons = const {}});

  /// From the address of the conversion the server offers.
  factory CastStreamDecision.fromTranscodingUrl(String url) {
    final query = Uri.tryParse(url)?.queryParameters ?? const <String, String>{};
    final reasons = query.entries
        .where((entry) => entry.key.toLowerCase() == 'transcodereasons')
        .expand((entry) => entry.value.split(','))
        .map((reason) => reason.trim())
        .where((reason) => reason.isNotEmpty);
    return CastStreamDecision(original: false, reasons: reasons.toSet());
  }

  final bool original;

  /// Jellyfin's `TranscodeReason` names.
  final Set<String> reasons;

  /// Reasons that lie in the picture, so it is encoded anew.
  bool get encodesVideo => reasons.any((reason) => reason.startsWith('Video') || _pictureReasons.contains(reason));

  static const _pictureReasons = {
    'ContainerBitrateExceedsLimit',
    'RefFramesNotSupported',
    'AnamorphicVideoNotSupported',
    'InterlacedVideoNotSupported',
    'SubtitleCodecNotSupported',
    'UnknownVideoStreamInfo',
  };

  @override
  String toString() => original ? 'original file' : 'converted (${reasons.isEmpty ? 'as asked' : reasons.join(', ')})';
}

/// A stream the server offers for a [CastStreamRequest]. [conversionUrl] is
/// relative to the server; null for the original file.
typedef CastStream = ({
  MediaSourceInfo source,
  CastStreamDecision decision,
  CastStreamStep step,
  String? conversionUrl,
});

/// The server encodes a picture it could keep when it does not know that
/// picture's bitrate (common beside TrueHD sound): it holds the unknown
/// against the limit in the address. Without the limit it keeps it.
String _withoutVideoBitrate(String url) => url.replaceAllMapped(
  RegExp(r'([?&])VideoBitrate=\d+(&|$)', caseSensitive: false),
  (m) => m[2]!.isEmpty ? '' : m[1]!,
);

/// Puts [request] to the server through [ask] and settles on a stream that
/// changes as little of the file as the device allows. Null when the server
/// has none.
Future<CastStream?> resolveCastStream(
  CastStreamRequest request,
  Future<MediaSourceInfo?> Function(PlaybackInfoDto body) ask, {
  String? userId,
  String? mediaSourceId,
}) async {
  Future<MediaSourceInfo?> put({bool encodesVideo = false}) =>
      ask(request.playbackInfo(userId: userId, mediaSourceId: mediaSourceId, encodesVideo: encodesVideo));

  var source = await put();
  if (source == null) return null;
  if (request.allowsOriginal && ((source.supportsDirectPlay ?? false) || (source.supportsDirectStream ?? false))) {
    return (
      source: source,
      decision: const CastStreamDecision(original: true),
      step: request.step,
      conversionUrl: null,
    );
  }
  if (source.transcodingUrl == null) return null;
  final decision = CastStreamDecision.fromTranscodingUrl(source.transcodingUrl!);
  final encodes = request.encodesVideo(decision);
  if (encodes && !request._encodes) {
    source = await put(encodesVideo: true);
    if (source?.transcodingUrl == null) return null;
  }
  // The server left the original aside already: asking for the step after it
  // would bring the same conversion again, unless that changes the sound.
  final step = request.step == CastStreamStep.original && !request.device.keepsSound
      ? CastStreamStep.keepVideo
      : request.step;
  var url = source!.transcodingUrl!;
  if (!encodes && request.maxBitrate == null && request.sourceVideoBitrate == null) url = _withoutVideoBitrate(url);
  return (source: source, decision: decision, step: step, conversionUrl: url);
}
