import 'package:flutter/widgets.dart';

/// [child] faded in and out with [visible], and out of the tree once it has
/// faded out.
///
/// An [AnimatedOpacity] at zero still builds, lays out and keeps alive what is
/// under it: the player's controls went on rebuilding their progress bar on
/// every position tick for the whole of a film nobody was looking at, and the
/// next-up card counted its hidden button down a few times a second. Here the
/// fade runs as before, and when it ends hidden the child is dropped - its
/// tickers, listeners, images and focus nodes with it - and built afresh the
/// next time it is shown.
class FadeAndDrop extends StatefulWidget {
  const FadeAndDrop({
    required this.visible,
    required this.duration,
    this.fadeInDuration,
    this.child,
    this.builder,
    this.curve = Curves.linear,
    this.opacity = 1,
    this.onDropping,
    super.key,
  }) : assert((child == null) != (builder == null), 'One of child or builder');

  final bool visible;
  final Duration duration;

  /// How long coming back takes, when it is not [duration]. Zero shows it at
  /// once: on a television during a film the screen runs at the film's 24
  /// frames a second, and a fade in took nine steps of 42 ms - the first ones
  /// all but transparent - so a press seemed to bring nothing for a quarter of
  /// a second.
  final Duration? fadeInDuration;
  final Curve curve;

  /// How opaque it is when shown.
  final double opacity;
  final Widget? child;

  /// In place of [child], for a child that costs something to make: called
  /// only while it is in the tree.
  final WidgetBuilder? builder;

  /// Called just before the faded-out child leaves the tree, while it is
  /// still laid out: the last chance to read anything off it (where focus
  /// was in it, say).
  final VoidCallback? onDropping;

  @override
  State<FadeAndDrop> createState() => _FadeAndDropState();
}

class _FadeAndDropState extends State<FadeAndDrop> {
  late bool _built = widget.visible;

  @override
  void didUpdateWidget(FadeAndDrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) _built = true;
  }

  void _onEnd() {
    if (!mounted || widget.visible || !_built) return;
    widget.onDropping?.call();
    setState(() => _built = false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: widget.visible ? widget.opacity : 0,
      duration: widget.visible ? widget.fadeInDuration ?? widget.duration : widget.duration,
      curve: widget.curve,
      onEnd: _onEnd,
      child: _built ? widget.child ?? widget.builder!(context) : const SizedBox.shrink(),
    );
  }
}
