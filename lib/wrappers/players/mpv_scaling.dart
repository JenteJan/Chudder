/// "Upscaling quality": how mpv enlarges a video smaller than the window, on
/// Windows.
///
/// Measured with chudder-lab/bench/scaling: Chudder's own libmpv drawing
/// through the render API on Direct3D 11 (as the app does) into a 2560x1440
/// texture, GPU time per frame from D3D11 timestamp queries round the render
/// call, on an RTX 3070. See [mpvScalingOptions] for the numbers.
///
/// mpv compiles the shaders (GLSL, through shaderc and SPIRV-Cross, which
/// its Windows build carries for Direct3D 11 anyway); a shader that fails is
/// logged and skipped, and the picture is drawn without it.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:chudder/models/settings/video_player_settings.dart';

/// The shaders' folder among the app's assets (third-party files; their
/// licences lie beside them).
const mpvShaderAssetDir = 'assets/mpv_shaders';

/// The film shader: FSRCNNX x2, 8 filters (igv, LGPL-3.0-or-later).
const filmShaders = ['FSRCNNX_x2_8-0-4-1.glsl'];

/// The animation shader: Anime4K's small x2 CNN upscaler (bloc97, MIT).
/// Without Anime4K's highlight clamp, which has no size condition of its
/// own: it ran on 4K films too (+0.7 ms) and added 0.25 ms at 1080p.
const animationShaders = ['Anime4K_Upscale_CNN_x2_S.glsl'];

/// Where the bundled shaders are on disk: Flutter puts a Windows app's
/// assets in data/flutter_assets next to its exe.
String mpvShaderDir() => p.join(
  File(Platform.resolvedExecutable).parent.path,
  'data',
  'flutter_assets',
  p.joinAll(mpvShaderAssetDir.split('/')),
);

/// What a new context has for what [mpvScalingOptions] sets: Chudder as it
/// always was. Set back only after another tier was on.
///
/// Not mpv's own defaults (lanczos and hermite): media_kit sets `scale` and
/// `dscale` to bilinear on every context it makes, and `cscale` follows
/// `scale` while unset. With mpv's values here, Off after another tier was
/// a dearer filter than the Off a film starts with, and Sharp changed how a
/// picture made smaller is drawn.
const mpvDefaultScaling = {
  'scale': 'bilinear',
  'cscale': '',
  'dscale': 'bilinear',
  'correct-downscaling': 'no',
  'glsl-shaders': '',
};

/// How a picture is made smaller, at every tier: a 4K film in a small window
/// shimmered with media_kit's plain bilinear, which skips most of the picture.
const mpvDownscaling = {'dscale': 'hermite', 'correct-downscaling': 'yes'};

/// The mpv properties for [tier]: every key of [mpvDefaultScaling], so one
/// tier replaces the last whole.
///
/// A tier only changes how a picture is enlarged: mpv's `scale` is only used
/// when the video is smaller than the window, and every shader carries its
/// own condition (FSRCNNX at more than 1.3x, Anime4K at more than 1.2x).
/// `cscale` is held at lanczos: unset it follows `scale`, and chroma is
/// enlarged at every size - a 4K film's too, where EWA chroma cost 0.5 ms
/// more a frame for nothing to see. A [large] video (4K) gets no shader
/// either: Anime4K's skipped passes still cost 0.1 ms there. So a 4K film
/// on a 1440p screen is drawn the same at every tier. [mpvDownscaling] costs
/// up to 0.25 ms on a 4K film, next to nothing on the rest.
///
/// Measured (RTX 3070 at 1680 MHz, 2560x1440 target, median GPU ms per
/// frame, everything mpv draws; off / Sharp / Best):
/// - 1920x804 film:  0.48 / 1.00 / 2.51 (FSRCNNX); Anime4K 1.04
/// - 1280x536 film:  0.32 / 0.55 / 1.02 (FSRCNNX); Anime4K 0.42
/// - 1920x1080 lines: 0.63 / 1.27 / 3.07 (FSRCNNX); Anime4K 1.37
/// - 3840x1608 film: 1.13 / 1.13 / 1.13 - and the same picture.
///
/// [animation] picks the animation shader for [VideoUpscaling.best], and a
/// [poorFile] gets none (see [isPoorVideo]).
/// [hdr]: the shaders work on the picture before tone mapping, in the
/// film's own PQ or HLG coding; drawn to the HDR output they left NaN
/// specks in the picture. An HDR film gets the sharp filter only.
Map<String, String> mpvScalingOptions(
  VideoUpscaling tier, {
  required bool animation,
  required bool hdr,
  bool large = false,
  bool poorFile = false,
  required String shaderDir,
}) {
  final shaders = switch (tier) {
    VideoUpscaling.best when !hdr && !large && !poorFile =>
      animation ? animationShaders : filmShaders,
    _ => const <String>[],
  };
  return {
    ...mpvDefaultScaling,
    ...mpvDownscaling,
    if (tier != VideoUpscaling.off) ...{
      'scale': 'ewa_lanczossharp',
      'cscale': 'lanczos',
    },
    // mpv's list separator for paths on Windows.
    'glsl-shaders': shaders
        .map((name) => p.join(shaderDir, name))
        .join(Platform.isWindows ? ';' : ':'),
  };
}

/// Whether a video of [width] x [height] is one no screen enlarges: 4K and
/// up (a 4K scope film is 3840 x 1600).
bool isLargeVideo(double width, double height) =>
    width >= 3200 || height >= 2000;

/// The bits per pixel under which a file is poor, by how far its codec makes
/// them go. Measured with chudder-lab/bench/picture_ideas (sweep.py) on a CG
/// film at set bitrates and three film scenes at set qualities: there Best
/// loses to Sharp, as its shaders sharpen the blocks and noise too. A clean
/// film gets by with half as much, a grainy one needs twice as much.
double _poorBitsPerPixel(String codec) => switch (codec.toLowerCase()) {
  'hevc' || 'h265' || 'av1' || 'vp9' => 0.025,
  'mpeg2video' || 'mpeg2' || 'mpeg1video' => 0.12,
  'mpeg4' || 'msmpeg4v3' || 'msmpeg4v2' || 'h263' || 'wmv1' || 'wmv2' => 0.1,
  _ => 0.05,
};

/// Whether a file is so tightly compressed that Best's shaders make it worse.
/// False when the server does not know its bitrate. More than 30 frames a
/// second count as 30: the extra ones differ little and cost few bits.
bool isPoorVideo({
  required String codec,
  required int width,
  required int height,
  required double frameRate,
  required int? bitRate,
}) {
  if (bitRate == null || bitRate <= 0 || width <= 0 || height <= 0) return false;
  final frames = frameRate > 0 ? frameRate.clamp(1, 30) : 24;
  return bitRate / (width * height * frames) < _poorBitsPerPixel(codec);
}

/// What to set on mpv to go from [applied] to [wanted]: only what differs.
/// [applied] null is a new context, at mpv's own scaling - so with sharper
/// scaling off, nothing is set at all.
Map<String, String> mpvScalingChanges(
  Map<String, String>? applied,
  Map<String, String> wanted,
) {
  final from = applied ?? mpvDefaultScaling;
  return {
    for (final MapEntry(:key, :value) in wanted.entries)
      if (from[key] != value) key: value,
  };
}

/// Whether [genres] say the item is animation: Animation, Anime, and the
/// same in the languages a server's metadata comes in (Animatie, Animación,
/// Animação, Animazione, Zeichentrick, アニメ).
bool genresSayAnimation(Iterable<String> genres) => genres.any((genre) {
  final name = genre.toLowerCase();
  return name.contains('anim') ||
      name.contains('zeichentrick') ||
      name.contains('cartoon') ||
      name.contains('アニメ');
});

/// What the film playing is upscaled as, for [VideoUpscaling.best]: the
/// person's [choice] for it, else what its genres say.
class UpscalingSubject {
  const UpscalingSubject({
    this.choice = UpscalingContent.auto,
    this.genresSayAnimation = false,
    this.poorFile = false,
  });

  final UpscalingContent choice;

  /// What the item's genres say (its series' for an episode without any).
  final bool genresSayAnimation;

  /// Whether the file is too poor for the shaders (see [isPoorVideo]).
  final bool poorFile;

  /// Whether that decides: not once the person says film or animation.
  bool get poorFileCounts => poorFile && choice == UpscalingContent.auto;

  /// Whether to use the animation shader.
  bool get animation => switch (choice) {
    UpscalingContent.film => false,
    UpscalingContent.animation => true,
    UpscalingContent.auto => genresSayAnimation,
  };

  UpscalingSubject copyWith({
    UpscalingContent? choice,
    bool? genresSayAnimation,
    bool? poorFile,
  }) => UpscalingSubject(
    choice: choice ?? this.choice,
    genresSayAnimation: genresSayAnimation ?? this.genresSayAnimation,
    poorFile: poorFile ?? this.poorFile,
  );

  @override
  bool operator ==(Object other) =>
      other is UpscalingSubject &&
      other.choice == choice &&
      other.genresSayAnimation == genresSayAnimation &&
      other.poorFile == poorFile;

  @override
  int get hashCode => Object.hash(choice, genresSayAnimation, poorFile);
}
