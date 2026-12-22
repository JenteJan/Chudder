import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'browser_video.dart' show BrowserAnswers, BrowserAudio, BrowserStream, BrowserVideo;

final _cache = BrowserAnswers<BrowserVideo>();
final _streams = BrowserAnswers<BrowserStream>();

Future<bool?> browserSupports(BrowserVideo video) => _cache.lookup(video, _check);

Future<bool?> browserStreams(BrowserStream video) => _streams.lookup(video, _checkStream);

/// Asked once: the output does not change under a page often, and each answer
/// takes an audio context.
final BrowserAudio _audio = _checkAudio();
BrowserAudio browserAudio() => _audio;

BrowserAudio _checkAudio() {
  var channels = 2;
  try {
    final context = web.AudioContext();
    channels = context.destination.maxChannelCount;
    context.close();
  } catch (_) {
    // No sound output, or none allowed yet: stereo plays everywhere.
  }
  return (opus: _takes('audio/mp4; codecs="opus"'), flac: _takes('audio/mp4; codecs="fLaC"'), channels: channels);
}

/// Whether the browser takes this in pieces, as a stream comes.
bool _takes(String type) {
  try {
    return web.MediaSource.isTypeSupported(type);
  } catch (_) {
    return false;
  }
}

/// True only when the browser is sure: a wrong yes is a film that does not
/// start, a wrong no only costs the conversion there was before.
Future<bool?> _checkStream(BrowserStream video) async {
  final type = 'video/mp4; codecs="${video.codec}"';
  // The stream plays through MediaSource (hls.js) or through the browser's
  // own HLS, which has the decoders of a plain video element.
  if (!_takes(type) || web.HTMLVideoElement().canPlayType(type) != 'probably') return false;
  try {
    final result = await web.window.navigator.mediaCapabilities
        .decodingInfo(
          web.MediaDecodingConfiguration(
            type: 'media-source',
            video: web.VideoConfiguration(
              contentType: type,
              width: video.width,
              height: video.height,
              bitrate: video.bitrate,
              framerate: video.fps,
            ),
          ),
        )
        .toDart;
    return result.supported && result.smooth;
  } catch (_) {
    return null;
  }
}

Future<bool?> _check(BrowserVideo video) async {
  try {
    final element = web.HTMLVideoElement();
    final type = '${video.mime}; codecs="${video.codec}"';
    final declared = element.canPlayType(type);
    final config = web.VideoConfiguration(
      contentType: type,
      width: video.width,
      height: video.height,
      bitrate: video.bitrate,
      framerate: video.fps,
    );
    final result = await web.window.navigator.mediaCapabilities
        .decodingInfo(web.MediaDecodingConfiguration(type: 'file', video: config))
        .toDart;
    if (declared == 'probably' && result.supported && result.smooth) return true;
    // Some browsers do not recognise Matroska MIME types at all. Require
    // a known-good declaration for this container before trusting a negative.
    final control = video.mime == 'video/webm' ? 'vp8' : 'avc1.640028';
    if (declared.isEmpty &&
        !result.supported &&
        element.canPlayType('${video.mime}; codecs="$control"') == 'probably') {
      return false;
    }
  } catch (_) {
    // Missing MediaCapabilities, an insecure context or an unrecognised query.
  }
  return null;
}
