import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How dark the dim behind whatever modal is open stands right now, 0 to 1:
/// the barriers of the dialogs, sheets and menus on every navigator, each as
/// far as its own fade has come, stacked as their barriers stack.
///
/// For the chrome drawn above the pages - the window's title bar, the side
/// bar, the mini player - which no route's barrier reaches. It was left out
/// of the dim, and a dialog read as a dark box with a bright frame round it.
/// See [ModalDimmed].
class ModalDim extends ValueNotifier<double> {
  ModalDim() : super(0);

  /// For a modal that dims the pages but not a film playing on in its
  /// minimized window: a loading card is about the page, not the film, and a
  /// floating player going dark under it read as the film being stopped.
  static const RouteSettings sparesPlayer = RouteSettings(name: 'modal-dim:spares-player');

  /// How dark the dim stands over the minimized player: [value], less the
  /// modals that spare it.
  double get forPlayer => _forPlayer;
  double _forPlayer = 0;

  final Map<ModalRoute<dynamic>, _Tracked> _routes = {};

  void _track(Route<dynamic> route) {
    if (route is! ModalRoute || route.opaque || _routes.containsKey(route)) return;
    final color = route.barrierColor;
    final animation = route.animation;
    if (color == null || color.a == 0 || animation == null) return;
    late final _Tracked tracked;
    void onStatus(AnimationStatus status) {
      if (status == AnimationStatus.dismissed) _untrack(route);
    }

    tracked = _Tracked(color.a, route.barrierCurve, animation, onStatus,
        sparesPlayer: route.settings.name == sparesPlayer.name);
    animation.addListener(_update);
    animation.addStatusListener(onStatus);
    _routes[route] = tracked;
    _update();
  }

  void _untrack(Route<dynamic> route) {
    final tracked = _routes.remove(route);
    if (tracked == null) return;
    tracked.animation.removeListener(_update);
    tracked.animation.removeStatusListener(tracked.onStatus);
    _update();
  }

  void _update() {
    // Barriers over barriers: each lets through what the one under it did,
    // less its own share.
    var through = 1.0;
    var throughToPlayer = 1.0;
    for (final tracked in _routes.values) {
      final share = 1 - tracked.alpha * tracked.curve.transform(tracked.animation.value.clamp(0.0, 1.0));
      through *= share;
      if (!tracked.sparesPlayer) throughToPlayer *= share;
    }
    final forPlayer = 1 - throughToPlayer;
    final playerChanged = forPlayer != _forPlayer;
    _forPlayer = forPlayer;
    if (value != 1 - through) {
      value = 1 - through;
    } else if (playerChanged) {
      notifyListeners();
    }
  }

  /// One per navigator, all feeding this.
  NavigatorObserver observer() => _ModalDimObserver(this);

  @override
  void dispose() {
    for (final route in _routes.keys.toList()) {
      _untrack(route);
    }
    super.dispose();
  }
}

final modalDimProvider = Provider<ModalDim>((ref) {
  final dim = ModalDim();
  ref.onDispose(dim.dispose);
  return dim;
});

class _Tracked {
  _Tracked(this.alpha, this.curve, this.animation, this.onStatus, {required this.sparesPlayer});

  final double alpha;
  final bool sparesPlayer;
  final Curve curve;
  final Animation<double> animation;
  final AnimationStatusListener onStatus;
}

class _ModalDimObserver extends NavigatorObserver {
  _ModalDimObserver(this.dim);

  final ModalDim dim;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => dim._track(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) dim._untrack(oldRoute);
    if (newRoute != null) dim._track(newRoute);
  }

  // Popped, the barrier fades out with the route's animation and is let go
  // when that ends. Removed, there is no fade.
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => dim._untrack(route);
}

/// [child] - chrome above the pages - darkened as much as the modals' dim
/// stands (see [ModalDim]), as if it were under their barrier. Only the
/// look: it keeps taking presses, so the window's buttons still work over
/// a dialog. Nothing is drawn while no modal dims.
class ModalDimmed extends ConsumerWidget {
  const ModalDimmed({required this.child, this.player = false, super.key});

  final Widget child;

  /// The minimized player: left as it is by the modals that spare it (see
  /// [ModalDim.sparesPlayer]).
  final bool player;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dim = ref.watch(modalDimProvider);
    return ListenableBuilder(
      listenable: dim,
      builder: (context, child) => _Dim(amount: player ? dim.forPlayer : dim.value, child: child),
      child: child,
    );
  }
}

class _Dim extends SingleChildRenderObjectWidget {
  const _Dim({required this.amount, super.child});

  final double amount;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderDim(amount);

  @override
  void updateRenderObject(BuildContext context, _RenderDim renderObject) => renderObject.amount = amount;
}

/// Darkens what its child paints and nothing around it - black laid over
/// the child's own pixels only - so chrome over the dimmed page ends up as
/// dark as the page would be under the barrier. No layer at all at 0.
class _RenderDim extends RenderProxyBox {
  _RenderDim(this._amount);

  double _amount;
  set amount(double value) {
    if (value == _amount) return;
    if ((value > 0) != (_amount > 0)) markNeedsCompositingBitsUpdate();
    _amount = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null && _amount > 0;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    if (_amount <= 0) {
      layer = null;
      context.paintChild(child!, offset);
      return;
    }
    layer = context.pushColorFilter(
      offset,
      ColorFilter.mode(Colors.black.withValues(alpha: _amount), BlendMode.srcATop),
      (context, offset) => context.paintChild(child!, offset),
      oldLayer: layer as ColorFilterLayer?,
    );
  }
}
