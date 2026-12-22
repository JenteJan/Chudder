// The web player assigns a direct file to a video element. A decoder
// available through Media Source Extensions alone cannot play that URL.
typedef BrowserVideo = ({
  String mime,
  String codec,
  String name,
  int bitDepth,
  int level,
  int width,
  int height,
  int bitrate,
  double fps,
});

/// A picture as the server sends it on in a stream (fMP4 over HLS), whatever
/// file it came from. The browser is asked about it apart from the file: one
/// that cannot open an MKV can still play the same picture this way, and one
/// without the decoder does not start the stream at all.
typedef BrowserStream = ({
  String codec,
  String name,
  int bitDepth,
  int level,
  int width,
  int height,
  int bitrate,
  double fps,
});

/// What to ask the browser about one version of a film: the file as it is,
/// and its picture in a stream. Null is not worth asking.
typedef BrowserFormats = ({BrowserVideo? file, BrowserStream? stream});

/// What the browser plays in a stream besides the picture: sound that need
/// not be converted, and how many channels its output has.
typedef BrowserAudio = ({bool opus, bool flac, int channels});

Future<bool?> browserSupports(BrowserVideo video) async => null;

Future<bool?> browserStreams(BrowserStream video) async => null;

BrowserAudio browserAudio() => (opus: false, flac: false, channels: 2);

/// Bound the first wait. A late browser answer can help the next negotiation
/// without reopening the current stream or probing the same format twice.
class BrowserAnswers<T> {
  final _entries = <T, Future<bool?>>{};

  Future<bool?> lookup(T video, Future<bool?> Function(T) check) {
    final existing = _entries[video];
    if (existing != null) return existing;
    if (_entries.length >= 64) _entries.remove(_entries.keys.first);

    final probe = check(video).onError((Object error, StackTrace stack) => null);
    late final Future<bool?> bounded;
    bounded = probe.timeout(const Duration(milliseconds: 50), onTimeout: () {
      probe.then((answer) {
        if (answer != null && identical(_entries[video], bounded)) _entries[video] = probe;
      });
      return null;
    });
    return _entries[video] = bounded;
  }
}
