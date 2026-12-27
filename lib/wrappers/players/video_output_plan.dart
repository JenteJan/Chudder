import 'package:flutter/foundation.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/wrappers/players/mpv_renderer.dart';

/// Codecs mpv hands to MediaCodec (`hwdec-codecs`; media_kit sets the same
/// for its texture, see [VideoOutputPlan.hwdecCodecs]): a file in any other decodes in software whatever is asked, so its software decoding
/// is no sign that the hardware path failed.
const hardwareDecodedCodecs = {'h264', 'hevc', 'mpeg4', 'mpeg2video', 'vp8', 'vp9', 'av1'};

/// How mpv's picture reaches the screen on this device: one decision for
/// televisions, phones and tablets alike, made where the player is set up.
@immutable
class VideoOutputPlan {
  const VideoOutputPlan({
    this.layer = false,
    this.textureVo,
    this.hwdec,
    this.layerVo = 'gpu',
    this.hwdecFallback,
    this.layerOptions = const {},
    this.layerSizeProperty = 'android-surface-size',
    this.hdrTexture = false,
    this.hdrSurface = false,
    this.textureRenderer,
    this.software = false,
  });

  /// Anything but Android, Windows and macOS: media_kit's own choices, no
  /// layer.
  static const plain = VideoOutputPlan();

  /// Windows: media_kit's own choices, its texture able to go HDR for the
  /// window's HDR swap chain (Chudder's media_kit fork).
  static const windowsTexture = VideoOutputPlan(hdrTexture: true);

  /// Windows with hardware acceleration off: media_kit has mpv draw on the
  /// processor, which knows no HDR, debanding, upscaling or renderers.
  static const windowsSoftware = VideoOutputPlan(software: true);

  /// macOS without its layer - an Intel Mac, the compatibility renderer, or a
  /// layer that would not start: media_kit's texture with mpv's older
  /// renderer, in SDR.
  static const macosTexture = VideoOutputPlan(textureRenderer: 'gpu');

  /// mpv's output into the macOS layer (VideoLayerHost): gpu-next through
  /// Vulkan (MoltenVK) into the CAMetalLayer given as `wid`, whose swapchain
  /// takes the film's colour space - PQ or HLG for HDR, which the system
  /// shows as EDR. The layer's size in pixels is its own (bounds and scale),
  /// so there is no size property.
  static const macosLayerOptions = {
    'gpu-api': 'vulkan',
    'gpu-context': 'moltenvk',
    'target-colorspace-hint': 'yes',
  };

  /// Works the plan out for this device. [layerActive] is whether the app is
  /// see-through now (VideoSurface.active), so a layer under it shows;
  /// [layerFollowsMoves] whether that layer can follow a picture that moves
  /// (VideoSurface.followsMoves). [renderer] is mpv's renderer as the settings
  /// have it: the macOS layer needs gpu-next.
  factory VideoOutputPlan.of({
    required bool android,
    required bool television,
    required bool hardwareAccel,
    required bool layerActive,
    bool layerFollowsMoves = true,
    bool macos = false,
    bool windows = false,
    String renderer = mpvGpuNext,
  }) {
    if (windows) return hardwareAccel ? windowsTexture : windowsSoftware;
    if (macos) {
      if (!layerActive || renderer != mpvGpuNext) return macosTexture;
      return VideoOutputPlan(
        layer: true,
        layerVo: 'gpu-next',
        hwdec: hardwareAccel ? 'videotoolbox' : null,
        layerOptions: macosLayerOptions,
        layerSizeProperty: null,
      );
    }
    if (!android) return plain;
    if (television) {
      // The decoder draws straight into the picture: the default copies every
      // frame back out of it and through mpv's renderer, which stuttered on a
      // Chromecast HD at 1080p. Without hardware decoding there is nothing to
      // draw straight from, and so no layer either.
      if (!hardwareAccel) return plain;
      return VideoOutputPlan(
        layer: layerActive,
        textureVo: 'mediacodec_embed',
        hwdec: 'mediacodec',
        layerVo: 'mediacodec_embed',
      );
    }
    // A phone or a tablet keeps mpv's renderer - subtitles, libass, dithering
    // - in the texture and in the layer alike, and decodes without a copy:
    // `mediacodec` with vo=gpu is mpv's AImageReader path, where the decoded
    // frame is sampled where it lies. media_kit's `auto-safe` settled on
    // `mediacodec-copy` on a Pixel 8 (every frame copied out through a
    // ByteBuffer; ~20 of 24 fps full screen). Unmeasured until a Pixel run.
    // Hardware decoding off asks for nothing: media_kit then sets `no` for its
    // texture, and the layer is given it (see [layerHwdec]).
    //
    // The layer goes wherever the picture does - the mini player, the pull
    // down, the flights between them, picture-in-picture - so only where it
    // can be moved with them, frame by frame.
    return VideoOutputPlan(
      layer: layerActive && layerFollowsMoves,
      hdrSurface: true,
      hwdec: hardwareAccel ? 'mediacodec' : null,
      hwdecFallback: hardwareAccel ? 'auto-safe' : null,
    );
  }

  /// This device, as the app runs now.
  factory VideoOutputPlan.here({
    required bool hardwareAccel,
    required bool layerActive,
    bool layerFollowsMoves = true,
    String renderer = mpvGpuNext,
  }) => VideoOutputPlan.of(
    android: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
    television: leanBackMode,
    hardwareAccel: hardwareAccel,
    layerActive: layerActive,
    layerFollowsMoves: layerFollowsMoves,
    macos: !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS,
    windows: !kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
    renderer: renderer,
  );

  /// Whether the picture is in its own layer under the app (see
  /// VideoSurface) for the whole session, wherever it is shown:
  /// television, phone and tablet alike. Otherwise it is in the texture.
  final bool layer;

  /// The output for media_kit's texture; null for its default (`gpu`).
  final String? textureVo;

  /// The hardware decoder asked for; null for media_kit's default
  /// (`auto-safe`, or `no` with hardware decoding off).
  final String? hwdec;

  /// The `hwdec` mpv is given for the layer, which media_kit does not set up.
  String get layerHwdec => hwdec ?? 'no';

  /// mpv's `hwdec-codecs` for the layer, null for its own list. That one leaves
  /// out MPEG-2 and MPEG-4, which then decode in software - and on a
  /// television, where only the decoder's own frames reach the screen, such a
  /// film (a DVD, live TV) had sound and no picture.
  String? get hwdecCodecs => layer && hwdec == 'mediacodec' ? hardwareDecodedCodecs.join(',') : null;

  /// The output mpv draws into the layer with.
  final String layerVo;

  /// What a file goes back to when [hwdec] did not take (see
  /// [needsHwdecFallback]); null where there is nothing to go back to.
  final String? hwdecFallback;

  /// mpv options the layer's output needs, set before its [layerVo].
  final Map<String, String> layerOptions;

  /// The mpv property the layer's buffer size goes to, null where the layer
  /// carries its own size.
  final String? layerSizeProperty;

  /// Whether media_kit's texture can go HDR (see [windowsTexture]).
  final bool hdrTexture;

  /// Whether the layer's surface can be made an HDR one for mpv to draw PQ
  /// into (Android phones and tablets, see MpvSurfaceHdrOutput).
  final bool hdrSurface;

  /// The renderer the texture draws with; null for the one in the settings
  /// (VideoPlayerSettingsModel.mpvRenderer).
  final String? textureRenderer;

  /// Whether mpv draws on the processor rather than the graphics card (see
  /// [windowsSoftware]).
  final bool software;

  /// How the picture can reach the screen in HDR, if at all.
  HdrRoute get hdr {
    if (!layer) return hdrTexture ? HdrRoute.texture : HdrRoute.none;
    if (!mpvDraws) return HdrRoute.decoderLayer;
    if (hdrSurface) return HdrRoute.surface;
    return layerOptions['target-colorspace-hint'] == 'yes' ? HdrRoute.colourSpace : HdrRoute.none;
  }

  /// Whether mpv draws the picture itself - subtitles, libass, dithering -
  /// rather than the decoder handing frames straight to the screen.
  bool get mpvDraws => textureVo != 'mediacodec_embed';

  /// How much mpv smooths the audio clock it times the frames by (its
  /// `autosync`; 0 takes each reading as it comes).
  ///
  /// Where the decoder hands frames straight to the screen, a frame goes up
  /// on the refresh after the moment mpv lets it go, and that moment is
  /// worked out afresh for every frame from how much sound is still queued.
  /// The output does not always say that smoothly: for passed-through
  /// sound (IEC 61937) mpv reads the AudioTrack's play head, which moves in
  /// whole bursts of tens of milliseconds, so frames went out early and late
  /// by that much - two in one refresh, one dropped, the refresh before
  /// showing the last frame again. Simulated on a Chromecast HD (32 ms
  /// steps, 24 fps on a 24 Hz screen): 36% of the frames held twice
  /// without smoothing, none at 100. The film's own sync still follows the
  /// sound: a step in it is taken in over some 100 frames (four seconds),
  /// and after a seek the first frame is placed exactly again.
  int get audioClockSmoothing => mpvDraws ? 0 : 100;

  /// Whether the decoder's frames go to the screen a little ahead, each with
  /// a presentation time on the display's vsync (libmpv's
  /// `vo-mediacodec-embed-timed`), instead of each one let go untimed when
  /// its moment comes.
  ///
  /// The screen keeps only the newest frame at each refresh, so two frames
  /// let go within one refresh show the first never and the one before it
  /// twice. With the screen matched to the film and frames going out close
  /// to a refresh, that happened all the time: a Chromecast HD at 24 Hz held
  /// 25-31% of the frames twice in about one start in five. Timed, each
  /// frame waits for a refresh of its own. A libmpv without the option keeps
  /// letting frames go untimed.
  bool get timedRelease => !mpvDraws;

  /// Whether the texture is made at all: not when the picture is in the layer.
  bool get usesTexture => !layer;

  /// The output mpv draws with: into the layer or into the texture.
  String get vo => layer ? layerVo : textureVo ?? 'gpu';

  @override
  bool operator ==(Object other) =>
      other is VideoOutputPlan &&
      other.layer == layer &&
      other.textureVo == textureVo &&
      other.hwdec == hwdec &&
      other.layerVo == layerVo &&
      other.hwdecFallback == hwdecFallback &&
      mapEquals(other.layerOptions, layerOptions) &&
      other.layerSizeProperty == layerSizeProperty &&
      other.hdrTexture == hdrTexture &&
      other.hdrSurface == hdrSurface &&
      other.textureRenderer == textureRenderer &&
      other.software == software;

  @override
  int get hashCode => Object.hash(
    layer,
    textureVo,
    hwdec,
    layerVo,
    hwdecFallback,
    Object.hashAllUnordered(layerOptions.entries.map((e) => Object.hash(e.key, e.value))),
    layerSizeProperty,
    hdrTexture,
    hdrSurface,
    textureRenderer,
    software,
  );

  @override
  String toString() =>
      'VideoOutputPlan(layer: $layer, textureVo: $textureVo, hwdec: $hwdec, layerVo: $layerVo, fallback: $hwdecFallback, layerOptions: $layerOptions)';
}

/// How a plan's picture reaches the screen in HDR (see VideoOutputPlan.hdr).
enum HdrRoute {
  /// Not at all: HDR films are tone-mapped to SDR.
  none,

  /// media_kit's texture, switched to HDR with the window (Windows).
  texture,

  /// mpv's own swapchain in a layer, in the film's colour space
  /// (`target-colorspace-hint`; the macOS layer).
  colourSpace,

  /// mpv drawing PQ into a surface tagged as HDR, in the layer (Android
  /// phones and tablets).
  surface,

  /// The decoder hands its frames to the screen in a layer of their own,
  /// which carries the stream's colour space by itself (a television's).
  decoderLayer,
}

/// Whether a file asked to decode with [requested] has to go back to
/// [fallback]: mpv reports software decoding ([current] `no`) for a codec the
/// hardware takes, while drawing with the output the plan is for ([vo] is
/// [expectedVo]). An explicit `mediacodec` that does not take - no AImageReader
/// interop on this device, a decoder that will not open - falls to software
/// in mpv, not to the copy path, and software 4K HEVC on a phone stutters.
///
/// Only the decoder's own report is used. A wrong picture (green, black) from
/// a decoder that did open cannot be told from here: mpv has no property for
/// it, and reading frames back to check them is the very copy this avoids.
bool needsHwdecFallback({
  required String? requested,
  required String? fallback,
  required String current,
  required String codec,
  required String vo,
  required String expectedVo,
}) {
  if (requested == null || fallback == null || requested == fallback) return false;
  // While media_kit has no surface yet the output is `null`, and with it no
  // interop: the decoder opens in software and is opened again with the
  // surface. Nothing to judge until then.
  if (vo != expectedVo) return false;
  if (!hardwareDecodedCodecs.contains(codec.toLowerCase())) return false;
  // Empty: no decoder (no video track, or the output is off), nothing to judge.
  return current == 'no';
}
