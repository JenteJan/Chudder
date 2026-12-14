import 'dart:async';
import 'dart:developer';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:media_kit_video/media_kit_video.dart';

/// Whether media_kit lets the app choose the size of the texture mpv draws
/// the picture into (VideoController.setSize): its native controller, on
/// Windows, Linux, macOS and iOS. Android's controller refuses it - there the
/// picture goes into a surface media_kit makes at the film's size, or into
/// the layer under the app (MpvLayerOutput), which the screen sizes - and the
/// web has no mpv.
bool videoTextureSizable(TargetPlatform platform) => switch (platform) {
  TargetPlatform.windows || TargetPlatform.linux || TargetPlatform.macOS || TargetPlatform.iOS => true,
  _ => false,
};

/// The texture size for a picture of [source] pixels in a window of
/// [window] physical pixels: both dimensions cover the window, crop-to-fill
/// included. Null leaves sizing (rotation included) to media_kit: the film's
/// own size.
Size? videoTextureTarget(Size source, Size window) {
  if (source.isEmpty || window.isEmpty || !source.isFinite || !window.isFinite) return null;
  final scale = math.max(window.width / source.width, window.height / source.height);
  // Avoid reallocating for small savings. Keep subtitles legible in a mini player.
  final ratio = math.max(scale, 720 / source.shortestSide);
  if (ratio >= 0.9) return null;
  return Size((source.width * ratio).ceilToDouble(), (source.height * ratio).ceilToDouble());
}

/// Sizes [controller]'s texture to [size], or back to the film's own size
/// for null.
///
/// With [resend] the size goes out even when media_kit believes it already
/// holds: outside Windows, media_kit puts the texture back to the film's size
/// by itself whenever the film's size changes, and keeps believing the size
/// it was given before still holds - so asked for that size again, it would
/// do nothing.
Future<void> setVideoTextureSize(VideoController controller, Size? size, {bool resend = false}) async {
  if (resend && size != null) {
    // NativeVideoController's fixed size, which it compares a new size with.
    final native = await controller.platform.future as dynamic;
    native.width = null;
    native.height = null;
  }
  await controller.setSize(width: size?.width.toInt(), height: size?.height.toInt());
}

/// One per native player: the texture mpv draws into made just large enough
/// to cover the window (see [videoTextureTarget]), instead of at the film's
/// size. mpv still decodes at the film's size; only its output is smaller -
/// a 4K film in a 1440p window took 76 MiB less graphics memory on Windows.
/// A window that changes size is followed once it settles.
class VideoTextureSize with WidgetsBindingObserver {
  /// [resize] sizes the texture (see [setVideoTextureSize]). Where media_kit
  /// puts the texture back to the film's size by itself (outside Windows),
  /// [output] is the size the texture really has (VideoController.rect), and
  /// a size asked for that does not show up there is asked for again.
  VideoTextureSize(this._resize, {ValueListenable<Rect?>? output}) : _output = output {
    WidgetsBinding.instance.addObserver(this);
    _output?.addListener(_onOutput);
  }

  final Future<void> Function(Size?) _resize;
  final ValueListenable<Rect?>? _output;
  Timer? _timer;
  Size? _source;
  Size? _target;

  /// The picture's size, rotation applied; null while there is none.
  void setSource(Size? source) {
    if (source == _source) return;
    _source = source;
    _timer?.cancel();
    _apply();
  }

  @override
  void didChangeMetrics() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 300), _apply);
  }

  void _apply() {
    final window = WidgetsBinding.instance.platformDispatcher.implicitView?.physicalSize;
    final source = _source;
    if (source != null && (window == null || window.isEmpty)) return;
    final next = source == null ? null : videoTextureTarget(source, window!);
    if (_target == next) return;
    _target = next;
    _send(next);
  }

  /// The texture came out at another size than the one asked for: media_kit
  /// set it to a new film's size after (or before) this asked for its own.
  void _onOutput() {
    final target = _target;
    final output = _output?.value;
    if (target == null || output == null || output.isEmpty || output.size == target) return;
    _send(target);
  }

  void _send(Size? size) {
    unawaited(
      _resize(size).catchError((Object error) {
        if (_target == size) _target = null;
        log('Unable to resize video texture: $error');
      }),
    );
  }

  void dispose() {
    _timer?.cancel();
    _output?.removeListener(_onOutput);
    WidgetsBinding.instance.removeObserver(this);
  }
}
