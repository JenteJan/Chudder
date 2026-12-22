import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'browser_video.dart' show BrowserAbilities, BrowserAnswers, BrowserStream, BrowserVideo;

final _cache = BrowserAnswers<BrowserVideo>();
final _streams = BrowserAnswers<BrowserStream>();

Future<bool?> browserSupports(BrowserVideo video) => _cache.lookup(video, _check);

Future<bool?> browserStreams(BrowserStream video) => _streams.lookup(video, _checkStream);

/// Asked once: the answers do not change while a page is open, and the
/// channels take an audio context.
final BrowserAbilities _abilities = _askAbilities();
BrowserAbilities browserAbilities() => _abilities;

/// Jellyfin's names for sound that some browsers play and some do not, with
/// the browser's.
const _sound = {'flac': 'flac', 'mp3': 'mp3', 'ac3': 'ac-3', 'eac3': 'ec-3'};
const _streamSound = {'opus': 'opus', 'flac': 'fLaC', 'ac3': 'ac-3', 'eac3': 'ec-3'};

BrowserAbilities _askAbilities() {
  var channels = 2;
  try {
    final context = web.AudioContext();
    channels = context.destination.maxChannelCount;
    context.close();
  } catch (_) {
    // No sound output, or none allowed yet: stereo plays everywhere.
  }
  final element = web.HTMLVideoElement();
  bool plays(String type) => element.canPlayType(type) == 'probably';
  List<String> inFile(String mime) => [
    for (final MapEntry(key: name, value: codec) in _sound.entries)
      if (plays('$mime; codecs="avc1.640028, $codec"')) name,
  ];
  return (
    // A browser that does not know the format may still play it, but then the
    // server only repacks the film. The other way around it does not start.
    mkv: element.canPlayType('video/x-matroska; codecs="avc1.640028"').isNotEmpty,
    mkvSound: inFile('video/x-matroska'),
    mp4Sound: inFile('video/mp4'),
    streamSound: [
      for (final MapEntry(key: name, value: codec) in _streamSound.entries)
        // Asked both ways, as the picture is (see [_checkStream]).
        if (_takes('audio/mp4; codecs="$codec"') && plays('audio/mp4; codecs="$codec"')) name,
    ],
    channels: channels,
  );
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
    // Measured in Chrome, Edge and Firefox: what they say no to does not play,
    // or plays as sound without a picture.
    if (declared.isEmpty) return false;
    if (!video.certain) return null;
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
  } catch (_) {
    // Missing MediaCapabilities, an insecure context or an unrecognised query.
  }
  return null;
}
