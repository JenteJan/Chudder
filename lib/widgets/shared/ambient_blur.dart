import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// A blurred glow of [child] behind it, taken again every [duration] and
/// faded over [fade] from the one before.
///
/// Between two fades nothing moves: a timer waits for the next capture. While
/// not [live] - the film paused, nobody looking - it takes none at all, the
/// picture under it does not change; a new [frameKey] then takes one, a
/// little after it changed, so a seek while paused still gets its glow.
class AmbientBlur extends StatefulWidget {
  final Widget child;
  final double sigmaX;
  final double sigmaY;
  final Duration duration;
  final Duration fade;
  final bool live;
  final Object? frameKey;
  final double downscaleFactor;
  final double opacity;
  final Color vignetteColor;

  final double vignetteCornerRadius;
  final double vignetteFeather;
  final double vignetteMargin;

  const AmbientBlur({
    super.key,
    required this.child,
    this.sigmaX = 64.0,
    this.sigmaY = 64.0,
    this.duration = const Duration(seconds: 4),
    this.fade = const Duration(milliseconds: 400),
    this.live = true,
    this.frameKey,
    this.downscaleFactor = 4.0,
    this.opacity = 0.50,
    this.vignetteColor = Colors.black,
    this.vignetteCornerRadius = 64.0,
    this.vignetteFeather = 128,
    this.vignetteMargin = 0,
  });

  /// How long after a new [frameKey] the capture is taken: the new frame has
  /// to reach the texture first.
  static const frameSettle = Duration(milliseconds: 300);

  /// Awaited before each capture is taken, so a test can hold one in flight;
  /// a capture in a test otherwise lands within the frame it starts in.
  @visibleForTesting
  static Future<void> Function()? debugBeforeCapture;

  @override
  State<AmbientBlur> createState() => _AmbientBlurState();
}

class _AmbientBlurState extends State<AmbientBlur> with SingleTickerProviderStateMixin {
  late final AnimationController _blendController;
  final GlobalKey _boundaryKey = GlobalKey();

  ui.Image? _oldImage;
  ui.Image? _currentImage;
  bool _isCapturing = false;

  /// A capture was asked for while one was being taken: the picture may have
  /// changed since that one started, so another follows it.
  bool _captureAgain = false;

  /// Due for the next capture.
  Timer? _next;

  static const _hiddenFilter = ColorFilter.matrix([1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]);

  @override
  void initState() {
    super.initState();
    _blendController = AnimationController(
      vsync: this,
      duration: widget.fade,
    );

    _blendController.addStatusListener((status) {
      if (status == AnimationStatus.completed) _faded();
    });

    WidgetsBinding.instance.addPostFrameCallback((_) => _captureAndBlur(isFirst: true));
  }

  @override
  void didUpdateWidget(covariant AmbientBlur oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fade != widget.fade) _blendController.duration = widget.fade;
    if (widget.live && !oldWidget.live) {
      // Back in play: the glow catches up now, and the cadence restarts.
      _captureSoon(Duration.zero);
    } else if (!widget.live && widget.frameKey != oldWidget.frameKey) {
      _captureSoon(AmbientBlur.frameSettle);
    }
  }

  @override
  void dispose() {
    _next?.cancel();
    _blendController.dispose();
    // Often one picture under both names: disposed twice, it asserted.
    if (_oldImage != _currentImage) _oldImage?.dispose();
    _currentImage?.dispose();
    super.dispose();
  }

  void _captureSoon(Duration after) {
    _next?.cancel();
    _next = Timer(after, () {
      _next = null;
      _captureAndBlur(isFirst: false);
    });
  }

  /// The new glow is in: the one under it goes, and the next capture waits
  /// for its time - or, while not live, for a reason.
  void _faded() {
    if (!mounted) return;
    final old = _oldImage;
    if (old != null && old != _currentImage) {
      setState(() => _oldImage = _currentImage);
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    if (!widget.live) return;
    final wait = widget.duration - widget.fade;
    _captureSoon(wait.isNegative ? Duration.zero : wait);
  }

  Future<void> _captureAndBlur({required bool isFirst}) async {
    if (!mounted) return;
    if (_isCapturing) {
      _captureAgain = true;
      return;
    }
    _isCapturing = true;

    ui.Image? unblurredImage;
    ui.Image? blurredImage;

    try {
      final gate = AmbientBlur.debugBeforeCapture;
      if (gate != null) await gate();
      final boundary = _boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null || !boundary.hasSize) {
        if (widget.live) _captureSoon(widget.duration);
        return;
      }

      final pixelRatio = MediaQuery.devicePixelRatioOf(context);
      final renderScale = pixelRatio / widget.downscaleFactor;

      unblurredImage = await boundary.toImage(pixelRatio: renderScale);

      final scaledSigmaX = (widget.sigmaX * pixelRatio) / widget.downscaleFactor;
      final scaledSigmaY = (widget.sigmaY * pixelRatio) / widget.downscaleFactor;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: scaledSigmaX,
          sigmaY: scaledSigmaY,
          tileMode: ui.TileMode.clamp,
        );

      canvas.drawImage(unblurredImage, Offset.zero, paint);
      final picture = recorder.endRecording();

      blurredImage = await picture.toImage(
        unblurredImage.width,
        unblurredImage.height,
      );
      picture.dispose();

      if (!mounted) {
        blurredImage.dispose();
        return;
      }

      setState(() {
        final oldToDispose = _oldImage;

        if (isFirst) {
          _oldImage = blurredImage;
          _currentImage = blurredImage;
        } else {
          _oldImage = _currentImage;
          _currentImage = blurredImage;
        }

        if (oldToDispose != null && oldToDispose != _oldImage && oldToDispose != _currentImage) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            oldToDispose.dispose();
          });
        }
      });

      _blendController.forward(from: 0.0);
    } catch (e) {
      debugPrint("AmbientBlur capture error: $e");
      blurredImage?.dispose();
      if (mounted && widget.live && !_blendController.isAnimating) {
        _captureSoon(widget.duration);
      }
    } finally {
      unblurredImage?.dispose();
      if (mounted) {
        _isCapturing = false;
        if (_captureAgain) {
          _captureAgain = false;
          _captureAndBlur(isFirst: false);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isReady = _currentImage != null;

    return Stack(
      alignment: Alignment.center,
      children: [
        ColorFiltered(
          colorFilter: _hiddenFilter,
          child: RepaintBoundary(key: _boundaryKey, child: widget.child),
        ),
        if (isReady)
          Positioned.fill(
            child: Opacity(
              opacity: widget.opacity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_oldImage != null)
                    RawImage(
                      image: _oldImage,
                      fit: BoxFit.fill,
                    ),
                  if (_currentImage != null && _oldImage != _currentImage)
                    FadeTransition(
                      opacity: _blendController,
                      child: RawImage(
                        image: _currentImage,
                        fit: BoxFit.fill,
                      ),
                    ),
                  if (widget.vignetteColor.a > 0)
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          painter: _RoundedRectVignettePainter(
                            color: widget.vignetteColor.withAlpha(125),
                            cornerRadius: widget.vignetteCornerRadius,
                            feather: widget.vignetteFeather,
                            margin: widget.vignetteMargin,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _RoundedRectVignettePainter extends CustomPainter {
  final Color color;
  final double cornerRadius;
  final double feather;
  final double margin;

  _RoundedRectVignettePainter({
    required this.color,
    required this.cornerRadius,
    required this.feather,
    required this.margin,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();

    canvas.clipRect(Rect.fromLTWH(0, 0, size.width, size.height));

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    if (feather > 0) {
      paint.maskFilter = MaskFilter.blur(BlurStyle.normal, feather);
    }

    final insetRect = Rect.fromLTWH(
      margin + feather,
      margin + feather,
      size.width - 2 * (margin + feather),
      size.height - 2 * (margin + feather),
    );

    if (insetRect.width > 0 && insetRect.height > 0) {
      final safeRRect = RRect.fromRectAndRadius(
        insetRect,
        Radius.circular(cornerRadius),
      );

      final outerRect = Rect.fromLTWH(0, 0, size.width, size.height).inflate(feather * 3);
      final outerRRect = RRect.fromRectAndRadius(outerRect, Radius.zero);

      canvas.drawDRRect(outerRRect, safeRRect, paint);
    } else {
      canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RoundedRectVignettePainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.cornerRadius != cornerRadius ||
        oldDelegate.feather != feather ||
        oldDelegate.margin != margin;
  }
}
