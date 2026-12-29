import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'package:chudder/util/app_in_use.dart';

/// Calls [onTurn] each time [current] has been in view for [interval]: a row
/// of pictures shown one at a time that moves on by itself.
///
/// It waits while nobody is looking - another page over it, the app not in
/// use, [child] scrolled away - while the pointer is over it or a finger on
/// it, and while [held]. It never turns for somebody who asked for less
/// movement.
class TurnsByItself extends StatefulWidget {
  const TurnsByItself({
    required this.current,
    required this.onTurn,
    required this.interval,
    required this.child,
    this.held = false,
    super.key,
  });

  /// What is shown now; its time starts anew when it changes.
  final Object? current;

  /// Null with nothing to turn to.
  final VoidCallback? onTurn;
  final Duration interval;
  final bool held;
  final Widget child;

  @override
  State<TurnsByItself> createState() => _TurnsByItselfState();
}

class _TurnsByItselfState extends State<TurnsByItself> {
  Timer? _timer;
  bool _hovered = false;
  bool _touched = false;
  bool _still = false;
  ValueListenable<TickerModeData>? _tickerMode;

  @override
  void initState() {
    super.initState();
    appInUse.addListener(_restart);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    // Listened to, not depended on: only the timer cares.
    final tickerMode = TickerMode.getValuesNotifier(context);
    if (!identical(tickerMode, _tickerMode)) {
      _tickerMode?.removeListener(_restart);
      _tickerMode = tickerMode..addListener(_restart);
    }
    _restart();
  }

  @override
  void didUpdateWidget(TurnsByItself old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current ||
        old.held != widget.held ||
        old.interval != widget.interval ||
        (old.onTurn == null) != (widget.onTurn == null)) {
      _restart();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    appInUse.removeListener(_restart);
    _tickerMode?.removeListener(_restart);
    super.dispose();
  }

  void _restart() {
    _timer?.cancel();
    _timer = null;
    final runs =
        mounted &&
        widget.onTurn != null &&
        !widget.held &&
        !_hovered &&
        !_touched &&
        !_still &&
        appInUse.value &&
        (_tickerMode?.value.enabled ?? true);
    if (runs) _timer = Timer(widget.interval, _due);
  }

  void _due() {
    if (!mounted) return;
    // Out of sight a turn is a large picture decoded for nobody.
    if (_inView) {
      widget.onTurn?.call();
    }
    _restart();
  }

  bool get _inView {
    final position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    final box = context.findRenderObject();
    if (position == null || !position.hasPixels) return true;
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final viewport = RenderAbstractViewport.maybeOf(box);
    return viewport == null || position.pixels < viewport.getOffsetToReveal(box, 0).offset + box.size.height;
  }

  void _set({bool? hovered, bool? touched}) {
    _hovered = hovered ?? _hovered;
    _touched = touched ?? _touched;
    _restart();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: (_) => _set(hovered: true),
    onExit: (_) => _set(hovered: false),
    child: Listener(
      onPointerDown: (_) => _set(touched: true),
      onPointerUp: (_) => _set(touched: false),
      onPointerCancel: (_) => _set(touched: false),
      child: widget.child,
    ),
  );
}
