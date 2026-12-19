import 'dart:js_interop';

import 'package:media_kit/media_kit.dart' show PlatformPlayer, WebPlayer;
import 'package:web/web.dart' as web;

/// Gives the browser's video element of [platform] the WebVTT file [vtt] as a
/// subtitle track, and calls [onCues] with the text of the cues showing each
/// time they change.
///
/// The browser keeps the time: it shows a cue from its start to its end,
/// after a seek too. The track is hidden, its lines drawn by the app. The
/// file is handed over as a blob of this page, which needs no CORS; an
/// address on the server is refused, as the video element does not ask
/// for CORS.
void attachBrowserSubtitleTrack(PlatformPlayer? platform, String vtt, void Function(List<String> cues) onCues) {
  final element = _videoElement(platform);
  if (element == null) return;
  detachBrowserSubtitleTracks(platform);
  final blob = web.Blob([vtt.toJS].toJS, web.BlobPropertyBag(type: 'text/vtt'));
  final track = web.HTMLTrackElement()
    ..kind = 'subtitles'
    ..src = web.URL.createObjectURL(blob);
  element.appendChild(track);
  final textTrack = track.track;
  textTrack.mode = 'hidden';
  textTrack.oncuechange = ((web.Event _) {
    final active = textTrack.activeCues;
    onCues([
      if (active != null)
        for (var i = 0; i < active.length; i++) (active[i] as web.VTTCue).text,
    ]);
  }).toJS;
}

/// Takes every subtitle track off the browser's video element of [platform]:
/// the app's, and any media_kit's web player added. That player adds one for
/// each subtitle it is given and never takes one away, and every one left
/// behind keeps showing its lines. A track removed from the element is no
/// longer the video's, and shows nothing.
void detachBrowserSubtitleTracks(PlatformPlayer? platform) {
  final element = _videoElement(platform);
  if (element == null) return;
  final tracks = element.querySelectorAll('track');
  for (var i = tracks.length - 1; i >= 0; i--) {
    final track = tracks.item(i) as web.HTMLTrackElement?;
    if (track == null) continue;
    track.track.mode = 'disabled';
    track.track.oncuechange = null;
    track.remove();
    if (track.src.startsWith('blob:')) web.URL.revokeObjectURL(track.src);
  }
}

web.HTMLVideoElement? _videoElement(PlatformPlayer? platform) {
  if (platform is! WebPlayer) return null;
  try {
    // Only in media_kit's web player, not in the API it lists for every
    // platform.
    return (platform as dynamic).element as web.HTMLVideoElement;
  } catch (_) {
    return null;
  }
}
