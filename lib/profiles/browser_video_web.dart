import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'browser_video.dart' show BrowserVideo, BrowserVideoCache;

final _cache = BrowserVideoCache();

Future<bool?> browserSupports(BrowserVideo video) => _cache.lookup(video, _check);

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
