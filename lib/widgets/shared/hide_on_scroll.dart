import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/focus_mark_clip.dart';

/// A bar that folds away while [controller]'s list scrolls down and comes
/// back when it scrolls up or reaches either end - the scrolling worked out
/// by [ScrollAwayController], as the phone's bottom bar is.
class HideOnScroll extends ConsumerStatefulWidget {
  final Widget? child;
  final ScrollController? controller;
  final double height;
  final Widget? Function(bool visible)? visibleBuilder;
  final Duration duration;
  final bool canHide;
  final bool forceHide;

  /// How far the list has to travel one way before the bar follows.
  final double scrollThreshold;

  const HideOnScroll({
    this.child,
    this.controller,
    this.height = kBottomNavigationBarHeight,
    this.visibleBuilder,
    this.duration = const Duration(milliseconds: 200),
    this.canHide = true,
    this.forceHide = false,
    this.scrollThreshold = 50.0,
    super.key,
  }) : assert(child != null || visibleBuilder != null);

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _HideOnScrollState();
}

class _HideOnScrollState extends ConsumerState<HideOnScroll> {
  late ScrollController scrollController = widget.controller ?? ScrollController();
  late final ScrollAwayController _bar = ScrollAwayController(threshold: widget.scrollThreshold);

  /// The list's offset at the last scroll, null until the first.
  double? _lastOffset;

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
    _bar.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant HideOnScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      scrollController.removeListener(_onScroll);
      if (oldWidget.controller == null) scrollController.dispose();
      scrollController = widget.controller ?? ScrollController();
      scrollController.addListener(_onScroll);
      // Another list (another tab): what the last one did says nothing about
      // this one, and its offsets are not this one's.
      _bar.show();
      _lastOffset = null;
    }
    // Back where it may hide, it starts shown: the page it hid over may be
    // scrolled anywhere by now.
    if (widget.canHide && !oldWidget.canHide) {
      _bar.show();
      _lastOffset = null;
    }
  }

  void _onScroll() {
    if (!scrollController.hasClients) return;
    final position = scrollController.position;
    final offset = position.pixels;
    final last = _lastOffset ?? offset;
    if (!widget.canHide) {
      _lastOffset ??= offset;
      _bar.show();
      return;
    }
    _lastOffset = offset;
    if (offset <= position.minScrollExtent || offset >= position.maxScrollExtent) {
      _bar.show();
    } else {
      _bar.travel(offset - last);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _bar,
      builder: (context, shown, _) {
        final visible = shown || !widget.canHide;
        if (widget.visibleBuilder != null) return widget.visibleBuilder!(visible) ?? const SizedBox();
        if (widget.child == null) return const SizedBox();
        if (AdaptiveLayout.viewSizeOf(context) == ViewSize.desktop) return widget.child!;
        return _FoldAway(shown: visible && !widget.forceHide, duration: widget.duration, child: widget.child!);
      },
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
    if (notification is ScrollUpdateNotification) travel(notification.scrollDelta ?? 0);
  }

  /// The page moved [delta] pixels between its ends: down is positive. A turn
  /// starts the count again.
  void travel(double delta) {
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
      child: child,
      builder: (context, shown, child) => _FoldAway(shown: shown, child: child!),
    );
  }
}

/// [child] at its own height while [shown], folded up to nothing otherwise.
class _FoldAway extends StatelessWidget {
  const _FoldAway({required this.shown, required this.child, this.duration = const Duration(milliseconds: 200)});

  final bool shown;
  final Duration duration;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Clipped: the align only shrinks the box, and the bar went on painting
    // over whatever sits under it (the safe-area strip under a player bar).
    // Along its bottom only, where it folds: the focus mark of an entry at
    // its other edges was cut off by a clip fitted to the bar.
    return FocusMarkClip(
      room: const EdgeInsets.fromLTRB(
        FocusMarkClip.focusMarkRoom,
        FocusMarkClip.focusMarkRoom,
        FocusMarkClip.focusMarkRoom,
        0,
      ),
      child: AnimatedAlign(
        alignment: const Alignment(0, -1),
        heightFactor: shown ? 1 : 0,
        duration: duration,
        // Folded away it is out of reach as well: no key or screen reader
        // lands on buttons nobody can see.
        child: ExcludeFocus(
          excluding: !shown,
          child: ExcludeSemantics(
            excluding: !shown,
            child: Wrap(children: [child]),
          ),
        ),
      ),
    );
  }
}
