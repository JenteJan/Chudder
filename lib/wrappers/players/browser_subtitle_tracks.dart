import 'package:media_kit/media_kit.dart' show PlatformPlayer;

/// Gives the browser's video element of [platform] the WebVTT file [vtt] as a
/// subtitle track, and calls [onCues] with the text of the cues showing each
/// time they change. Nothing outside a browser.
void attachBrowserSubtitleTrack(PlatformPlayer? platform, String vtt, void Function(List<String> cues) onCues) {}

/// Takes every subtitle track off the browser's video element of [platform].
/// Nothing outside a browser.
void detachBrowserSubtitleTracks(PlatformPlayer? platform) {}
