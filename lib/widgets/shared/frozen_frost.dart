import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// A frosted panel in a dialog or sheet, blurred once instead of every frame.
///
/// The page behind a dialog does not move while the dialog is open, but a
/// live backdrop blur is redone with every frame the dialog itself changes:
/// scrolling a long list in a frosted sheet cost the phone about one frame in
/// eight. So, once the dialog has started coming in (its first frame is all
/// but transparent), the screen is captured once, at half resolution, blurred
/// once, and that still picture is painted behind the panel from then on,
/// lined up with the screen under it. Until it is ready, and wherever it
/// cannot be had, the live blur stands in.
///
/// What moves behind a dialog (a banner changing slides) stays as it was
/// under the frost: the one difference.
class FrozenFrost {
  FrozenFrost._();

  static final GlobalKey _app = GlobalKey(debugLabel: 'FrozenFrost');

  /// Round the whole app, above every route: what a dialog can be captured
  /// over.
  static Widget scope({required Widget child}) => RepaintBoundary(key: _app, child: child);

  /// Whether [context] is in a dialog, a sheet or a menu - a route over a
  /// still page.
  static bool appliesTo(BuildContext context) => ModalRoute.of(context) is PopupRoute;
}

/// [child] over the blurred screen behind it: frozen once ready, the live
/// [live] blur until then.
class FrozenBackdrop extends StatefulWidget {
  const FrozenBackdrop({required this.sigma, required this.live, required this.child, super.key});

  final double sigma;

  /// The live blur, with [child] in it, for until the frozen one is ready.
  final Widget live;
  final Widget child;

  @override
  State<FrozenBackdrop> createState() => _FrozenBackdropState();
}

class _FrozenBackdropState extends State<FrozenBackdrop> {
  /// Captured at this fraction of the screen's own resolution: it is blurred
  /// anyway, and a quarter of the pixels is a quarter of the work.
  static const double _scale = 0.5;

  ui.Image? _frozen;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _capture());
  }

  Future<void> _capture() async {
    final boundary = FrozenFrost._app.currentContext?.findRenderObject();
    if (_disposed || boundary is! RenderRepaintBoundary || !boundary.hasSize) return;
    final ratio = View.of(context).devicePixelRatio * _scale;
    try {
      final screen = await boundary.toImage(pixelRatio: ratio);
      final recorder = ui.PictureRecorder();
      final sigma = widget.sigma * ratio;
      Canvas(recorder).drawImage(
        screen,
        Offset.zero,
        Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
      );
      final picture = recorder.endRecording();
      final blurred = await picture.toImage(screen.width, screen.height);
      picture.dispose();
      screen.dispose();
      if (_disposed) {
        blurred.dispose();
        return;
      }
      setState(() => _frozen = blurred);
    } catch (_) {
      // The live blur stays.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _frozen?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frozen = _frozen;
    final boundary = FrozenFrost._app.currentContext?.findRenderObject();
    if (frozen == null || boundary is! RenderBox) return widget.live;
    final route = ModalRoute.of(context);
    return _FrozenLayer(
      image: frozen,
      screen: boundary,
      // The dimming the route lays over the page: in the live blur it is
      // under the frost; the capture was taken before it had come in.
      barrier: route?.barrierColor,
      animation: route?.animation,
      child: widget.child,
    );
  }
}

/// Paints the frozen screen behind [child], lined up with the screen under
/// it: through the inverse of its own transform to the screen, worked out
/// at every paint, so the picture stays put while the dialog moves or
/// scales in. The route's animation repaints it for as long as it runs.
class _FrozenLayer extends SingleChildRenderObjectWidget {
  const _FrozenLayer({required this.image, required this.screen, this.barrier, this.animation, super.child});

  final ui.Image image;
  final RenderBox screen;
  final Color? barrier;
  final Animation<double>? animation;

  @override
  _RenderFrozen createRenderObject(BuildContext context) =>
      _RenderFrozen(image: image, screen: screen, barrier: barrier, animation: animation);

  @override
  void updateRenderObject(BuildContext context, _RenderFrozen renderObject) {
    renderObject
      ..image = image
      ..screen = screen
      ..barrier = barrier
      ..animation = animation;
  }
}

class _RenderFrozen extends RenderProxyBox {
  _RenderFrozen({required ui.Image image, required this.screen, this.barrier, Animation<double>? animation})
    : _image = image,
      _animation = animation;

  ui.Image _image;
  set image(ui.Image value) {
    if (identical(value, _image)) return;
    _image = value;
    markNeedsPaint();
  }

  RenderBox screen;
  Color? barrier;

  Animation<double>? _animation;
  set animation(Animation<double>? value) {
    if (value == _animation) return;
    if (attached) _animation?.removeListener(markNeedsPaint);
    _animation = value;
    if (attached) _animation?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _animation?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (screen.attached && hasSize) {
      final inverse = Matrix4.tryInvert(getTransformTo(screen));
      if (inverse != null) {
        final canvas = context.canvas;
        canvas.save();
        canvas.translate(offset.dx, offset.dy);
        canvas.clipRect(Offset.zero & size);
        canvas.transform(inverse.storage);
        canvas.drawImageRect(
          _image,
          Offset.zero & Size(_image.width.toDouble(), _image.height.toDouble()),
          Offset.zero & screen.size,
          Paint()..filterQuality = FilterQuality.low,
        );
        canvas.restore();
        final barrier = this.barrier;
        if (barrier != null && barrier.a > 0) {
          final t = _animation?.value ?? 1;
          canvas.drawRect(offset & size, Paint()..color = barrier.withValues(alpha: barrier.a * t));
        }
      }
    }
    super.paint(context, offset);
  }
}
