import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/wrappers/players/local_media_proxy.dart';

/// A resolved stream for a device this app feeds itself (a DLNA renderer, a
/// Chromecast on Google's receiver): the URL plus whether the server is
/// transcoding it and, if so, where in the item the encode begins.
class RemoteStream {
  const RemoteStream(
    this.url, {
    required this.transcoding,
    this.startOffset = Duration.zero,
    this.format,
    this.step = CastStreamStep.original,
    this.subtitleStreamIndex,
    this.drawsSubtitle = false,
    this.playlistSubtitle,
  });

  final String url;

  /// Whether the server converts it. A conversion is generated from
  /// [startOffset] on and cannot be sought in; the original file can.
  final bool transcoding;

  /// Media position the stream begins at; zero for the original file.
  final Duration startOffset;

  /// What the file is made of (container and codecs), to know it again in the
  /// next episode after a device turned out not to play it.
  final String? format;

  /// The step this stream came from; a device that does not play it gets the
  /// one after.
  final CastStreamStep step;

  /// The subtitle that goes with it where that is not the one asked for: a
  /// text one in its place, or -1 for none (see CastSubtitleChoice).
  final int? subtitleStreamIndex;

  /// The subtitle is part of the picture already: nothing goes beside it.
  final bool drawsSubtitle;

  /// Which of the playlist's subtitles is to be shown, counted from 0; null for
  /// none. Not by the one marked as default there: `AVPlayer` names another.
  final int? playlistSubtitle;
}

/// The conversion at [url] asked for from [start] on instead.
String conversionFrom(String url, Duration start) => _withQuery(url, {'StartTimeTicks': '${start.inMicroseconds * 10}'});

/// The conversion at [url] on the film's own clock, to read where it begins
/// (see `readConversionStart`). One whose picture is copied cannot begin where
/// it was asked to, only at the keyframe before, up to ten seconds early, and
/// does not say so.
///
/// Under a [session] of its own: the server knows a conversion by that and not
/// by where it starts, and hands the next one asked for this one again.
String conversionToMeasure(String url, {required String session}) =>
    _withQuery(url, {'CopyTimestamps': 'true', 'PlaySessionId': session});

String _withQuery(String url, Map<String, String> query) {
  final uri = Uri.parse(url);
  final replaced = {for (final key in query.keys) key.toLowerCase()};
  return uri.replace(queryParameters: {
    for (final MapEntry(:key, :value) in uri.queryParametersAll.entries)
      if (!replaced.contains(key.toLowerCase())) key: value,
    ...query,
  }).toString();
}

/// What a device may show of the item it plays.
class RemoteMedia {
  const RemoteMedia({required this.title, this.artist, this.album, this.artUrl, this.audio = false});

  final String title;
  final String? artist;
  final String? album;

  /// A picture on the server; the device gets it as it gets the stream.
  final String? artUrl;
  final bool audio;
}

/// Builds the stream a device should fetch for the *current* item. With no
/// track overrides and no bitrate cap it resolves the original file where the
/// device plays that; an audio track, an image subtitle or a lower quality
/// makes the server convert, as the devices cannot switch embedded tracks
/// themselves. A text subtitle rides along as a sidecar instead.
///
/// [step] is how much of the file may be changed: raised once the device has
/// shown it cannot play what it got before. [subtitlePicked] when the viewer
/// picked the subtitle on this device, instead of it being on from the start.
typedef RemoteStreamBuilder =
    Future<RemoteStream?> Function({
      int? audioStreamIndex,
      int? subtitleStreamIndex,
      int? maxBitrate,
      Duration? startPosition,
      CastStreamStep step,
      bool subtitlePicked,
    });

/// Resolves a text subtitle stream to an SRT URL on the server, on the film's
/// times (the proxy moves them for a stream that begins further on, see
/// [LocalMediaProxy.subtitleStart]); null for a track that can't be served as
/// a sidecar (image subtitles).
typedef RemoteSubtitleBuilder = Future<RemoteSubtitle?> Function(int subtitleStreamIndex);

/// A text subtitle handed to the device: the server's [url], or - for a file
/// corrected while playing, which no device can retime - the corrected [text]
/// itself, served by the app's own proxy.
class RemoteSubtitle {
  const RemoteSubtitle(this.url, {this.text});

  final String url;

  /// SRT, timed from the start of the stream.
  final String? text;
}

/// A player this app feeds itself, from a [RemoteStreamBuilder].
abstract interface class RemoteStreamPlayer {
  /// Another item is about to be loaded: it starts from the original again,
  /// with its own tracks.
  void updateTrackSelection({int? audioStreamIndex, int? subtitleStreamIndex, int? maxBitrate});
}

/// Finds the stream a device plays, one step at a time (see [CastStreamStep]),
/// and remembers per kind of file what it took: the next episode does not
/// have to fail first.
class RemoteStreamLadder {
  /// [learned] is what the device did not play before, and [onLearned] hears
  /// of more: once the stream after it does play, or a network that dropped
  /// out would be held against the file.
  RemoteStreamLadder({Map<String, CastStreamStep> learned = const {}, this.onLearned}) : _learned = {...learned};

  final void Function(String format, CastStreamStep step)? onLearned;
  CastStreamStep _step = CastStreamStep.original;
  RemoteStream? _tried;
  final Map<String, CastStreamStep> _learned;
  String? _unconfirmed;

  /// The stream last handed out.
  RemoteStream? get current => _tried;

  /// Another item: it starts from the original again.
  void newItem() {
    _step = CastStreamStep.original;
    _unconfirmed = null;
  }

  /// The stream from [open] plays.
  void played() {
    final format = _unconfirmed;
    _unconfirmed = null;
    if (format != null) onLearned?.call(format, _learned[format]!);
  }

  /// The stream to play now, from [build].
  Future<RemoteStream?> open(Future<RemoteStream?> Function(CastStreamStep step) build) async {
    var stream = await build(_step);
    final known = _learned[stream?.format];
    if (stream != null && known != null && known.index > stream.step.index) {
      _step = known;
      stream = await build(_step);
    }
    return _tried = stream;
  }

  /// The device did not play the stream from [open]: whether there is
  /// another to try, which the next [open] then brings.
  bool failed() {
    final tried = _tried;
    final next = tried?.step.next;
    if (tried == null || next == null) return false;
    _step = next;
    if (tried.format case final format?) {
      _learned[format] = next;
      _unconfirmed = format;
    }
    return true;
  }
}
