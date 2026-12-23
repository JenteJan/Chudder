import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/wrappers/players/display_hdr.dart';

/// mpv's own output in HDR: gpu-next drawing into a swapchain that takes the
/// film's colour space (`target-colorspace-hint`), as in the macOS video
/// layer, where an HDR film's swapchain is PQ and the screen shows it as
/// extended dynamic range. Nothing to switch on the window.
///
/// - HDR on: the hint, so an HDR film's swapchain is PQ. An SDR film still
///   gets an SDR swapchain from it ([followsContent]).
/// - HDR off: no hint; the swapchain stays SDR and mpv tone-maps HDR into it.
/// - Brightness: PQ is absolute - 203 nits as mastered is 203 nits on the
///   screen - so a brighter paper white is a gain on the film's light
///   ([MpvHdrGain]): black stays black. With the hint mpv draws in the film's
///   own colour space and does not tone-map, and macOS clips what is past the
///   screen's headroom, so the shader eases the highlights the gain lifts
///   into what the screen can show ([hdrGainPeakNits]).
///
/// The hint is this output's alone: the layer sets it again on every new
/// surface from [hintValue], so a surface made while HDR is off stays SDR.
class MpvColourSpaceHdrOutput implements HdrVideoOutput {
  /// [hdr]: whether the context starts with the hint (the HDR setting), and
  /// [paperWhiteNits] the brightness it starts at.
  MpvColourSpaceHdrOutput({
    required this.setProperty,
    required this.onGain,
    bool hdr = true,
    double paperWhiteNits = mpvReferenceWhiteNits,
  }) : _hdr = hdr,
       _paperWhite = paperWhiteNits;

  /// Sets an mpv property on the player's context.
  final Future<void> Function(String name, String value) setProperty;

  /// The brightness gain to draw HDR films with from now on (1: as
  /// mastered); the player puts it in its picture shaders (see
  /// [mpvPictureShaders]).
  final void Function(double gain) onGain;

  bool _hdr;
  double _paperWhite;

  /// Whether the output is in HDR now.
  bool get hdr => _hdr;

  /// The film is known to be SDR (see [setSdrFilm]).
  bool _sdrFilm = false;

  /// `target-colorspace-hint` as this output has it.
  String get hintValue => _hdr && !_sdrFilm ? 'yes' : 'no';

  /// Whether the film playing is SDR; false as a film opens, until its picture
  /// tells. An SDR film goes without the hint: with it the layer was BT.709,
  /// which macOS shows with darker shadows than the same film has in the
  /// app's texture and on every other platform.
  Future<void> setSdrFilm(bool sdr) async {
    if (sdr == _sdrFilm) return;
    final before = hintValue;
    _sdrFilm = sdr;
    if (hintValue != before) await setProperty('target-colorspace-hint', hintValue);
  }

  /// The brightness gain as this output has it (1: as mastered).
  double get gain => _hdr ? hdrGainFor(_paperWhite) : 1.0;

  @override
  bool get followsContent => true;

  @override
  Future<bool> setHdr(bool enabled) async {
    _hdr = enabled;
    await setProperty('target-colorspace-hint', hintValue);
    onGain(gain);
    return true;
  }

  @override
  Future<void> setHdrPaperWhite(double nits) async {
    _paperWhite = nits;
    onGain(gain);
  }
}

/// mpv's reference white, the nits a film's paper white is mastered at.
const double mpvReferenceWhiteNits = 203;

/// The gain on an HDR film's light that puts its paper white at
/// [paperWhiteNits]: 1 as mastered, never darker.
double hdrGainFor(double paperWhiteNits) => math.max(1.0, paperWhiteNits / mpvReferenceWhiteNits);

/// PQ's own limit: no roll-off at all.
const double _pqPeakNits = 10000;

/// The brightest an HDR film is drawn with a brightness gain: the screen's
/// [headroom] over its SDR white, which macOS puts at 100 nits of PQ. Never
/// under twice the paper white, so a screen with little headroom left keeps
/// some highlight above white. No limit while the headroom is not known.
double hdrGainPeakNits(double? headroom, double paperWhiteNits) {
  if (headroom == null) return _pqPeakNits;
  return (headroom * 100).clamp(math.min(2 * paperWhiteNits, _pqPeakNits), _pqPeakNits).toDouble();
}

/// The HDR brightness gain as an mpv user shader: on the film's picture as
/// it is coded (PQ or HLG), before mpv linearises and tone-maps it.
@immutable
class MpvHdrGain {
  const MpvHdrGain({required this.path, required this.gain, required this.hlg, this.peakNits = _pqPeakNits});

  /// The shader file ([hdrGainShaderSource]).
  final String path;
  final double gain;

  /// The film is HLG rather than PQ.
  final bool hlg;

  /// Where a PQ film's highlights end up at most ([hdrGainPeakNits]).
  final double peakNits;

  /// mpv's `glsl-shader-opts` for it.
  String get shaderOptions => 'chudder_gain=${gain.toStringAsFixed(4)},chudder_hlg=${hlg ? 1 : 0},chudder_peak=${peakNits.round()}';

  @override
  bool operator ==(Object other) => other is MpvHdrGain &&
      other.path == path &&
      other.gain == gain &&
      other.hlg == hlg &&
      other.peakNits == peakNits;

  @override
  int get hashCode => Object.hash(path, gain, hlg, peakNits);
}

/// The picture shaders mpv gets: [scaling]'s (mpvScalingOptions, or its
/// defaults where upscaling quality does not apply) with the HDR brightness
/// [gain] after them, while there is one. [separator] is mpv's list
/// separator for paths (`;` on Windows, `:` elsewhere).
Map<String, String> mpvPictureShaders(Map<String, String> scaling, MpvHdrGain? gain, {required String separator}) {
  if (gain == null) return scaling;
  final shaders = [...?scaling['glsl-shaders']?.split(separator).where((path) => path.isNotEmpty), gain.path];
  // The options before the list: a shader loaded first drew a frame or two
  // at its default gain.
  return {
    for (final MapEntry(:key, :value) in scaling.entries)
      if (key != 'glsl-shaders') key: value,
    'glsl-shader-opts': gain.shaderOptions,
    'glsl-shaders': shaders.join(separator),
  };
}

/// The brightness gain, for libplacebo's mpv-style hooks: `MAIN` is the
/// picture in RGB, still coded as the film is (PQ or HLG), before mpv
/// linearises it. The gain is on light, not on the code: decoded, scaled,
/// coded again. The parameters are dynamic, so neither a brightness step nor
/// the next film's curve (`chudder_hlg`) needs a new shader.
///
/// PQ light goes up to `chudder_peak` nits: the upper half of it eases in, by
/// the brightest channel so a highlight keeps its colour. Left to macOS, all
/// that was lifted past the screen's headroom clipped to one flat patch.
///
/// HLG has no code above its peak either, and mpv clipped what went past it:
/// every step brighter than mastered showed the same 763-nit highlights on
/// the Mac. Its light goes through `g l / (1 + (g - 1) l)` instead: the gain
/// in the shadows and midtones, easing to the peak, which stays where it was.
///
/// Negative or NaN input (out-of-range chroma) is taken as black first.
const hdrGainShaderSource = '''
//!PARAM chudder_gain
//!DESC HDR brightness: the film's light times this
//!TYPE DYNAMIC float
//!MINIMUM 1.0
//!MAXIMUM 10.0
1.0

//!PARAM chudder_hlg
//!DESC The film is HLG (1) rather than PQ (0)
//!TYPE DYNAMIC int
//!MINIMUM 0
//!MAXIMUM 1
0

//!PARAM chudder_peak
//!DESC The brightest a PQ film is drawn, in nits
//!TYPE DYNAMIC float
//!MINIMUM 100.0
//!MAXIMUM 10000.0
10000.0

//!HOOK MAIN
//!BIND HOOKED
//!DESC Chudder HDR brightness

vec3 chudder_safe(vec3 v) {
    return clamp(mix(v, vec3(0.0), isnan(v)), 0.0, 1.0);
}

const float HLG_A = 0.17883277;
const float HLG_B = 0.28466892;
const float HLG_C = 0.55991073;

vec3 chudder_hlg_decode(vec3 e) {
    e = chudder_safe(e);
    return mix(e * e / 3.0, (exp((e - HLG_C) / HLG_A) + HLG_B) / 12.0, step(vec3(0.5), e));
}

vec3 chudder_hlg_encode(vec3 l) {
    l = max(l, 0.0);
    return mix(sqrt(3.0 * l), HLG_A * log(max(12.0 * l - HLG_B, 1e-6)) + HLG_C, step(vec3(1.0 / 12.0), l));
}

const float PQ_M1 = 0.1593017578125;
const float PQ_M2 = 78.84375;
const float PQ_C1 = 0.8359375;
const float PQ_C2 = 18.8515625;
const float PQ_C3 = 18.6875;

vec3 chudder_pq_decode(vec3 e) {
    vec3 p = pow(chudder_safe(e), vec3(1.0 / PQ_M2));
    return pow(max(p - PQ_C1, 0.0) / (PQ_C2 - PQ_C3 * p), vec3(1.0 / PQ_M1));
}

vec3 chudder_pq_encode(vec3 l) {
    vec3 p = pow(clamp(l, 0.0, 1.0), vec3(PQ_M1));
    return pow((PQ_C1 + PQ_C2 * p) / (1.0 + PQ_C3 * p), vec3(PQ_M2));
}

vec3 chudder_roll_off(vec3 light) {
    float peak = chudder_peak / 10000.0;
    float knee = 0.5 * peak;
    float top = max(light.r, max(light.g, light.b));
    if (peak >= 1.0 || top <= knee)
        return light;
    float over = (top - knee) / (peak - knee);
    return light * ((knee + (peak - knee) * over / (1.0 + over)) / top);
}

vec4 hook() {
    vec4 color = HOOKED_tex(HOOKED_pos);
    if (chudder_hlg != 0) {
        vec3 light = chudder_hlg_decode(color.rgb);
        light = chudder_gain * light / (1.0 + (chudder_gain - 1.0) * light);
        color.rgb = chudder_hlg_encode(light);
    } else {
        color.rgb = chudder_pq_encode(chudder_roll_off(chudder_pq_decode(color.rgb) * chudder_gain));
    }
    return color;
}
''';

Future<String?>? _shaderPath;

/// The gain shader on disk, in the app's cache (mpv takes shaders by path);
/// null where there is no file system. Written again when the system has
/// emptied the cache meanwhile.
Future<String?> hdrGainShaderPath() async {
  final path = await (_shaderPath ??= _writeShader());
  if (path != null && File(path).existsSync()) return path;
  return _shaderPath = _writeShader();
}

Future<String?> _writeShader() async {
  if (kIsWeb) return null;
  try {
    final dir = Directory(p.join((await getApplicationCacheDirectory()).path, 'mpv-hdr'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'chudder_hdr_brightness.glsl'));
    await file.writeAsString(hdrGainShaderSource, flush: true);
    return file.path;
  } catch (_) {
    return null;
  }
}
