/// Only public playback properties. Never collect paths, URLs or headers.
typedef PlaybackDiagnostics = ({
  String? codec,
  String? hardware,
  String? output,
  String? renderer,
  String? transfer,
  int? outputDrops,
  int? decoderDrops,
  double? cacheSeconds,
  double? displayHz,
  String? fallback,
});

/// Whether a file that plays shows its picture and keeps up. [dropped] is
/// how many frames went missing in it, of about [frames].
///
/// A codec the hardware lacks plays on with its sound alone: mpv then has no
/// video track left, or decodes on the processor for an output that only the
/// decoder itself can draw to.
bool pictureKeepsUp(PlaybackDiagnostics sample, {required int dropped, required int frames}) {
  if (sample.codec == null || sample.output == null || sample.output == 'null') return false;
  final hardware = sample.hardware != null && sample.hardware != 'no';
  if (sample.output == 'mediacodec_embed' && !hardware) return false;
  return dropped <= frames * 0.2;
}

/// Samples [read] every [interval] until [stopped], each read awaited before
/// the next is scheduled so a busy player never builds up a queue of reads.
/// A sample that cannot be read (the file still opening, mpv's player being
/// replaced) is passed on as null and polling goes on, so the rows come back
/// without the panel being reopened.
Stream<PlaybackDiagnostics?> pollPlaybackDiagnostics(
  Future<PlaybackDiagnostics?> Function() read, {
  required bool Function() stopped,
  Duration interval = const Duration(seconds: 1),
}) async* {
  while (!stopped()) {
    final sample = await read();
    if (stopped()) return;
    yield sample;
    await Future<void>.delayed(interval);
  }
}

/// Where media_kit puts the renderer its video output drew with: gpu,
/// gpu-next or sw.
const mpvRendererProperty = 'user-data/media-kit/renderer';

/// [value] of [mpvRendererProperty] as a name. mpv returns user-data as a
/// node, so a string comes back in JSON quotes ("gpu-next").
String? mpvRendererName(String? value) {
  if (value == null) return null;
  var name = value.trim();
  if (name.length >= 2 && name.startsWith('"') && name.endsWith('"')) name = name.substring(1, name.length - 1).trim();
  return name.isEmpty ? null : name;
}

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
    renderer: mpvRendererName(await property(mpvRendererProperty)),
    transfer: await property('video-params/gamma'),
    outputDrops: await count('frame-drop-count'),
    decoderDrops: await count('decoder-frame-drop-count'),
    cacheSeconds: await measurement('demuxer-cache-duration'),
    displayHz: await measurement('display-fps'),
    fallback: fallback,
  );
}
