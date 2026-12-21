import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:dynamic_color/dynamic_color.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

List<Widget> settingsListGroup(BuildContext context, Widget? label, List<Widget> children) {
  return [
    if (label != null) SettingsListGroupTitle(label: label),
    ...children.map(
      (e) {
        return SettingsListChild(
          child: e,
          isFirst: e == children.first && label == null,
          isLast: e == children.last,
        );
      },
    )
  ];
}

class SettingsListGroupTitle extends StatelessWidget {
  final Widget? label;
  const SettingsListGroupTitle({
    required this.label,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return _GroupPiece(
      isFirst: true,
      isLast: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4.0),
        child: label,
      ),
    );
  }
}

class SettingsListChild extends StatelessWidget {
  final Widget child;
  final bool isFirst;
  final bool isLast;
  const SettingsListChild({required this.child, this.isFirst = false, this.isLast = false, super.key});

  @override
  Widget build(BuildContext context) => _GroupPiece(isFirst: isFirst, isLast: isLast, child: child);
}

/// One piece of a settings group - its title or a row - [settingsGroupGutter]
/// in from the page's edges in every look.
///
/// One geometry in every look, only the paint differs: the group is one card
/// as wide as what it is in, the pieces meet flush, the card's ends round, a
/// faint line inset from both sides parts the rows. Classic and spotlight
/// fill it with the tinted surface, glass with the panels' see-through fill
/// and its hairline round the outside. (Classic and spotlight drew the pieces
/// as separate tiles that shrank to their words where the list did not
/// stretch them, and a group's title sat on a tile of its own, apart from
/// its rows.)
class _GroupPiece extends StatelessWidget {
  const _GroupPiece({required this.isFirst, required this.isLast, required this.child});

  final bool isFirst;
  final bool isLast;
  final Widget child;

  static const _outer = Radius.circular(24);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final look = ButtonLookData.of(context).look;
    // On a settings page the page gives the gutter, the same for the groups
    // as for everything else on it.
    final gutter = EdgeInsets.symmetric(horizontal: SettingsPageGutter.of(context) ? 0 : settingsGroupGutter);
    final glass = look == ButtonLook.glass;
    final hairline = glass ? LookPanel.hairlineFor(look, scheme) : BorderSide.none;
    final divider = settingsGroupDivider(context);
    return _FullWidth(
      child: Container(
        margin: gutter,
        decoration: BoxDecoration(
          color: glass ? LookPanel.fillFor(look, scheme) : _harmonized(scheme),
          border: glass
              ? Border(
                  left: hairline,
                  right: hairline,
                  top: isFirst ? hairline : BorderSide.none,
                  bottom: isLast ? hairline : BorderSide.none,
                )
              : null,
          borderRadius: BorderRadius.vertical(
            top: isFirst ? _outer : Radius.zero,
            bottom: isLast ? _outer : Radius.zero,
          ),
        ),
        child: isFirst
            ? child
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: ColoredBox(color: divider, child: const SizedBox(height: 1)),
                  ),
                  child,
                ],
              ),
      ),
    );
  }
}

/// The faint line that parts the rows of a settings group, in the look.
Color settingsGroupDivider(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  final look = ButtonLookData.of(context).look;
  if (look != ButtonLook.glass) return scheme.onSurface.withValues(alpha: 0.07);
  final hairline = LookPanel.hairlineFor(look, scheme);
  return hairline.color.withValues(alpha: hairline.color.a * 0.6);
}

/// Lays its child out as wide as it may be, when that is bounded: a group
/// is as wide as the list it is in, whether or not the list stretches it.
class _FullWidth extends SingleChildRenderObjectWidget {
  const _FullWidth({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderFullWidth();
}

class _RenderFullWidth extends RenderProxyBox {
  BoxConstraints _wide(BoxConstraints constraints) =>
      constraints.hasBoundedWidth ? constraints.tighten(width: constraints.maxWidth) : constraints;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(_wide(constraints), parentUsesSize: true);
    size = constraints.constrain(child.size);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(child?.getDryLayout(_wide(constraints)) ?? constraints.smallest);
}

/// How far a settings group stands in from the edges of what it is in, when
/// that is not a settings page (a dialog's list, a control panel section).
const double settingsGroupGutter = 12;

/// Marks what is inside a settings page, whose own gutter the groups take
/// instead of [settingsGroupGutter].
class SettingsPageGutter extends InheritedWidget {
  const SettingsPageGutter({required super.child, super.key});

  static bool of(BuildContext context) => context.getInheritedWidgetOfExactType<SettingsPageGutter>() != null;

  @override
  bool updateShouldNotify(SettingsPageGutter oldWidget) => false;
}

// A group's fill, and its line: the tinted surface in classic and
// spotlight; in glass the panels' see-through fill and hairline
// ([LookPanel.fillFor] / [LookPanel.hairlineFor]) with no blur - a
// BackdropFilter per group would cost frames on every scroll, over a plain
// page that has nothing to frost.
/// The classic group tint, worked out once a scheme: harmonising is colour
/// maths (HCT both ways), and it ran for every row of every group on each
/// build of a settings page.
final Expando<Color> _harmonizedTint = Expando();
Color _harmonized(ColorScheme scheme) =>
    _harmonizedTint[scheme] ??= scheme.surfaceContainerLow.harmonizeWith(Colors.red);
