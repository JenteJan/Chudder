import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/wrappers/players/cast/handed_out_conversions.dart';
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
    this.wholeFilm = false,
    this.playlist,
    this.onItsPicture,
  });

  final String url;

  /// Whether the server converts it. A conversion is generated from
  /// [startOffset] on and cannot be sought in, unless it is the [wholeFilm];
  /// the original file can.
  final bool transcoding;

  /// A conversion that runs from the start of the film to its end, wherever it
  /// is begun: the playlist that [playlist] names.
  final bool wholeFilm;

  /// The same conversion as a playlist of the whole film, for a device that
  /// gets it from the server itself: a television then shows the place in the
  /// film, and goes to another by itself. Null where there is none that plays.
  final String? playlist;

  /// This conversion moved to where its picture begins (see
  /// [conversionOnKeyframe]). It takes the server a second or two, so only once
  /// this stream is the one to go out.
  final Future<RemoteStream> Function()? onItsPicture;

  /// This stream as it can be handed over.
  Future<RemoteStream> ready() async => await onItsPicture?.call() ?? this;

  /// This stream by its [playlist].
  RemoteStream asPlaylist() => RemoteStream(
    playlist!,
    transcoding: true,
    wholeFilm: true,
    format: format,
    step: step,
    subtitleStreamIndex: subtitleStreamIndex,
    drawsSubtitle: drawsSubtitle,
  );

  /// This stream begun at [address], [startOffset] into the film.
  RemoteStream begunAt(String address, Duration startOffset) => RemoteStream(
    address,
    transcoding: transcoding,
    startOffset: startOffset,
    format: format,
    step: step,
    subtitleStreamIndex: subtitleStreamIndex,
    drawsSubtitle: drawsSubtitle,
    playlistSubtitle: playlistSubtitle,
  );

  /// Whether a device can be sent to any place in it.
  bool get canSeek => !transcoding || wholeFilm;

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

/// How far past a keyframe a copied picture is asked for to begin on it.
/// FFmpeg looks for the keyframe three frames at 23 a second (0.13 s) before
/// the place asked for when the picture has B-frames, as nearly every film's
/// has: asked for closer than that, the stream began a whole keyframe earlier,
/// up to ten seconds, with the subtitles and the place counted from this one.
const Duration pastKeyframe = Duration(milliseconds: 200);

/// The conversion at [url], asked for from [asked] on with its picture copied,
/// and where it begins: at [keyframe], the one before (see
/// `readConversionStart`), or as far as known at [asked].
///
/// Asked for anew from just past the keyframe when that lies well before: the
/// sound begins where it is asked for, and a Chromecast given sound long after
/// the picture starts slowly or never.
(String, Duration) conversionOnKeyframe(String url, Duration asked, Duration? keyframe) => switch (keyframe) {
  null => (url, asked),
  _ when asked - keyframe > const Duration(milliseconds: 500) => (conversionFrom(url, keyframe + pastKeyframe), keyframe),
  _ => (url, keyframe),
};

/// The conversion at [url] of a picture that is kept, as a playlist of the whole
/// film; null for one a Chromecast does not play that way: its browser takes a
/// playlist's pieces by their label. AC-3 it refuses, and H.264 marked above
/// 4.2, both of which play in a file.
String? conversionPlaylist(String url, {required String? videoCodec, double? videoLevel}) {
  final uri = Uri.parse(url);
  final codec = videoCodec?.toLowerCase();
  final sound = [
    for (final MapEntry(:key, :value) in uri.queryParameters.entries)
      if (key.toLowerCase() == 'audiocodec') ...value.toLowerCase().split(','),
  ];
  if (!uri.path.toLowerCase().endsWith('/stream.mkv') || !sound.contains('aac')) return null;
  if (sound.any(const {'ac3', 'eac3'}.contains)) return null;
  if (codec != 'hevc' && (codec != 'h264' || (videoLevel ?? 0) > 42)) return null;
  final path = '${uri.path.substring(0, uri.path.length - 'stream.mkv'.length)}master.m3u8';
  return _withQuery(
    uri.replace(path: path).toString(),
    {'VideoCodec': codec!, 'AudioCodec': 'aac', 'SegmentContainer': 'mp4', 'MinSegments': '1'},
    without: const {'starttimeticks'},
  );
}

/// The conversion at [url] on the film's own clock, to read where it begins
/// (see `readConversionStart`). One whose picture is copied cannot begin where
/// it was asked to, only at the keyframe before, up to ten seconds early, and
/// does not say so.
///
/// Under a [session] of its own: the server knows a conversion by that and not
/// by where it starts, and hands the next one asked for this one again.
String conversionToMeasure(String url, {required String session}) =>
    _withQuery(url, {'CopyTimestamps': 'true', 'PlaySessionId': session});

String _withQuery(String url, Map<String, String> query, {Set<String> without = const {}}) {
  final uri = Uri.parse(url);
  final replaced = {for (final key in query.keys) key.toLowerCase(), ...without};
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

/// From a [RemoteStreamBuilder] that has nothing for the step asked of it, now
/// or later. No stream at all is the server being away, and worth a wait.
class NoSuchStream implements Exception {
  const NoSuchStream();
}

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

/// Tells a stream that broke off - the network, the server - from a file a
/// device cannot play, and how long to wait before it goes out again. Without
/// it a film that broke off twice was held against the file, and once the
/// server was gone for a moment the cast was over.
class RemoteStreamRetries {
  static const _waits = [0, 2, 5, 10, 20, 30, 30, 30, 30];

  /// The step at which this item has played, so the device can.
  CastStreamStep? playedStep;

  /// Whether the device has played anything for a while in this session.
  bool devicePlays = false;

  /// Whether anything has begun there at all: no stream from the server is
  /// then the server being away for a moment.
  bool anyBegan = false;
  int _breaks = 0;
  int _sameSpot = 0;
  Duration? _at;
  int _slowStarts = 0;

  void newItem() {
    playedStep = null;
    tryAfresh();
  }

  /// Someone asks for it again.
  void tryAfresh() {
    _breaks = 0;
    _sameSpot = 0;
    _slowStarts = 0;
    _at = null;
  }

  /// The stream has played for [length] by now.
  void played(CastStreamStep? step, Duration length) {
    anyBegan = true;
    if (length > const Duration(seconds: 15)) {
      playedStep = step;
      devicePlays = true;
    }
    if (length > const Duration(minutes: 1)) {
      _breaks = 0;
      _slowStarts = 0;
    }
  }

  /// Whether a stream that did not begin in time is worth the same wait again.
  bool slowStart() => _slowStarts++ < 1;

  /// The wait before the stream goes out again from [from]; null when that was
  /// done often enough, or when it breaks at this very place each time. A
  /// server that is [away] says nothing about the device.
  Duration? next(Duration from, {required bool began, bool away = false}) {
    final at = _at;
    _sameSpot = began && at != null && (from - at).abs() < const Duration(seconds: 10) ? _sameSpot + 1 : 0;
    _at = from;
    if (_sameSpot >= 3 || _breaks >= (devicePlays || away ? _waits.length : 2)) return null;
    return Duration(seconds: _waits[_breaks++]);
  }
}

/// Why a stream did not play, as far as can be told.
enum StreamFailure {
  /// The device named the file, or played it without its picture.
  format,

  /// The device gave up on it: over the file, or because the network or the
  /// server broke off under it. It says the same of both.
  refused,

  /// It did not begin in time.
  slow,

  /// The network or the server broke it off, or may well have.
  feed,
}

/// Finds the stream a device plays, one step at a time (see [CastStreamStep]),
/// and remembers per kind of file what it took: the next episode does not
/// have to fail first.
class RemoteStreamLadder {
  /// [learned] is what the device did not play before, and [onLearned] hears
  /// of more: once the stream after it does play, or a network that dropped
  /// out would be held against the file.
  RemoteStreamLadder({Map<String, CastStreamStep> learned = const {}, this.onLearned, this.conversions})
    : _learned = {...learned};

  /// Has the server throw away what is replaced.
  final HandedOutConversions? conversions;

  final void Function(String format, CastStreamStep step)? onLearned;
  CastStreamStep _step = CastStreamStep.original;
  RemoteStream? _tried;

  /// Counts [open]s: two picks in quick succession ask twice, and the answer
  /// to the first can come last.
  int _opened = 0;
  final Map<String, CastStreamStep> _learned;
  String? _unconfirmed;

  /// What was known of it before.
  CastStreamStep? _knownBefore;

  /// Given up on by the device since that kind of stream last went anywhere.
  final _refused = <(String?, CastStreamStep)>{};

  /// The stream last handed out.
  RemoteStream? get current => _tried;

  /// What did play on this device, by kind of file: it can, so when it fails
  /// to later that is the stream or the network.
  final _proven = <(String?, CastStreamStep)>{};

  /// Never began, once: slow, or not able to.
  final _slow = <(String?, CastStreamStep)>{};

  /// The step to go back to once the one below it has played: that was a way
  /// round one bad start, not what the rest of the film has to look like.
  CastStreamStep? _backTo;
  bool _detourPlayed = false;

  (String?, CastStreamStep) _kind(RemoteStream stream) => (stream.format, stream.step);

  /// Whether the device has played this kind of stream before.
  bool get hasPlayed => switch (_tried) {
    final tried? => tried.format != null && _proven.contains(_kind(tried)),
    null => false,
  };

  /// Another item: it starts from the original again.
  void newItem() {
    _step = CastStreamStep.original;
    // Nothing played after it, so nothing says it was the file.
    if (_unconfirmed case final format?) {
      _learned.remove(format);
      if (_knownBefore case final before?) _learned[format] = before;
    }
    _unconfirmed = null;
    _backTo = null;
  }

  /// The stream from [open] plays.
  void played() {
    if (_tried case final tried?) {
      _proven.add(_kind(tried));
      _refused.remove(_kind(tried));
      conversions?.plays(tried.url);
    }
    _detourPlayed = _backTo != null;
    final format = _unconfirmed;
    _unconfirmed = null;
    if (format != null) onLearned?.call(format, _learned[format]!);
  }

  /// Whether [open] brought none because there is none to be had.
  bool get exhausted => _exhausted;
  bool _exhausted = false;

  /// The stream to play now, from [build].
  Future<RemoteStream?> open(Future<RemoteStream?> Function(CastStreamStep step) make) async {
    _exhausted = false;
    Future<RemoteStream?> build(CastStreamStep step) async {
      try {
        return await make(step);
      } on NoSuchStream {
        _exhausted = true;
        return null;
      }
    }

    final opened = ++_opened;
    if (_backTo case final before? when _detourPlayed) {
      _step = before;
      _backTo = null;
    }
    RemoteStream? overtaken(RemoteStream? stream) {
      if (stream != null) conversions?.unused(stream.url);
      return stream;
    }

    var stream = await build(_step);
    if (opened != _opened) return overtaken(stream);
    final known = _learned[stream?.format];
    if (stream != null && known != null && known.index > stream.step.index) {
      _step = known;
      conversions?.unused(stream.url);
      stream = await build(_step);
      if (opened != _opened) return overtaken(stream);
    }
    if (stream != null) conversions?.made(stream.url);
    return _tried = stream;
  }

  /// Whether the same stream has to go out afresh before [failed]: a device
  /// that gives up once may have lost the network, and only one that does so
  /// again is taken at its word.
  bool onceMore(StreamFailure why) => switch (_tried) {
    final tried? => why == StreamFailure.refused && !hasPlayed && _refused.add(_kind(tried)),
    null => false,
  };

  /// The device did not play the stream from [open]: whether there is
  /// another to try, which the next [open] then brings. Only what is certainly
  /// about the file is held against it; else the next change has it back.
  bool failed([StreamFailure why = StreamFailure.format]) {
    final tried = _tried;
    if (tried != null) _refused.remove(_kind(tried));
    final next = tried?.step.next;
    if (tried == null || next == null) return false;
    _step = next;
    final doubtful = switch (why) {
      StreamFailure.feed => true,
      StreamFailure.slow => _slow.add(_kind(tried)),
      StreamFailure.format || StreamFailure.refused => false,
    };
    // On a way round, what is below it was never given a fair try either.
    if (hasPlayed || doubtful || _backTo != null) {
      _backTo ??= tried.step;
      _detourPlayed = false;
      return true;
    }
    if (tried.format case final format?) {
      if (_unconfirmed == null) _knownBefore = _learned[format];
      _learned[format] = next;
      _unconfirmed = format;
    }
    return true;
  }
}
