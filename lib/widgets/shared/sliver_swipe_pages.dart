import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Pages of slivers side by side, swiped between with a finger, inside the
/// page's own vertical scroll.
///
/// What a [PageView] is for boxes, for a part of a [CustomScrollView]: each
/// page is a sliver of the scroll it sits in - a list builds only the rows
/// near the screen, and the header above scrolls away as it always did -
/// rather than a box with a scroll of its own fighting the page's. A sideways
/// drag moves the pages, an upright one scrolls; which one a finger meant is
/// settled the way a list of rows that scroll sideways settles it.
///
/// Only the page in front is built, and its neighbour while one is being
/// swiped into view. The pages share the scroll: a page swiped in shows at the
/// height the one before it was scrolled to.
class SliverSwipePages extends StatefulWidget {
  const SliverSwipePages({
    required this.count,
    required this.index,
    required this.onChanged,
    required this.pageBuilder,
    super.key,
  });

  final int count;

  /// The page in front. Changed from outside - a picker beside the pages -
  /// the pages slide to it.
  final int index;

  /// A swipe settling on another page, told as the finger lets go, so
  /// whatever names the page changes as the page comes in.
  final ValueChanged<int> onChanged;

  /// The sliver of page [index].
  final Widget Function(BuildContext context, int index) pageBuilder;

  @override
  State<SliverSwipePages> createState() => _SliverSwipePagesState();
}

class _SliverSwipePagesState extends State<SliverSwipePages>
    with SingleTickerProviderStateMixin {
  /// Where the pages stand, in pages: 1.5 is halfway from the second to the
  /// third.
  late final AnimationController _position;

  /// The page last told about or asked for, so a parent passing it back does
  /// not start the slide again.
  late int _settled;

  /// The pages built: the one in front, and the one coming into view.
  late List<int> _built;

  late final HorizontalDragGestureRecognizer _drag =
      HorizontalDragGestureRecognizer(debugOwner: this)
        ..onStart = _dragStart
        ..onUpdate = _dragUpdate
        ..onEnd = _dragEnd
        ..onCancel = _dragCancel;

  double _width = 1;

  @override
  void initState() {
    super.initState();
    _settled = widget.index;
    _position = AnimationController.unbounded(
      vsync: this,
      value: widget.index.toDouble(),
    )..addListener(_moved);
    _built = _pagesAt(_position.value);
  }

  List<int> _pagesAt(double position) {
    final last = widget.count - 1;
    final low = position.floor().clamp(0, last);
    final high = position.ceil().clamp(0, last);
    return low == high ? [low] : [low, high];
  }

  void _moved() {
    final pages = _pagesAt(_position.value);
    if (pages.length != _built.length ||
        pages.indexed.any((entry) => _built[entry.$1] != entry.$2)) {
      setState(() => _built = pages);
    }
  }

  @override
  void didUpdateWidget(SliverSwipePages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.count != oldWidget.count) {
      _built = _pagesAt(_position.value);
    }
    if (widget.index != _settled) {
      _settled = widget.index;
      _slideTo(
        widget.index,
        (position) => position.animateTo(
          widget.index.toDouble(),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  /// Runs [slide] and lands exactly on [page] once it has finished; one
  /// stopped by a finger stays where the finger has it.
  void _slideTo(
    int page,
    TickerFuture Function(AnimationController position) slide,
  ) {
    slide(_position).then((_) {
      if (mounted) _position.value = page.toDouble();
    });
  }

  /// Which way a finger moving right moves the pages.
  double get _sign => Directionality.of(context) == TextDirection.rtl ? 1 : -1;

  void _dragStart(DragStartDetails details) => _position.stop();

  void _dragUpdate(DragUpdateDetails details) {
    var delta = _sign * (details.primaryDelta ?? 0) / _width;
    final next = _position.value + delta;
    // Past the first or last page it gives, but only a little.
    if (next < 0 || next > widget.count - 1) delta *= 0.3;
    _position.value += delta;
  }

  void _dragEnd(DragEndDetails details) {
    final velocity = _sign * (details.primaryVelocity ?? 0) / _width;
    final position = _position.value;
    final target = switch (velocity) {
      > 0.4 => position.floor() + 1,
      < -0.4 => position.ceil() - 1,
      _ => position.round(),
    }.clamp(0, widget.count - 1);
    _settleOn(target, velocity);
  }

  void _dragCancel() =>
      _settleOn(_position.value.round().clamp(0, widget.count - 1), 0);

  void _settleOn(int target, double velocity) {
    // A spring stops within a hair of the page, not on it; on it, only the one
    // page is left built.
    _slideTo(
      target,
      (position) => position.animateWith(
        SpringSimulation(
          SpringDescription.withDampingRatio(
            mass: 1,
            stiffness: 300,
            ratio: 1.1,
          ),
          _position.value,
          target.toDouble(),
          velocity,
        )..tolerance = const Tolerance(distance: 0.001, velocity: 0.01),
      ),
    );
    if (target != _settled) {
      _settled = target;
      widget.onChanged(target);
    }
  }

  @override
  void dispose() {
    _drag.dispose();
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SliverPages(
      position: _position,
      pages: _built,
      onPointerDown: (event) {
        if (widget.count > 1) _drag.addPointer(event);
      },
      onWidth: (width) => _width = width <= 0 ? 1 : width,
      children: [
        for (final page in _built)
          KeyedSubtree(
            key: ValueKey(page),
            child: widget.pageBuilder(context, page),
          ),
      ],
    );
  }
}

class _SliverPages extends MultiChildRenderObjectWidget {
  const _SliverPages({
    required this.position,
    required this.pages,
    required this.onPointerDown,
    required this.onWidth,
    required super.children,
  });

  final Animation<double> position;
  final List<int> pages;
  final ValueChanged<PointerDownEvent> onPointerDown;
  final ValueChanged<double> onWidth;

  @override
  RenderSliverSwipePages createRenderObject(BuildContext context) =>
      RenderSliverSwipePages(
        position: position,
        pages: pages,
        onPointerDown: onPointerDown,
        onWidth: onWidth,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderSliverSwipePages renderObject,
  ) {
    renderObject
      ..position = position
      ..pages = pages
      ..onPointerDown = onPointerDown
      ..onWidth = onWidth;
  }
}

/// Lays every page out as if it were the only one, takes the tallest for its
/// own size, and draws each a page's width to the side of the one before by
/// how far the pages have been swiped.
class RenderSliverSwipePages extends RenderSliver
    with
        ContainerRenderObjectMixin<
          RenderSliver,
          SliverPhysicalContainerParentData
        > {
  RenderSliverSwipePages({
    required Animation<double> position,
    required List<int> pages,
    required this.onPointerDown,
    required this.onWidth,
  }) : _position = position,
       _pages = pages;

  Animation<double> _position;
  set position(Animation<double> value) {
    if (identical(value, _position)) return;
    if (attached) _position.removeListener(_moved);
    _position = value;
    if (attached) _position.addListener(_moved);
    _moved();
  }

  /// Which page each child is, in order.
  List<int> _pages;
  set pages(List<int> value) {
    _pages = value;
    _moved();
  }

  ValueChanged<PointerDownEvent> onPointerDown;
  ValueChanged<double> onWidth;

  void _moved() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position.addListener(_moved);
  }

  @override
  void detach() {
    _position.removeListener(_moved);
    super.detach();
  }

  @override
  void setupParentData(RenderObject child) {
    if (child.parentData is! SliverPhysicalContainerParentData) {
      child.parentData = SliverPhysicalContainerParentData();
    }
  }

  int _pageOf(RenderSliver child) {
    var index = 0;
    var current = firstChild;
    while (current != null && current != child) {
      index++;
      current = childAfter(current);
    }
    return index < _pages.length ? _pages[index] : 0;
  }

  /// How far across [child] is drawn from where a lone page would be.
  double _across(RenderSliver child) {
    final shift =
        (_pageOf(child) - _position.value) * constraints.crossAxisExtent;
    return constraints.crossAxisDirection == AxisDirection.left
        ? -shift
        : shift;
  }

  bool _showing(RenderSliver child) =>
      _across(child).abs() < constraints.crossAxisExtent;

  @override
  double childMainAxisPosition(RenderSliver child) => 0;

  @override
  double childCrossAxisPosition(RenderSliver child) => _across(child);

  @override
  void performLayout() {
    onWidth(constraints.crossAxisExtent);
    var tallest = SliverGeometry.zero;
    var child = firstChild;
    while (child != null) {
      child.layout(constraints, parentUsesSize: true);
      if (child.geometry!.scrollExtent > tallest.scrollExtent ||
          identical(tallest, SliverGeometry.zero)) {
        tallest = child.geometry!;
      }
      child = childAfter(child);
    }
    geometry = tallest;
    // A shorter page ends with its own rows, inside this one's extent.
    child = firstChild;
    while (child != null) {
      final remaining = tallest.scrollExtent - constraints.scrollOffset;
      final paintExtent = child.geometry!.paintExtent;
      final correction = paintExtent > remaining
          ? paintExtent - remaining
          : 0.0;
      (child.parentData! as SliverPhysicalContainerParentData).paintOffset =
          Offset(0, -correction);
      child = childAfter(child);
    }
  }

  Offset _offsetOf(RenderSliver child) =>
      (child.parentData! as SliverPhysicalContainerParentData).paintOffset +
      Offset(_across(child), 0);

  @override
  void paint(PaintingContext context, Offset offset) {
    var child = firstChild;
    while (child != null) {
      if (child.geometry!.visible && _showing(child)) {
        context.paintChild(child, offset + _offsetOf(child));
      }
      child = childAfter(child);
    }
  }

  @override
  void applyPaintTransform(RenderSliver child, Matrix4 transform) {
    final offset = _offsetOf(child);
    transform.translateByDouble(offset.dx, offset.dy, 0, 1);
  }

  @override
  bool hitTestSelf({
    required double mainAxisPosition,
    required double crossAxisPosition,
  }) => true;

  @override
  bool hitTestChildren(
    SliverHitTestResult result, {
    required double mainAxisPosition,
    required double crossAxisPosition,
  }) {
    var child = lastChild;
    while (child != null) {
      if (_showing(child)) {
        final hit = result.addWithAxisOffset(
          mainAxisPosition: mainAxisPosition,
          crossAxisPosition: crossAxisPosition,
          paintOffset: _offsetOf(child),
          mainAxisOffset: childMainAxisPosition(child),
          crossAxisOffset: childCrossAxisPosition(child),
          hitTest: child.hitTest,
        );
        if (hit) return true;
      }
      child = childBefore(child);
    }
    return false;
  }

  @override
  void handleEvent(PointerEvent event, SliverHitTestEntry entry) {
    if (event is PointerDownEvent) onPointerDown(event);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    var child = firstChild;
    while (child != null) {
      if (_showing(child)) visitor(child);
      child = childAfter(child);
    }
  }
}
