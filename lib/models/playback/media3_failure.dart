import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/src/video_player_helper.g.dart';

/// The androidx.media3.common.PlaybackException error codes the recovery
/// tells apart (Media3 1.11.1).
abstract final class Media3ErrorCode {
  static const ioUnspecified = 2000;
  static const ioNetworkConnectionFailed = 2001;
  static const ioNetworkConnectionTimeout = 2002;
  static const ioInvalidHttpContentType = 2003;
  static const ioBadHttpStatus = 2004;
  static const ioFileNotFound = 2005;
  static const ioNoPermission = 2006;
  static const ioCleartextNotPermitted = 2007;
  static const parsingContainerMalformed = 3001;
  static const parsingManifestMalformed = 3002;
  static const parsingContainerUnsupported = 3003;
  static const parsingManifestUnsupported = 3004;
  static const decoderInitFailed = 4001;
  static const decodingFormatExceedsCapabilities = 4004;
  static const decodingFormatUnsupported = 4005;
  static const audioTrackInitFailed = 5001;
  static const audioTrackWriteFailed = 5002;
  static const audioTrackOffloadWriteFailed = 5003;
  static const audioTrackOffloadInitFailed = 5004;
}

/// What an error of Android's own player (Media3) says about the playback,
/// in the classes the mpv player's messages are sorted into, so both go
/// down the same ladder (see PlaybackRecovery).
PlaybackFailureKind classifyMedia3Error(int errorCode, {int? httpStatus, PlayerErrorTrack? track}) {
  switch (errorCode) {
    // Media3 names every HTTP connect or read failure one of these two
    // (HttpDataSourceException.createForIOException). ioUnspecified is
    // another IOException, a file that ends early: left to unknown. Media3
    // has retried the load itself before it reports these, and nothing
    // reopens it after.
    case Media3ErrorCode.ioNetworkConnectionFailed:
    case Media3ErrorCode.ioNetworkConnectionTimeout:
      return PlaybackFailureKind.network;
    case Media3ErrorCode.ioBadHttpStatus:
      if (httpStatus == null || httpStatus < 400) return PlaybackFailureKind.unknown;
      // Not there just now, as for mpv (see classifyMpvLine).
      if (httpStatus >= 502 && httpStatus <= 504) return PlaybackFailureKind.network;
      return httpStatus >= 500 ? PlaybackFailureKind.serverError : PlaybackFailureKind.rejected;
    // Not found, not allowed, or plain http refused by the app: any other
    // stream of the server would end the same way.
    case Media3ErrorCode.ioFileNotFound:
    case Media3ErrorCode.ioNoPermission:
    case Media3ErrorCode.ioCleartextNotPermitted:
      return PlaybackFailureKind.rejected;
    // The server answered, but not with a film.
    case Media3ErrorCode.ioInvalidHttpContentType:
      return PlaybackFailureKind.serverError;
    case Media3ErrorCode.parsingContainerMalformed:
    case Media3ErrorCode.parsingContainerUnsupported:
    case Media3ErrorCode.parsingManifestMalformed:
    case Media3ErrorCode.parsingManifestUnsupported:
      return PlaybackFailureKind.container;
    // Decoder fallback is on, so these come once every decoder has been
    // tried, as mpv's "Failed to initialize a decoder".
    case Media3ErrorCode.decoderInitFailed:
    case Media3ErrorCode.decodingFormatExceedsCapabilities:
    case Media3ErrorCode.decodingFormatUnsupported:
      return switch (track) {
        PlayerErrorTrack.video => PlaybackFailureKind.videoDecoder,
        PlayerErrorTrack.audio => PlaybackFailureKind.audioDecoder,
        _ => PlaybackFailureKind.unknown,
      };
    case Media3ErrorCode.audioTrackInitFailed:
    case Media3ErrorCode.audioTrackWriteFailed:
    case Media3ErrorCode.audioTrackOffloadWriteFailed:
    case Media3ErrorCode.audioTrackOffloadInitFailed:
      return PlaybackFailureKind.audioOutput;
    default:
      return PlaybackFailureKind.unknown;
  }
}

/// [error] as a failure for the recovery, with where the film stood.
PlaybackFailure playbackFailureFromMedia3(PlayerError error) {
  final kind = classifyMedia3Error(error.errorCode, httpStatus: error.httpStatus, track: error.track);
  final message = redactPlayerMessage(error.message);
  return PlaybackFailure(
    kind,
    httpStatus: kind == PlaybackFailureKind.rejected || kind == PlaybackFailureKind.serverError
        ? error.httpStatus
        : null,
    detail: '${error.codeName} (${error.errorCode})${message.isEmpty ? '' : ': $message'}',
    position: error.position > 0 ? Duration(milliseconds: error.position) : null,
  );
}

final _address = RegExp(r'[a-zA-Z][a-zA-Z0-9+.\-]*://\S+');
final _secret = RegExp(r'(api_?key|token|authorization|x-emby-[a-z]+)\s*[=:]\s*[^\s&,;]+', caseSensitive: false);
final _ip = RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?\b');
// IPv6, full or with '::' (after IPv4, so a mapped address loses its
// IPv4 part first); not a time, nor a Kotlin name such as Foo::bar.
final _ipv6 = RegExp(r'(?<![\w:])(?:(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|'
    r'(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*)?::(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4})*)?)(?![\w:])');
final _host = RegExp(r'\b(?:[a-zA-Z0-9\-]+\.)+[a-zA-Z]{2,}(?::\d+)?\b');

/// [message] without addresses, host names or keys, short: player messages
/// name the server and sometimes the stream with its key. The Kotlin side
/// does the same before sending (PlayerErrors.kt); this keeps the log clean
/// whatever comes across.
String redactPlayerMessage(String message) {
  final redacted = message
      .replaceAll(_address, '<url>')
      .replaceAllMapped(_secret, (m) => '${m[1]}=<hidden>')
      .replaceAll(_ip, '<host>')
      .replaceAll(_ipv6, '<host>')
      .replaceAll(_host, '<host>')
      .trim();
  return redacted.length > 300 ? '${redacted.substring(0, 300)}...' : redacted;
}
