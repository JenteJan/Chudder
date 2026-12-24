/// How mpv opens what the server converts (HLS), so the first picture does
/// not wait for more than it needs. Measured with the app's libmpv on a
/// 20 Mbit/s line, an 8 Mbit/s film: 4.8 s to the first picture became 1.3 s
/// from the beginning, and 1.5 s from a place further on.
class MpvConversionOpen {
  MpvConversionOpen({required this.setProperty, required this.command});

  final Future<void> Function(String name, String value) setProperty;
  final Future<void> Function(List<String> args) command;

  /// The frame rate given for the file last opened; null when mpv was left to
  /// find it out.
  String? _rate;

  /// Once per player. FFmpeg asks for the piece after the one it needs over a
  /// second connection at the same time, and the two share the line: the
  /// first came in at half its speed.
  Future<void> configure() => command(const ['change-list', 'demuxer-lavf-o', 'append', 'http_multiple=0']);

  /// Before the file at [url] opens at [place].
  ///
  /// FFmpeg reads the first piece in full to find out what is in a stream. On
  /// the way to a place further on that is a piece nobody sees, and the fMP4
  /// the server makes says it all in its header already - save the frame rate,
  /// which the television's screen is matched to: that is [frameRate], from
  /// the server. Without it, or in any other container, FFmpeg looks as ever.
  Future<void> prepare(String url, Duration place, {required bool conversion, double? frameRate}) async {
    final skips = conversion &&
        place > Duration.zero &&
        frameRate != null &&
        frameRate > 0 &&
        isFragmentedMp4(url);
    final rate = skips ? frameRate.toStringAsFixed(3) : null;
    if (rate == _rate) return;
    _rate = rate;
    await setProperty('container-fps-override', rate ?? '0');
    await setProperty('demuxer-lavf-probe-info', skips ? 'nostreams' : 'auto');
  }

  /// Whether [url] is a playlist of the server's in fMP4 pieces.
  static bool isFragmentedMp4(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.path.toLowerCase().endsWith('.m3u8')) return false;
    return uri.queryParameters.entries
        .any((entry) => entry.key.toLowerCase() == 'segmentcontainer' && entry.value.toLowerCase() == 'mp4');
  }
}

/// What mpv's `start` is for [place]: none at the very beginning. A start of
/// zero is a seek to mpv all the same: a converted film threw its first
/// pieces away and fetched them again, and an mkv first went to the end of
/// the file for its index.
String mpvStart(Duration place) => place <= Duration.zero ? 'none' : '${place.inMilliseconds / 1000}';
