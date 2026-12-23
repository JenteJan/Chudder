import 'package:flutter/foundation.dart';

/// mpv's newer renderer, the one that shows Dolby Vision profile 5 right.
const mpvGpuNext = 'gpu-next';

/// Its older one. Both draw with Direct3D 11 on Windows; media_kit's `sw`
/// does not.
const mpvGpu = 'gpu';

/// Where media_kit puts the renderer its video output drew with: gpu,
/// gpu-next or sw.
const mpvRendererProperty = 'user-data/media-kit/renderer';

/// The renderer the last film player really came up with; null before that.
/// Not what was asked for. For a texture media_kit tells once its video output
/// is there: where gpu-next cannot start, it goes on with gpu. For the macOS
/// layer it is gpu-next once mpv has the layer, until mpv says it cannot draw
/// there (see [mpvVideoOutputFailed]).
final mpvRendererInUse = ValueNotifier<String?>(null);

/// The start of what mpv says when its video output would not start. The film
/// goes on with sound alone.
const mpvVideoOutputFailed = 'Error opening/initializing the selected video_out';

/// [value] of [mpvRendererProperty] as a name. mpv returns user-data as a
/// node, so a string comes back in JSON quotes ("gpu-next").
String? mpvRendererName(String? value) {
  if (value == null) return null;
  var name = value.trim();
  if (name.length >= 2 && name.startsWith('"') && name.endsWith('"')) name = name.substring(1, name.length - 1).trim();
  return name.isEmpty ? null : name;
}
