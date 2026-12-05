import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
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
///
/// Given an [anchor] - the control it opens from, a rect on the screen - it
/// hangs off that control as every panel opened from one does
/// ([AnchoredLayout]): below it, or above it where there is not the room
/// below, in every look; the selection starts on the selected entry. It is
/// then the control a choice made in it opens from too ([SurfaceAnchor]).
Future<T?> showLookMenu<T>({
  required BuildContext context,
  RelativeRect position = RelativeRect.fill,
  Rect? anchor,
  required List<PopupMenuEntry<T>> items,
  bool useRootNavigator = false,
}) {
  if (items.isEmpty) return Future.value();
  if (anchor == null && ButtonLookData.of(context).look != ButtonLook.glass) {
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
  return SurfaceAnchor.whileMenuOpen(
    anchor,
    () => navigator.push(
      _LookMenuRoute<T>(
        position: position,
        anchor: anchor,
      items: items,
      barrierLabel: localizations.menuDismissLabel,
      semanticLabel: localizations.popupMenuLabel,
        // The theme, the look and whether to frost go with the menu, as
        // [showMenu] carries them.
        themes: InheritedTheme.capture(from: context, to: navigator.context),
      ),
    ),
  );
}

/// Where a menu that opens at a point (a right click, a long press) goes.
RelativeRect lookMenuPositionAt(Offset globalPosition) =>
    RelativeRect.fromLTRB(globalPosition.dx, globalPosition.dy, globalPosition.dx, globalPosition.dy);

class _LookMenuRoute<T> extends PopupRoute<T> {
  _LookMenuRoute({
    required this.position,
    required this.anchor,
    required this.items,
    required this.barrierLabel,
    required this.semanticLabel,
    required this.themes,
  });

  final RelativeRect position;
  final Rect? anchor;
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
    final anchor = this.anchor;
    final menu = themes.wrap(_LookMenu<T>(items: items, semanticLabel: semanticLabel));
    final SingleChildLayoutDelegate delegate;
    if (anchor == null) {
      delegate = _LookMenuLayout(position, Directionality.of(context), media.padding);
    } else {
      final overlay = navigator?.overlay?.context.findRenderObject();
      final origin = overlay is RenderBox && overlay.hasSize ? overlay.localToGlobal(Offset.zero) : Offset.zero;
      delegate = _AnchoredMenuLayout(
        AnchoredLayout(
          anchor: anchor.shift(-origin),
          width: _LookMenu.maxWidth,
          maxHeight: double.infinity,
          padding: media.padding,
          textDirection: Directionality.of(context),
        ),
      );
    }
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: CustomSingleChildLayout(
        delegate: delegate,
        child: anchor == null ? menu : AnchoredFocus(child: menu),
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
    final list = ConstrainedBox(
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
    );
    // Classic and spotlight keep Material's menu surface in the look's
    // colours, as [showMenu] draws it, when it hangs off a control too.
    if (ButtonLookData.of(context).look != ButtonLook.glass) {
      final menuTheme = PopupMenuTheme.of(context);
      final (color, shape) = LookPanel.menuStyle(context);
      return Material(
        type: MaterialType.card,
        color: color ?? menuTheme.color ?? Theme.of(context).colorScheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shadowColor: menuTheme.shadowColor ?? Theme.of(context).colorScheme.shadow,
        elevation: menuTheme.elevation ?? 3,
        shape: shape ?? menuTheme.shape ?? const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(4))),
        clipBehavior: Clip.antiAlias,
        child: list,
      );
    }
    return LookPanel(radius: BorderRadius.circular(20), child: list);
  }
}

/// [AnchoredLayout]'s placement for a menu, which is as wide as its widest
/// entry rather than a set width.
class _AnchoredMenuLayout extends SingleChildLayoutDelegate {
  _AnchoredMenuLayout(this.placement);

  final AnchoredLayout placement;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final bounds = placement.getConstraintsForChild(constraints);
    return BoxConstraints(maxWidth: bounds.maxWidth, maxHeight: bounds.maxHeight);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) => placement.getPositionForChild(size, childSize);

  @override
  bool shouldRelayout(_AnchoredMenuLayout oldDelegate) => placement.shouldRelayout(oldDelegate.placement);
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
