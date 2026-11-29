import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

class HideOnScroll extends ConsumerStatefulWidget {
  final Widget? child;
  final ScrollController? controller;
  final double height;
  final Widget? Function(bool visible)? visibleBuilder;
  final Duration duration;
  final bool canHide;
  final bool forceHide;

  // NEW: The distance in pixels the user must scroll before the state changes
  final double scrollThreshold;

  const HideOnScroll({
    this.child,
    this.controller,
    this.height = kBottomNavigationBarHeight,
    this.visibleBuilder,
    this.duration = const Duration(milliseconds: 200),
    this.canHide = true,
    this.forceHide = false,
    this.scrollThreshold = 50.0, // Defaults to 50 pixels of travel
    super.key,
  }) : assert(child != null || visibleBuilder != null);

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _HideOnScrollState();
}

class _HideOnScrollState extends ConsumerState<HideOnScroll> {
  late ScrollController scrollController = widget.controller ?? ScrollController();
  bool isVisible = true;

  double _lastOffset = 0.0;
  double _accumulatedDelta = 0.0;
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    scrollController.removeListener(_onScroll);
    if (widget.controller == null) {
      scrollController.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant HideOnScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      scrollController.removeListener(_onScroll);
      scrollController = widget.controller ?? ScrollController();
      scrollController.addListener(_onScroll);
      // Another list (another tab): what the last one did says nothing about
      // this one, and its offsets are not this one's.
      isVisible = true;
      _isInitialized = false;
      _accumulatedDelta = 0;
    }
    // Back where it may hide, it starts shown: the page it hid over may be
    // scrolled anywhere by now.
    if (widget.canHide && !oldWidget.canHide) {
      isVisible = true;
      _isInitialized = false;
      _accumulatedDelta = 0;
    }
  }

  void _onScroll() {
    if (!scrollController.hasClients) return;

    if (!_isInitialized) {
      _lastOffset = scrollController.position.pixels;
      _isInitialized = true;
    }

    if (!widget.canHide) {
      if (!isVisible) {
        setState(() => isVisible = true);
      }
      return;
    }

    final position = scrollController.position;
    final currentOffset = position.pixels;
    final delta = currentOffset - _lastOffset;
    _lastOffset = currentOffset;

    if ((delta > 0 && _accumulatedDelta < 0) || (delta < 0 && _accumulatedDelta > 0)) {
      _accumulatedDelta = 0;
    }

    _accumulatedDelta += delta;

    bool newVisible = isVisible;

    if (position.atEdge && position.pixels >= position.maxScrollExtent) {
      // Always show when scrolled to absolute bottom
      newVisible = true;
    } else if (position.atEdge && position.pixels <= position.minScrollExtent) {
      // Always show when at absolute top
      newVisible = true;
    } else {
      if (_accumulatedDelta > widget.scrollThreshold) {
        newVisible = false;
      } else if (_accumulatedDelta < -widget.scrollThreshold) {
        newVisible = true;
      }
    }

    if (newVisible != isVisible) {
      setState(() => isVisible = newVisible);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.visibleBuilder != null) {
      return widget.visibleBuilder!(isVisible || !widget.canHide) ?? const SizedBox();
    }

    if (widget.child == null) return const SizedBox();

    if (AdaptiveLayout.viewSizeOf(context) == ViewSize.desktop) {
      return widget.child!;
    }

    return AnimatedAlign(
      alignment: const Alignment(0, -1),
      heightFactor: widget.forceHide
          ? 0
          : !isVisible && widget.canHide
              ? 0.0
              : 1.0,
      duration: widget.duration,
      child: Wrap(
        children: [widget.child!],
      ),
    );
  }
}

/// Whether a bar that scrolls away is up, driven by the scrolling of the page
/// under it - whichever page that is: hand it the page's scroll notifications
/// ([handle]). Down hides the bar, up brings it back, and so does reaching
/// either end; [show] brings it back for a page that has just come.
class ScrollAwayController extends ValueNotifier<bool> {
  ScrollAwayController({this.threshold = 50}) : super(true);

  /// How far the page has to travel one way before the bar follows.
  final double threshold;

  double _travel = 0;

  void show() {
    _travel = 0;
    value = true;
  }

  /// Takes a scroll notification from the page. Only the page's own scrolling
  /// counts - a list at least [minViewport] tall going up and down - not a
  /// row scrolling sideways, nor a small list inside the page. Not by depth:
  /// a page's list can sit inside a page view of tabs.
  void handle(ScrollNotification notification, {double minViewport = 0}) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical || metrics.viewportDimension < minViewport) return;
    if (metrics.pixels <= metrics.minScrollExtent || metrics.pixels >= metrics.maxScrollExtent) {
      show();
      return;
    }
    if (notification is! ScrollUpdateNotification) return;
    final delta = notification.scrollDelta ?? 0;
    if (delta == 0) return;
    if ((delta > 0) != (_travel > 0)) _travel = 0;
    _travel += delta;
    if (_travel > threshold) {
      value = false;
    } else if (_travel < -threshold) {
      value = true;
    }
  }
}

/// [child] folded away while [controller] says the bar is down.
class ScrollAwayBar extends StatelessWidget {
  const ScrollAwayBar({required this.controller, required this.child, super.key});

  final ScrollAwayController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: controller,
      child: Wrap(children: [child]),
      // Clipped: the align only shrinks the box, and the bar went on painting
      // over whatever sits under it (the safe-area strip under a player bar).
      builder: (context, shown, child) => ClipRect(
        child: AnimatedAlign(
          alignment: const Alignment(0, -1),
          heightFactor: shown ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          // Folded away it is out of reach as well: no key or screen reader
          // lands on buttons nobody can see.
          child: ExcludeFocus(
            excluding: !shown,
            child: ExcludeSemantics(excluding: !shown, child: child!),
          ),
        ),
      ),
    );
  }
}
