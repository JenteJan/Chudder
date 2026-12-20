import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Where a settings row puts its control (a value box, a number field).
enum SettingsRowPlacement {
  /// Beside the title and its description, centred against both: a wide row.
  beside,

  /// Beside the title only, with the description the full width under them:
  /// a narrow row, where the description beside the control ran six lines.
  titleLine,

  /// On a line of its own under the description, from the start: a control
  /// too wide to sit beside the title without squeezing it.
  below,
}

/// The one rule for where a settings row's control goes, for every kind of
/// row: a picker, a number, a field, a switch.
///
/// A control keeps its own natural width - a value is never wrapped inside
/// its box. It sits beside the title while it takes at most [fitShare] of a
/// narrow row, or [besideShare] of a wide one (all it ever had there);
/// wider, the whole control moves under the description. On a narrow
/// row (a phone) a control's description runs the full width under the title
/// line instead of being squeezed beside the control. A switch stays beside
/// its title and description, as on every row. A field that fills whatever
/// room it is given has no width of its own: beside its words on a wide row,
/// as it was, and on a line of its own on a narrow one - placed by what is
/// typed in it, it jumped between the two while typing.
abstract final class SettingsRowLayout {
  /// The row's own inset, at the start and the end.
  static const double inset = 16;

  /// Between the words and the control beside them.
  static const double gap = 16;

  /// Above a control on its own line.
  static const double belowGap = 8;

  /// The most of a narrow row a control beside the title may take.
  static const double fitShare = 0.45;

  /// The most of a wide row a control beside its words may take, as it
  /// always could - a field that fills what it is given takes this. A tablet's
  /// "Continue Watching" box, 46% of its dependent row, stays beside it.
  static const double besideShare = 0.5;

  /// Rows narrower than this (inside their [inset]) are narrow. A phone's
  /// rows are 290-340 wide in portrait, a dependent one 24 less; a tablet's,
  /// a desktop window's and a television's settings pane 450 and up, where a
  /// description beside the control reads in two or three lines.
  static const double narrowWidth = 420;

  static bool isNarrow(double width) => width < narrowWidth;

  /// Where a control [controlWidth] wide goes in a row [width] wide (inside
  /// its [inset]). [isSwitch]: the control is the row's switch.
  /// [controlFills]: the control takes whatever width it is given (a field).
  /// [onTitleLine]: the row asks for its control on the title line.
  static SettingsRowPlacement placementFor({
    required double width,
    required double controlWidth,
    bool isSwitch = false,
    bool controlFills = false,
    bool onTitleLine = false,
  }) {
    if (isSwitch) return SettingsRowPlacement.beside;
    final narrow = isNarrow(width);
    if (controlFills) return narrow ? SettingsRowPlacement.below : SettingsRowPlacement.beside;
    if (controlWidth > width * (narrow ? fitShare : besideShare)) return SettingsRowPlacement.below;
    return onTitleLine || narrow ? SettingsRowPlacement.titleLine : SettingsRowPlacement.beside;
  }
}

/// The parts of a [SettingsRowBody].
enum SettingsRowSlot { label, subLabel, control }

/// A settings row's title, description and control, laid out by
/// [SettingsRowLayout]. The control's width is measured in layout (its
/// intrinsic width), so a window being resized lays the row out again and
/// builds nothing.
class SettingsRowBody extends SlottedMultiChildRenderObjectWidget<SettingsRowSlot, RenderBox> {
  const SettingsRowBody({
    required this.label,
    this.subLabel,
    this.control,
    this.controlIsSwitch = false,
    this.controlOnTitleLine = false,
    super.key,
  });

  final Widget label;
  final Widget? subLabel;
  final Widget? control;
  final bool controlIsSwitch;
  final bool controlOnTitleLine;

  @override
  Iterable<SettingsRowSlot> get slots => SettingsRowSlot.values;

  @override
  Widget? childForSlot(SettingsRowSlot slot) => switch (slot) {
    SettingsRowSlot.label => label,
    SettingsRowSlot.subLabel => subLabel,
    SettingsRowSlot.control => control,
  };

  @override
  RenderSettingsRowBody createRenderObject(BuildContext context) => RenderSettingsRowBody(
    textDirection: Directionality.of(context),
    controlIsSwitch: controlIsSwitch,
    controlOnTitleLine: controlOnTitleLine,
  );

  @override
  void updateRenderObject(BuildContext context, RenderSettingsRowBody renderObject) {
    renderObject
      ..textDirection = Directionality.of(context)
      ..controlIsSwitch = controlIsSwitch
      ..controlOnTitleLine = controlOnTitleLine;
  }
}

typedef _Laid = ({Size size, Offset label, Offset subLabel, Offset control, SettingsRowPlacement? placement});

class RenderSettingsRowBody extends RenderBox with SlottedContainerRenderObjectMixin<SettingsRowSlot, RenderBox> {
  RenderSettingsRowBody({
    required TextDirection textDirection,
    required bool controlIsSwitch,
    required bool controlOnTitleLine,
  }) : _textDirection = textDirection,
       _controlIsSwitch = controlIsSwitch,
       _controlOnTitleLine = controlOnTitleLine;

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  bool _controlIsSwitch;
  set controlIsSwitch(bool value) {
    if (value == _controlIsSwitch) return;
    _controlIsSwitch = value;
    markNeedsLayout();
  }

  bool _controlOnTitleLine;
  set controlOnTitleLine(bool value) {
    if (value == _controlOnTitleLine) return;
    _controlOnTitleLine = value;
    markNeedsLayout();
  }

  /// Where the control went in the last layout; null without one.
  SettingsRowPlacement? get placement => _placement;
  SettingsRowPlacement? _placement;

  RenderBox? get _label => childForSlot(SettingsRowSlot.label);
  RenderBox? get _subLabel => childForSlot(SettingsRowSlot.subLabel);
  RenderBox? get _control => childForSlot(SettingsRowSlot.control);

  // In reading order, for painting, hit testing and a screen reader.
  @override
  Iterable<RenderBox> get children => [_label, _subLabel, _control].nonNulls;

  _Laid _lay(BoxConstraints constraints, Size Function(RenderBox child, BoxConstraints constraints) layoutChild) {
    final label = _label, subLabel = _subLabel, control = _control;
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : computeMaxIntrinsicWidth(double.infinity);
    Size lay(RenderBox? child, BoxConstraints constraints) =>
        child == null ? Size.zero : layoutChild(child, constraints);
    // From the start edge, in either direction of text.
    double x(double start, double childWidth) =>
        _textDirection == TextDirection.ltr ? start : width - start - childWidth;

    if (control == null) {
      final labelSize = lay(label, BoxConstraints.tightFor(width: width));
      final subSize = lay(subLabel, BoxConstraints(maxWidth: width));
      return (
        size: constraints.constrain(Size(width, labelSize.height + subSize.height)),
        label: Offset(x(0, width), 0),
        subLabel: Offset(x(0, subSize.width), labelSize.height),
        control: Offset.zero,
        placement: null,
      );
    }

    // The control as wide as it will be with the whole row to itself: its
    // own width, or all of it for a field that fills what it is given -
    // which its intrinsic width (what is typed in it) does not say.
    final natural = control.getMaxIntrinsicWidth(double.infinity);
    final whole = lay(control, BoxConstraints(maxWidth: width)).width;
    final placement = SettingsRowLayout.placementFor(
      width: width,
      controlWidth: natural,
      isSwitch: _controlIsSwitch,
      controlFills: whole >= width - 0.5 && natural < width - 0.5,
      onTitleLine: _controlOnTitleLine,
    );
    switch (placement) {
      case SettingsRowPlacement.beside:
        final controlSize = lay(control, BoxConstraints(maxWidth: width * SettingsRowLayout.besideShare));
        final wordsWidth = math.max(0.0, width - controlSize.width - SettingsRowLayout.gap);
        final labelSize = lay(label, BoxConstraints.tightFor(width: wordsWidth));
        final subSize = lay(subLabel, BoxConstraints(maxWidth: wordsWidth));
        final wordsHeight = labelSize.height + subSize.height;
        final height = math.max(wordsHeight, controlSize.height);
        final top = (height - wordsHeight) / 2;
        return (
          size: constraints.constrain(Size(width, height)),
          label: Offset(x(0, wordsWidth), top),
          subLabel: Offset(x(0, subSize.width), top + labelSize.height),
          control: Offset(x(width - controlSize.width, controlSize.width), (height - controlSize.height) / 2),
          placement: placement,
        );
      case SettingsRowPlacement.titleLine:
        final controlSize = lay(control, BoxConstraints(maxWidth: width * SettingsRowLayout.besideShare));
        final labelWidth = math.max(0.0, width - controlSize.width - SettingsRowLayout.gap);
        final labelSize = lay(label, BoxConstraints.tightFor(width: labelWidth));
        final subSize = lay(subLabel, BoxConstraints(maxWidth: width));
        final lineHeight = math.max(labelSize.height, controlSize.height);
        return (
          size: constraints.constrain(Size(width, lineHeight + subSize.height)),
          label: Offset(x(0, labelWidth), (lineHeight - labelSize.height) / 2),
          subLabel: Offset(x(0, subSize.width), lineHeight),
          control: Offset(x(width - controlSize.width, controlSize.width), (lineHeight - controlSize.height) / 2),
          placement: placement,
        );
      case SettingsRowPlacement.below:
        final labelSize = lay(label, BoxConstraints.tightFor(width: width));
        final subSize = lay(subLabel, BoxConstraints(maxWidth: width));
        final controlSize = lay(control, BoxConstraints(maxWidth: width));
        final controlTop = labelSize.height + subSize.height + SettingsRowLayout.belowGap;
        return (
          size: constraints.constrain(Size(width, controlTop + controlSize.height)),
          label: Offset(x(0, width), 0),
          subLabel: Offset(x(0, subSize.width), labelSize.height),
          control: Offset(x(0, controlSize.width), controlTop),
          placement: placement,
        );
    }
  }

  /// A child's size from its intrinsic dimensions, for the intrinsic sizes
  /// of the row: as wide as it would be laid out, as tall as that width makes it.
  static Size _intrinsicSize(RenderBox child, BoxConstraints constraints) {
    final width = constraints.hasTightWidth
        ? constraints.maxWidth
        : math.min(child.getMaxIntrinsicWidth(double.infinity), constraints.maxWidth);
    return Size(width, child.getMaxIntrinsicHeight(width));
  }

  @override
  void performLayout() {
    final laid = _lay(constraints, ChildLayoutHelper.layoutChild);
    size = laid.size;
    _placement = laid.placement;
    void place(RenderBox? child, Offset offset) {
      if (child != null) (child.parentData! as BoxParentData).offset = offset;
    }

    place(_label, laid.label);
    place(_subLabel, laid.subLabel);
    place(_control, laid.control);
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _lay(constraints, ChildLayoutHelper.dryLayoutChild).size;

  @override
  double computeMinIntrinsicWidth(double height) =>
      children.fold(0.0, (most, child) => math.max(most, child.getMinIntrinsicWidth(double.infinity)));

  @override
  double computeMaxIntrinsicWidth(double height) {
    final words = math.max(
      _label?.getMaxIntrinsicWidth(double.infinity) ?? 0,
      _subLabel?.getMaxIntrinsicWidth(double.infinity) ?? 0,
    );
    final control = _control;
    return control == null ? words : words + SettingsRowLayout.gap + control.getMaxIntrinsicWidth(double.infinity);
  }

  @override
  double computeMinIntrinsicHeight(double width) => computeMaxIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _lay(BoxConstraints(maxWidth: width), _intrinsicSize).size.height;

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final label = _label;
    if (label == null) return null;
    final distance = label.getDistanceToActualBaseline(baseline);
    return distance == null ? null : distance + (label.parentData! as BoxParentData).offset.dy;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(child, offset + (child.parentData! as BoxParentData).offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in children.toList().reversed) {
      final offset = (child.parentData! as BoxParentData).offset;
      final hit = result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, transformed) => child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }
}
