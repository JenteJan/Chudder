import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

class MediaQueryScaler extends StatelessWidget {
  final Widget child;
  final bool enable;
  final double scale;

  const MediaQueryScaler({
    required this.child,
    required this.enable,
    this.scale = 1.3,
    super.key,
  });

  /// What the scaled app around [context] is laid out on, or null where
  /// nothing is scaled. A rectangle within it is in the units of the app's
  /// own [MediaQuery]; one on the screen is not.
  static RenderBox? canvasOf(BuildContext context) => context.findAncestorRenderObjectOfType<_RenderScaledCanvas>();

  @override
  Widget build(BuildContext context) {
    if (!enable) return child;
    final mediaQuery = MediaQuery.of(context);
    final screenSize = MediaQuery.sizeOf(context) * scale;

    final scaledMedia = mediaQuery.copyWith(
      size: screenSize,
      padding: mediaQuery.padding * scale,
      viewInsets: mediaQuery.viewInsets * scale,
      viewPadding: mediaQuery.viewPadding * scale,
      devicePixelRatio: mediaQuery.devicePixelRatio * scale,
    );

    return FittedBox(
      alignment: Alignment.center,
      child: SizedBox(
        width: screenSize.width,
        height: screenSize.height,
        child: _ScaledCanvas(
          child: MediaQuery(
            data: scaledMedia,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _ScaledCanvas extends SingleChildRenderObjectWidget {
  const _ScaledCanvas({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderScaledCanvas();
}

class _RenderScaledCanvas extends RenderProxyBox {}
