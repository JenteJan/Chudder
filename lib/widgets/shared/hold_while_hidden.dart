import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';

/// Keeps a page that is out of sight still while the window changes.
///
/// A tab behind the one in front, and a page with another opaque page over
/// it, are kept so that going back finds them as they were - but kept, they
/// heard every step of a window being resized: everything in them that reads
/// the window's size built again, and a tab behind the others was laid out
/// again at each new size, all for nothing on screen.
///
/// While [hidden], [child] goes on seeing the window as it was when it went
/// out of sight, is laid out at the size it had then, and its animations stand
/// still. Once it is shown again it catches up in one go: one build and one
/// layout at the window's size then. Its state - scroll positions, text,
/// focus to come back to - is untouched throughout.
class HoldWhileHidden extends StatefulWidget {
  const HoldWhileHidden({required this.hidden, required this.child, super.key});

  /// Whether [child] is out of sight.
  final bool hidden;

  final Widget child;

  /// For a page on a navigator's stack: hidden while it is offstage, under an
  /// opaque page - which is when its navigator has stopped its animations.
  static Widget route(BuildContext context, Widget child) => HoldWhileHidden(
    hidden: !TickerMode.valuesOf(context).enabled,
    child: child,
  );

  @override
  State<HoldWhileHidden> createState() => _HoldWhileHiddenState();
}

class _HoldWhileHiddenState extends State<HoldWhileHidden> {
  /// The window as the child last saw it while in sight, and the app's
  /// layout for it - which changes with the window's size too, from one
  /// breakpoint to the next.
  MediaQueryData? _seen;
  AdaptiveLayoutModel? _seenLayout;

  /// What was built for the hidden child, handed back unchanged while it
  /// stays hidden: the same widget is not built again, so this one widget is
  /// all that builds on a step of the resize.
  Widget? _built;

  // Only coming into or going out of sight lets the child be built again. A
  // new child handed down while hidden waits until it is shown: whatever is
  // above a hidden page builds its child anew whenever it builds itself - a
  // tab stack's HeroControllerScope, a route's page - and crossing the phone
  // breakpoint builds all of that at once, so every tab kept behind the one
  // in front was built again, whole, in that one frame. Shown, the newest
  // child is the one built.
  @override
  void didUpdateWidget(HoldWhileHidden oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hidden != oldWidget.hidden) _built = null;
  }

  @override
  Widget build(BuildContext context) {
    final live = MediaQuery.of(context);
    final liveLayout = AdaptiveLayout.maybeOf(context)?.data;
    if (widget.hidden && _built != null) return _built!;
    if (!widget.hidden || _seen == null) {
      _seen = live;
      _seenLayout = liveLayout;
    }
    Widget held = TickerMode(
      enabled: !widget.hidden,
      child: _LayoutHold(hold: widget.hidden, child: widget.child),
    );
    final layout = _seenLayout;
    if (layout != null) held = AdaptiveLayout(data: layout, child: held);
    held = MediaQuery(data: _seen!, child: held);
    if (widget.hidden) _built = held;
    return held;
  }
}

/// Lays its child out at the constraints it last had in sight while [hold]
/// is on, and takes whatever size it is given itself.
class _LayoutHold extends SingleChildRenderObjectWidget {
  const _LayoutHold({required this.hold, required super.child});

  final bool hold;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderLayoutHold(hold: hold);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderLayoutHold renderObject,
  ) => renderObject.hold = hold;
}

/// See [HoldWhileHidden]. A child laid out again at the constraints it was
/// last laid out at, with nothing in it changed, does no work at all.
@visibleForTesting
class RenderLayoutHold extends RenderProxyBox {
  RenderLayoutHold({required bool hold}) : _hold = hold;

  bool _hold;
  bool get hold => _hold;
  set hold(bool value) {
    if (value == _hold) return;
    _hold = value;
    markNeedsLayout();
  }

  /// The constraints the child was last laid out at while in sight.
  BoxConstraints? _childConstraints;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    if (!_hold || _childConstraints == null) _childConstraints = constraints;
    child.layout(_childConstraints!, parentUsesSize: true);
    size = constraints.constrain(child.size);
  }
}
