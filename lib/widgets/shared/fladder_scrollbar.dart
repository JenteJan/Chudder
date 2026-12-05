import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// The draggable scroll thumb for touch and remote layouts, where the platform
/// draws none of its own: a slim pill at the right edge that widens and takes
/// the accent colour while it is held.
///
/// Built on [RawScrollbar], which paints the thumb straight from the scroll
/// position. Scrolling repaints the thumb only; nothing here rebuilds while a
/// long library grid moves. The bar takes no focus, so a remote's arrows keep
/// walking the posters.
class FladderScrollbar extends StatelessWidget {
  final ScrollController controller;
  final Widget child;
  final bool visible;
  const FladderScrollbar({
    required this.controller,
    required this.child,
    this.visible = true,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) return child;
    final colors = Theme.of(context).colorScheme;
    return _DragAwareScrollbar(
      controller: controller,
      idleColor: colors.secondaryContainer.withValues(alpha: 0.75),
      dragColor: colors.secondary,
      // The one bar. A desktop's scroll behaviour draws Material's own on
      // every vertical scroll view as well, and on a desktop window driven by
      // a pad or a finger - where this one is shown - the two sat side by side
      // at the right edge.
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: child,
      ),
    );
  }
}

class _DragAwareScrollbar extends RawScrollbar {
  final Color idleColor;
  final Color dragColor;

  const _DragAwareScrollbar({
    required super.child,
    required ScrollController super.controller,
    required this.idleColor,
    required this.dragColor,
  }) : super(
         interactive: true,
         thickness: _idleThickness,
         radius: const Radius.circular(5),
         timeToFade: const Duration(milliseconds: 1000),
         fadeDuration: const Duration(milliseconds: 200),
       );

  static const double _idleThickness = 8;
  static const double _dragThickness = 24;

  @override
  RawScrollbarState<_DragAwareScrollbar> createState() => _DragAwareScrollbarState();
}

class _DragAwareScrollbarState extends RawScrollbarState<_DragAwareScrollbar> {
  // Eases the thumb between its slim and its held look. Its ticks only set the
  // painter's thickness and colour, which repaint without a build.
  late final AnimationController _held = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  )..addListener(updateScrollbarPainter);

  @override
  void updateScrollbarPainter() {
    super.updateScrollbarPainter();
    final t = Curves.easeInOut.transform(_held.value);
    scrollbarPainter
      ..thickness = lerpDouble(_DragAwareScrollbar._idleThickness, _DragAwareScrollbar._dragThickness, t)!
      ..color = Color.lerp(widget.idleColor, widget.dragColor, t)!;
  }

  @override
  void handleThumbPressStart(Offset localPosition) {
    super.handleThumbPressStart(localPosition);
    _held.forward();
  }

  @override
  void handleThumbPressEnd(Offset localPosition, Velocity velocity) {
    super.handleThumbPressEnd(localPosition, velocity);
    _held.reverse();
  }

  @override
  void dispose() {
    _held.dispose();
    super.dispose();
  }
}
