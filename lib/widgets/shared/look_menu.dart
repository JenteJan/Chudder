import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

/// The app's one popup menu: [showMenu]'s [position] and [items], answering
/// with the value of the item picked (null when dismissed), on the look's
/// panel.
///
/// Glass draws it as a [LookPanel], frosting what is behind it as every
/// dialog and sheet does - Material's own menu cannot blur, so in glass it
/// was a nearly solid slab. Over playing video ([LookPanelBlur]) it is the
/// pane without the blur. Classic and spotlight keep Material's menu in the
/// look's colours, which already is their panel.
///
/// The items are the same [PopupMenuEntry]s [showMenu] takes, so a tap pops
/// the menu with the item's value and runs its onTap; the arrow keys move
/// through them, Escape and a tap beside the menu close it.
Future<T?> showLookMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  bool useRootNavigator = false,
}) {
  if (items.isEmpty) return Future.value();
  if (ButtonLookData.of(context).look != ButtonLook.glass) {
    final (color, shape) = LookPanel.menuStyle(context);
    return showMenu<T>(
      context: context,
      position: position,
      color: color,
      shape: shape,
      items: items,
      useRootNavigator: useRootNavigator,
    );
  }
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final localizations = MaterialLocalizations.of(context);
  return navigator.push(
    _LookMenuRoute<T>(
      position: position,
      items: items,
      barrierLabel: localizations.menuDismissLabel,
      semanticLabel: localizations.popupMenuLabel,
      // The theme, the look and whether to frost go with the menu, as
      // [showMenu] carries them.
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

/// Where a menu that opens at a point (a right click, a long press) goes.
RelativeRect lookMenuPositionAt(Offset globalPosition) =>
    RelativeRect.fromLTRB(globalPosition.dx, globalPosition.dy, globalPosition.dx, globalPosition.dy);

/// Where a menu opened from the control at [context] goes when it is to open
/// over the control, as a [PopupMenuButton] opens its menu.
RelativeRect lookMenuPositionOver(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  final overlay = Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return RelativeRect.fill;
  return RelativeRect.fromRect(
    Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    ),
    Offset.zero & overlay.size,
  );
}

class _LookMenuRoute<T> extends PopupRoute<T> {
  _LookMenuRoute({
    required this.position,
    required this.items,
    required this.barrierLabel,
    required this.semanticLabel,
    required this.themes,
  });

  final RelativeRect position;
  final List<PopupMenuEntry<T>> items;
  final String semanticLabel;
  final CapturedThemes themes;

  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 100);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Fades in: only the opacity animates, never the menu's size, so the
    // frosted pane is laid out once.
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn),
      child: child,
    );
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final media = MediaQuery.of(context);
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: CustomSingleChildLayout(
        delegate: _LookMenuLayout(position, Directionality.of(context), media.padding),
        child: themes.wrap(_LookMenu<T>(items: items, semanticLabel: semanticLabel)),
      ),
    );
  }
}

class _LookMenu<T> extends StatelessWidget {
  const _LookMenu({required this.items, required this.semanticLabel});

  final List<PopupMenuEntry<T>> items;
  final String semanticLabel;

  /// The widths a menu keeps to: Material's narrowest, and a line of text.
  static const double minWidth = 112;
  static const double maxWidth = 560;

  @override
  Widget build(BuildContext context) {
    return LookPanel(
      radius: BorderRadius.circular(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: minWidth, maxWidth: maxWidth),
        child: IntrinsicWidth(
          stepWidth: 56,
          child: Semantics(
            role: SemanticsRole.menu,
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: semanticLabel,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: ListBody(children: items),
            ),
          ),
        ),
      ),
    );
  }
}

/// Puts the menu where [position] says, as Material's menu does: under the
/// point, growing away from the nearer side edge, moved in to stay 8 px
/// inside the screen and its safe area.
class _LookMenuLayout extends SingleChildLayoutDelegate {
  _LookMenuLayout(this.position, this.textDirection, this.padding);

  final RelativeRect position;
  final TextDirection textDirection;
  final EdgeInsets padding;

  static const double _screenPadding = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(constraints.biggest).deflate(const EdgeInsets.all(_screenPadding) + padding);

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final double x;
    if (position.left > position.right) {
      x = size.width - position.right - childSize.width;
    } else if (position.left < position.right) {
      x = position.left;
    } else {
      x = textDirection == TextDirection.rtl ? size.width - position.right - childSize.width : position.left;
    }
    final minX = _screenPadding + padding.left;
    final maxX = size.width - childSize.width - _screenPadding - padding.right;
    final minY = _screenPadding + padding.top;
    final maxY = size.height - childSize.height - _screenPadding - padding.bottom;
    return Offset(maxX < minX ? minX : x.clamp(minX, maxX), maxY < minY ? minY : position.top.clamp(minY, maxY));
  }

  @override
  bool shouldRelayout(_LookMenuLayout oldDelegate) =>
      position != oldDelegate.position || textDirection != oldDelegate.textDirection || padding != oldDelegate.padding;
}
