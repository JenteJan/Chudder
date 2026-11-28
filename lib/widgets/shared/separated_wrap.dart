import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A wrap of [children] with [separator] between each two on the same line,
/// and none at the end or the start of a line.
///
/// A plain [Wrap] with the dots as children of their own breaks wherever it
/// runs out of room, so a line could end on a dot ("4K HDR10 ·") or, with the
/// dot tied to the label after it, start on one. Here a dot is only drawn
/// between two labels that share a line.
class SeparatedWrap extends StatelessWidget {
  const SeparatedWrap({
    required this.children,
    required this.separator,
    this.spacing = 8,
    this.runSpacing = 6,
    this.alignment = WrapAlignment.start,
    super.key,
  });

  final List<Widget> children;

  /// Built once per gap between two children.
  final Widget Function() separator;

  /// The room either side of a separator.
  final double spacing;
  final double runSpacing;

  /// Where each line sits: start, centre or end; the others count as start.
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    return _SeparatedWrap(
      spacing: spacing,
      runSpacing: runSpacing,
      alignment: switch (alignment) {
        WrapAlignment.center => 0.5,
        WrapAlignment.end => 1.0,
        _ => 0.0,
      },
      textDirection: Directionality.of(context),
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0) separator(),
          child,
        ],
      ],
    );
  }
}

class _SeparatedWrap extends MultiChildRenderObjectWidget {
  const _SeparatedWrap({
    required this.spacing,
    required this.runSpacing,
    required this.alignment,
    required this.textDirection,
    required super.children,
  });

  final double spacing;
  final double runSpacing;
  final double alignment;
  final TextDirection textDirection;

  @override
  RenderSeparatedWrap createRenderObject(BuildContext context) => RenderSeparatedWrap(
        spacing: spacing,
        runSpacing: runSpacing,
        alignment: alignment,
        textDirection: textDirection,
      );

  @override
  void updateRenderObject(BuildContext context, RenderSeparatedWrap renderObject) {
    renderObject
      ..spacing = spacing
      ..runSpacing = runSpacing
      ..alignment = alignment
      ..textDirection = textDirection;
  }
}

class _SeparatedWrapParentData extends ContainerBoxParentData<RenderBox> {
  /// Whether this child is drawn: a separator that would end or start a line
  /// is not.
  bool shown = true;
}

/// Children alternate item, separator, item, ... - every odd one is a
/// separator.
class RenderSeparatedWrap extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SeparatedWrapParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SeparatedWrapParentData> {
  RenderSeparatedWrap({
    required double spacing,
    required double runSpacing,
    required double alignment,
    required TextDirection textDirection,
  })  : _spacing = spacing,
        _runSpacing = runSpacing,
        _alignment = alignment,
        _textDirection = textDirection;

  double _spacing;
  set spacing(double value) {
    if (_spacing == value) return;
    _spacing = value;
    markNeedsLayout();
  }

  double _runSpacing;
  set runSpacing(double value) {
    if (_runSpacing == value) return;
    _runSpacing = value;
    markNeedsLayout();
  }

  double _alignment;
  set alignment(double value) {
    if (_alignment == value) return;
    _alignment = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SeparatedWrapParentData) child.parentData = _SeparatedWrapParentData();
  }

  List<RenderBox> get _children {
    final list = <RenderBox>[];
    var child = firstChild;
    while (child != null) {
      list.add(child);
      child = childAfter(child);
    }
    return list;
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    var widest = 0.0;
    final children = _children;
    for (var i = 0; i < children.length; i += 2) {
      widest = math.max(widest, children[i].getMinIntrinsicWidth(height));
    }
    return widest;
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    var total = 0.0;
    final children = _children;
    for (var i = 0; i < children.length; i++) {
      total += children[i].getMaxIntrinsicWidth(height) + (i.isOdd ? 2 * _spacing : 0);
    }
    return total;
  }

  @override
  double computeMinIntrinsicHeight(double width) => _layout(BoxConstraints(maxWidth: width), dry: true).height;

  @override
  double computeMaxIntrinsicHeight(double width) => computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) => _layout(constraints, dry: true);

  @override
  void performLayout() {
    size = _layout(constraints, dry: false);
  }

  Size _layout(BoxConstraints constraints, {required bool dry}) {
    final children = _children;
    if (children.isEmpty) return constraints.smallest;
    final maxWidth = constraints.maxWidth;
    final childConstraints = BoxConstraints(maxWidth: maxWidth);
    final sizes = [
      for (final child in children)
        dry ? child.getDryLayout(childConstraints) : (child..layout(childConstraints, parentUsesSize: true)).size,
    ];

    // Each line: the indices drawn on it, and its width.
    final runs = <(List<int>, double)>[];
    var current = <int>[];
    var width = 0.0;
    for (var i = 0; i < children.length; i += 2) {
      if (current.isEmpty) {
        current = [i];
        width = sizes[i].width;
        continue;
      }
      final needed = 2 * _spacing + sizes[i - 1].width + sizes[i].width;
      if (width + needed <= maxWidth) {
        current.addAll([i - 1, i]);
        width += needed;
      } else {
        runs.add((current, width));
        current = [i];
        width = sizes[i].width;
      }
    }
    runs.add((current, width));

    final widest = runs.map((run) => run.$2).reduce(math.max);
    final ownWidth = constraints.constrainWidth(widest);
    var y = 0.0;
    final shown = <int>{};
    for (final (index, (run, runWidth)) in runs.indexed) {
      if (index > 0) y += _runSpacing;
      final runHeight = run.map((i) => sizes[i].height).reduce(math.max);
      if (!dry) {
        final rtl = _textDirection == TextDirection.rtl;
        final start = (ownWidth - runWidth) * (rtl ? 1 - _alignment : _alignment);
        var x = 0.0;
        for (final i in run) {
          if (i.isOdd) x += _spacing;
          final childSize = sizes[i];
          final dx = rtl ? ownWidth - start - x - childSize.width : start + x;
          (children[i].parentData! as _SeparatedWrapParentData).offset =
              Offset(dx, y + (runHeight - childSize.height) / 2);
          x += childSize.width;
          if (i.isOdd) x += _spacing;
          shown.add(i);
        }
      }
      y += runHeight;
    }
    if (!dry) {
      for (var i = 0; i < children.length; i++) {
        (children[i].parentData! as _SeparatedWrapParentData).shown = shown.contains(i);
      }
    }
    return constraints.constrain(Size(ownWidth, y));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    var child = firstChild;
    while (child != null) {
      final data = child.parentData! as _SeparatedWrapParentData;
      if (data.shown) context.paintChild(child, offset + data.offset);
      child = data.nextSibling;
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    var child = lastChild;
    while (child != null) {
      final data = child.parentData! as _SeparatedWrapParentData;
      if (data.shown) {
        final hit = result.addWithPaintOffset(
          offset: data.offset,
          position: position,
          hitTest: (result, transformed) => child!.hitTest(result, position: transformed),
        );
        if (hit) return true;
      }
      child = data.previousSibling;
    }
    return false;
  }
}
