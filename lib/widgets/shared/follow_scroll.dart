import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Brings [position] to [target] after the selection: a glide of [duration]
/// from standing still, or, when it was still on its way, one movement that
/// carries on and is only told where to go now.
///
/// A held button moves the selection every 50 ms. A glide started anew that
/// often gets nowhere: it starts slowly, and its first frame never moves at
/// all. On a television whose frames take longer than the button's repeats
/// that first frame was the only one each glide ever got, so the page stood
/// still while the selection ran off it.
Future<void> followScroll(
  ScrollPosition position,
  double target, {
  Duration duration = const Duration(milliseconds: 275),
  Curve curve = Curves.fastOutSlowIn,
}) {
  final to = target.clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
  final running = _following[position];
  if (running != null && running.isGoing) {
    running.target = target;
    return running.done;
  }
  final glide = _glides[position];
  final gliding = glide != null && position.isScrollingNotifier.value;
  // The button, its row and the page may each ask for the same place.
  if (gliding && (glide.target - to).abs() < 0.5) return glide.done;
  if ((position.pixels - to).abs() < 0.5 && !position.isScrollingNotifier.value) return Future.value();

  if (position.isScrollingNotifier.value && position is ScrollPositionWithSingleContext) {
    _glides[position] = null;
    final activity = _FollowActivity(position, target, position.context.vsync);
    _following[position] = activity;
    position.beginActivity(activity);
    return activity.done;
  }
  final done = position.animateTo(to, duration: duration, curve: curve);
  _glides[position] = (target: to, done: done);
  return done;
}

/// [followScroll] for every scroll view around [context], the way
/// [Scrollable.ensureVisible] does it: the innermost shows the widget, those
/// around it as much of that as they can.
Future<void> followIntoView(
  BuildContext context, {
  required double alignment,
  required Duration duration,
  required Curve curve,
}) {
  final waits = <Future<void>>[];
  final first = context.findRenderObject();
  var inner = context;
  var scrollable = Scrollable.maybeOf(inner);
  while (scrollable != null) {
    final object = inner.findRenderObject();
    final viewport = object == null ? null : RenderAbstractViewport.maybeOf(object);
    if (object != null && viewport != null) {
      final rect = first == null || identical(first, object)
          ? null
          : MatrixUtils.transformRect(first.getTransformTo(object), object.paintBounds.intersect(first.paintBounds));
      final position = scrollable.position;
      final offset = viewport.getOffsetToReveal(object, alignment, rect: rect, axis: position.axis).offset;
      waits.add(followScroll(position, offset, duration: duration, curve: curve));
    }
    inner = scrollable.context;
    scrollable = Scrollable.maybeOf(inner);
  }
  return Future.wait(waits).then((_) {});
}

final Expando<_FollowActivity> _following = Expando('following scroll');
final Expando<({double target, Future<void> done})> _glides = Expando('gliding scroll');

/// Closes a fixed share of what is left for the time each frame took, so slow
/// frames cover as much ground as quick ones.
class _FollowActivity extends ScrollActivity {
  _FollowActivity(super.delegate, this.target, TickerProvider vsync) {
    _ticker = vsync.createTicker(_tick)..start();
  }

  /// Time in which about two thirds of the distance is covered.
  static const _reach = 45.0;

  /// How long it stays after it has arrived, for the next press of a held
  /// button: a new glide each time is what this is instead of. A few frames at
  /// least, however slow they are.
  static const _linger = 200.0;

  double target;
  double _idle = 0;
  late final Ticker _ticker;
  final Completer<void> _done = Completer<void>();
  Duration? _last;
  double _velocity = 0;
  bool isGoing = true;

  Future<void> get done => _done.future;

  void _tick(Duration elapsed) {
    final last = _last;
    _last = elapsed;
    // The first tick is the ticker's zero: count it as one quick frame.
    final ms = last == null ? 16.0 : (elapsed - last).inMicroseconds / 1000;
    if (ms <= 0) return;
    final position = delegate as ScrollPosition;
    final from = position.pixels;
    // Held to the extent as it is now: a list still being laid out only
    // guesses how long it is.
    final left = target.clamp(position.minScrollExtent, position.maxScrollExtent) - from;
    final step = left.abs() < 0.5 ? left : left * (1 - math.exp(-ms / _reach));
    _velocity = step / ms * 1000;
    final overscroll = delegate.setPixels(from + step);
    if (!isGoing) return;
    if (overscroll.abs() > precisionErrorTolerance) {
      delegate.goIdle();
    } else if (step != left) {
      _idle = 0;
    } else if ((_idle += math.min(ms, 70)) > _linger) {
      _velocity = 0;
      delegate.goBallistic(0);
    }
  }

  @override
  bool get shouldIgnorePointer => true;

  @override
  bool get isScrolling => true;

  @override
  double get velocity => _velocity;

  @override
  void dispose() {
    isGoing = false;
    _ticker.dispose();
    _done.complete();
    super.dispose();
  }
}
