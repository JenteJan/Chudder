/// Only public playback properties. Never collect paths, URLs or headers.
typedef PlaybackDiagnostics = ({
  String? codec,
  String? hardware,
  String? output,
  String? transfer,
  int? outputDrops,
  int? decoderDrops,
  double? cacheSeconds,
  double? displayHz,
  String? fallback,
});

Future<PlaybackDiagnostics> readPlaybackDiagnostics(Future<String?> Function(String) read, {String? fallback}) async {
  Future<String?> property(String name) async {
    final value = (await read(name))?.trim();
    return value == null || value.isEmpty || value == 'unavailable' ? null : value;
  }

  Future<int?> count(String name) async {
    final value = int.tryParse(await property(name) ?? '');
    return value != null && value >= 0 ? value : null;
  }

  Future<double?> measurement(String name) async {
    final value = double.tryParse(await property(name) ?? '');
    return value != null && value.isFinite && value >= 0 ? value : null;
  }

  return (
    codec: await property('current-tracks/video/codec'),
    hardware: await property('hwdec-current'),
    output: await property('current-vo'),
    transfer: await property('video-params/gamma'),
    outputDrops: await count('frame-drop-count'),
    decoderDrops: await count('decoder-frame-drop-count'),
    cacheSeconds: await measurement('demuxer-cache-duration'),
    displayHz: await measurement('display-fps'),
    fallback: fallback,
  );
}
