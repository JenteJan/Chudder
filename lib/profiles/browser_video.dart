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

Future<bool?> browserSupports(BrowserVideo video) async => null;

/// Bound the first wait. A late browser answer can help the next negotiation
/// without reopening the current stream or probing the same format twice.
class BrowserVideoCache {
  final _entries = <BrowserVideo, Future<bool?>>{};

  Future<bool?> lookup(BrowserVideo video, Future<bool?> Function(BrowserVideo) check) {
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
