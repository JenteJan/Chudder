import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_sticky_header/flutter_sticky_header.dart';


/// How much of the top of a scroll view a page's floating chrome covers: the
/// buttons that sit over a detail page's content rather than above it.
///
/// Put round the scroll view, with a [SliverChromeInset] as its first sliver.
/// Headings then stop under the chrome instead of behind it, and anything
/// brought into view by focus comes to rest below it.
class ChromeInset extends InheritedWidget {
  const ChromeInset({required this.extent, required super.child, super.key});

  final double extent;

  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ChromeInset>()?.extent ?? 0;

  @override
  bool updateShouldNotify(ChromeInset oldWidget) => oldWidget.extent != extent;
}

/// The first sliver of a scroll view with chrome floating over its top (see
/// [ChromeInset]). It takes no room and draws nothing, but tells what follows
/// that [extent] of the top is covered: a pinned heading stops below it, and
/// the viewport keeps a revealed child out from under it, as it does for a
/// pinned app bar.
class SliverChromeInset extends LeafRenderObjectWidget {
  const SliverChromeInset({required this.extent, super.key});

  final double extent;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderSliverChromeInset(extent);

  @override
  void updateRenderObject(BuildContext context, RenderSliverChromeInset renderObject) {
    renderObject.extent = extent;
  }
}

class RenderSliverChromeInset extends RenderSliver {
  RenderSliverChromeInset(this._extent);

  double _extent;
  set extent(double value) {
    if (value == _extent) return;
    _extent = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    // Painted extent without layout extent is what a pinned app bar reports
    // while content scrolls under it: the slivers after it are told they are
    // overlapped by that much.
    final covered = math.min(_extent, constraints.remainingPaintExtent);
    geometry = SliverGeometry(
      paintExtent: covered,
      maxPaintExtent: _extent,
      maxScrollObstructionExtent: _extent,
      visible: false,
    );
  }
}

/// A heading that stays at the top while the sliver under it scrolls past,
/// for the poster grids of a detail page and the groups of a library.
///
/// Pinned, it stays readable over the posters passing under it by its own
/// words alone: [HeadingLegibility] gives them a soft shade of the page's
/// colour, close around the text. Any band behind it - even a veil - ran the
/// width of the page and read as a bar across a wide screen. In its place in
/// the page it has no shade: there it sits on the page anyway. [backing]
/// false for a heading that brings its own (a library group's pill).
class SliverStickyHeading extends StatelessWidget {
  const SliverStickyHeading({required this.heading, required this.sliver, this.backing = true, super.key});

  final Widget heading;
  final Widget sliver;
  final bool backing;

  @override
  Widget build(BuildContext context) {
    if (!backing) return SliverStickyHeader(header: heading, sliver: sliver);
    return SliverStickyHeader.builder(
      sliver: sliver,
      builder: (context, state) => TweenAnimationBuilder<double>(
        tween: Tween(end: state.isPinned ? 1 : 0),
        duration: const Duration(milliseconds: 150),
        builder: (context, pinned, child) => HeadingPinned(amount: pinned, child: child!),
        child: heading,
      ),
    );
  }
}

/// How far a [SliverStickyHeading]'s heading is pinned over what scrolls
/// under it: 0 in its place, 1 pinned, between while it changes.
class HeadingPinned extends InheritedWidget {
  const HeadingPinned({required this.amount, required super.child, super.key});

  final double amount;

  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<HeadingPinned>()?.amount ?? 0;

  @override
  bool updateShouldNotify(HeadingPinned oldWidget) => oldWidget.amount != amount;
}

/// A heading's words, readable over the posters a pinned heading stands on:
/// a glow of the page's colour on the letters and a soft shade close behind
/// them, as much as [HeadingPinned] says. Nothing in the heading's place.
class HeadingLegibility extends StatelessWidget {
  const HeadingLegibility({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final pinned = HeadingPinned.of(context);
    if (pinned == 0) return child;
    final surface = Theme.of(context).colorScheme.surface;
    final glow = [
      Shadow(color: surface.withValues(alpha: 0.9 * pinned), blurRadius: 4),
      Shadow(color: surface.withValues(alpha: 0.7 * pinned), blurRadius: 12),
    ];
    return SoftScrim(
      strength: 0.55 * pinned,
      child: DefaultTextStyle.merge(
        style: TextStyle(shadows: glow),
        child: IconTheme.merge(data: IconThemeData(shadows: glow), child: child),
      ),
    );
  }
}

/// A soft shade of the page's colour close behind [child] - a blurred patch
/// its own size, no edge and nothing beyond it - for words or a control that
/// can end up over posters. A shade the width of the page read as a bar
/// across a wide screen; this one stays where the words are.
class SoftScrim extends StatelessWidget {
  const SoftScrim({required this.child, this.strength = 0.7, super.key});

  final Widget child;
  final double strength;

  @override
  Widget build(BuildContext context) {
    if (strength <= 0) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Theme.of(context).colorScheme.surface.withValues(alpha: strength),
            blurRadius: 20,
            spreadRadius: 2,
          ),
        ],
      ),
      child: child,
    );
  }
}

/// The soft shade of the page's colour behind the buttons that float over the
/// top of a page - a detail page's corner buttons, an overview's - so they
/// stay readable over artwork: [strength] at the top edge, nothing at the
/// bottom, no solid part. The buttons carry their own panes; a solid band of
/// the page's colour read as a dark lid over the rows (in a light theme, a
/// hard white slab).
class ChromeVeil extends StatelessWidget {
  const ChromeVeil({this.child, super.key});

  final Widget? child;

  static const double strength = 0.55;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [surface.withValues(alpha: strength), surface.withValues(alpha: 0)],
        ),
      ),
      child: child,
    );
  }
}

/// The height of the sticky heading [target] scrolls under, if it sits in a
/// sliver with one: the part of the view above it that a revealed child has
/// to stay clear of, beyond what the viewport already knows is pinned.
double stickyHeadingExtentAbove(RenderObject target) {
  RenderObject? node = target.parent;
  while (node != null && node is! RenderAbstractViewport) {
    if (node is RenderSliverStickyHeader && node.sticky && !node.overlapsContent) {
      final header = node.header;
      if (header != null && header.hasSize) {
        return node.constraints.axis == Axis.vertical ? header.size.height : header.size.width;
      }
    }
    node = node.parent;
  }
  return 0;
}
