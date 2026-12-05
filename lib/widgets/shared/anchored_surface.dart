import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/anchored_popover.dart' show PopoverInitialFocus;
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// The control a surface is being opened from, so a menu, a picker or a
/// small form can hang off it instead of opening in the middle of the screen
/// or rising from its foot - away from where the pointer already is.
///
/// Nothing has to pass it along: [FocusButton] - under every [LookButton],
/// row, card and chip - says where it is for as long as its tap runs, a right
/// click says where it landed, and a menu says which control opened it while
/// it is up, so a choice made in that menu that opens something more opens
/// it from the same control. Read it synchronously, before the first await;
/// an opener that has to wait for something first keeps [current] from
/// before the wait and passes it on as the anchor.
abstract final class SurfaceAnchor {
  static BuildContext? _control;
  static Rect? _point;
  static Rect? _menu;

  /// Where what is opened now hangs from: the control that opened the menu
  /// that is up, the control being pressed, or the point right-clicked.
  /// Null when nothing is being pressed - a key, a timer, a stream.
  static Rect? get current {
    final menu = _menu;
    if (menu != null) return menu;
    final control = _control;
    if (control != null) {
      final rect = rectOf(control);
      if (rect != null) return rect;
    }
    return _point;
  }

  /// A point on the screen - where a right click landed - as an anchor.
  static Rect point(Offset globalPosition) => Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0);

  /// [context]'s box on the screen, or null when it is not laid out.
  static Rect? rectOf(BuildContext? context) {
    if (context == null || !context.mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Runs [action] - a control's tap - with the control at [context] as
  /// [current].
  static T fromControl<T>(BuildContext context, T Function() action) {
    final previous = _control;
    _control = context;
    try {
      return action();
    } finally {
      _control = previous;
    }
  }

  /// Runs [action] - a right click's - with the point it landed on as
  /// [current].
  static T fromPoint<T>(Offset globalPosition, T Function() action) {
    final previous = _point;
    _point = point(globalPosition);
    try {
      return action();
    } finally {
      _point = previous;
    }
  }

  /// Keeps [opener] as [current] for as long as the menu [open] puts up is
  /// there: an entry chosen in it that opens a picker opens it from the
  /// control the menu came from, not from the entry that is going away.
  static Future<T> whileMenuOpen<T>(Rect? opener, Future<T> Function() open) async {
    if (opener == null) return open();
    final previous = _menu;
    _menu = opener;
    try {
      return await open();
    } finally {
      _menu = previous;
    }
  }
}

/// The least room a window needs for a surface to hang off its control: a
/// narrower one (a phone, a small floating window) gets the sheet.
const double anchoredSurfaceMinWidth = 640;

/// Where a surface opened now from [context] hangs - [anchor], or else
/// [SurfaceAnchor.current] - or null when it opens the old way instead: a
/// finger or a remote in hand, a window too narrow, nothing to hang from.
///
/// Anchoring is a pointer's: the panel opens where the pointer already is.
/// A remote keeps its dialogs and sheets, which take the whole screen's
/// attention as a television needs, and a finger keeps its sheets.
Rect? anchorForSurface(BuildContext context, {Rect? anchor}) {
  final input = AdaptiveLayout.maybeOf(context)?.data.inputDevice;
  if (input != InputDevice.pointer) return null;
  if (MediaQuery.sizeOf(context).width < anchoredSurfaceMinWidth) return null;
  return anchor ?? SurfaceAnchor.current;
}

/// Which side of its control a panel opens on when there is room on both.
enum AnchoredSide { below, above }

/// Opens [builder] hanging off [anchor] (a rect on the screen): just below
/// it, or above when there is not the room below, slid in to stay on the
/// screen, [width] wide and as tall as its content up to [maxHeight] or the
/// room there is. No dim behind it; a click beside it, Escape or back closes
/// it. The selection goes into it, onto the chosen entry when it has one
/// (see [AnchoredFocus]), and back to where it was when it closes.
///
/// The surface is the caller's: an [AnchoredPanel] in practice, or a dialog
/// or sheet of the look's, which draw themselves as one in here (see
/// [AnchoredSurfaceScope]).
Future<T?> showAnchoredSurface<T>({
  required BuildContext context,
  required Rect anchor,
  required WidgetBuilder builder,
  double width = AnchoredPanel.defaultWidth,
  double maxHeight = AnchoredPanel.defaultMaxHeight,
  AnchoredSide prefer = AnchoredSide.below,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
}) {
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  return navigator.push(
    AnchoredSurfaceRoute<T>(
      anchor: anchor,
      builder: builder,
      width: width,
      maxHeight: maxHeight,
      prefer: prefer,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      settings: routeSettings,
    ),
  );
}

/// [showTvDialog], hanging off its control instead where [anchorForSurface]
/// finds one. [builder] is the same either way: a [LookAlertDialog] or a
/// [LookDialog] draws itself as a panel in here.
///
/// [otherwise] opens it where it does not hang off anything, for an opener
/// that showed it some other way than [showTvDialog].
Future<T?> showAnchoredDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Rect? anchor,
  double width = AnchoredPanel.defaultWidth,
  double maxHeight = AnchoredPanel.defaultMaxHeight,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
  Future<T?> Function()? otherwise,
}) {
  final at = anchorForSurface(context, anchor: anchor);
  if (at == null) {
    if (otherwise != null) return otherwise();
    return showTvDialog<T>(
      context: context,
      builder: builder,
      barrierDismissible: barrierDismissible,
      useRootNavigator: useRootNavigator,
    );
  }
  return showAnchoredSurface<T>(
    context: context,
    anchor: at,
    builder: builder,
    width: width,
    maxHeight: maxHeight,
    useRootNavigator: useRootNavigator,
  );
}

/// Whether [context] is inside a surface hanging off its control, where a
/// [LookDialog], a [LookAlertDialog] or a [LookSheet] draws itself as an
/// [AnchoredPanel] - so one builder serves the dialog, the sheet and the
/// panel, and a call site changes only the function that opens it.
class AnchoredSurfaceScope extends InheritedWidget {
  const AnchoredSurfaceScope({required super.child, super.key});

  static bool of(BuildContext context) => context.getInheritedWidgetOfExactType<AnchoredSurfaceScope>() != null;

  @override
  bool updateShouldNotify(AnchoredSurfaceScope oldWidget) => false;
}

/// The route [showAnchoredSurface] pushes.
class AnchoredSurfaceRoute<T> extends PopupRoute<T> {
  AnchoredSurfaceRoute({
    required this.anchor,
    required this.builder,
    required this.width,
    required this.maxHeight,
    required this.prefer,
    required this.barrierLabel,
    required this.themes,
    super.settings,
  });

  /// On the screen, in global coordinates.
  final Rect anchor;
  final WidgetBuilder builder;
  final double width;
  final double maxHeight;
  final AnchoredSide prefer;
  final CapturedThemes themes;

  @override
  final String barrierLabel;

  /// Where the selection was, to go back to.
  FocusNode? _returnFocus;

  @override
  bool get barrierDismissible => true;

  /// None: the page stays as it is round the panel.
  @override
  Color? get barrierColor => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 100);

  @override
  void install() {
    _returnFocus = FocusManager.instance.primaryFocus;
    super.install();
  }

  @override
  bool didPop(T? result) {
    final returnTo = _returnFocus;
    _returnFocus = null;
    if (returnTo != null) {
      // Once the page under is the top again: before then its scope is not
      // the one taking the selection.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (returnTo.context?.mounted == true && returnTo.canRequestFocus) returnTo.requestFocus();
      });
    }
    return super.didPop(result);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Only the opacity animates, never the size: the panel is laid out once.
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeIn),
      child: child,
    );
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    // The anchor is global; the overlay this is laid out in may not start at
    // the screen's corner (a nested navigator).
    final overlay = navigator?.overlay?.context.findRenderObject();
    final origin = overlay is RenderBox && overlay.hasSize ? overlay.localToGlobal(Offset.zero) : Offset.zero;
    final padding = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: CustomSingleChildLayout(
        delegate: AnchoredLayout(
          anchor: anchor.shift(-origin),
          width: width,
          maxHeight: maxHeight,
          prefer: prefer,
          padding: padding.copyWith(bottom: math.max(padding.bottom, keyboard)),
          textDirection: Directionality.of(context),
        ),
        child: themes.wrap(
          AnchoredSurfaceScope(
            child: TvModalScope(
              child: AnchoredFocus(child: Builder(builder: builder)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Places a panel by its control: below it when it fits there, above when
/// it fits there instead (or [prefer] says so and it fits), else on the side
/// with more room, which it is then no taller than. Its start lines up with
/// the control's; at the screen's end edge it lines up with the control's
/// end instead, and it is always [margin] inside the screen and its safe
/// area.
class AnchoredLayout extends SingleChildLayoutDelegate {
  AnchoredLayout({
    required this.anchor,
    required this.width,
    required this.maxHeight,
    this.prefer = AnchoredSide.below,
    this.padding = EdgeInsets.zero,
    this.textDirection = TextDirection.ltr,
  });

  final Rect anchor;
  final double width;
  final double maxHeight;
  final AnchoredSide prefer;
  final EdgeInsets padding;
  final TextDirection textDirection;

  /// Between the panel and its control.
  static const double gap = 6;

  /// Between the panel and the screen's edge.
  static const double margin = 8;

  ({double above, double below}) _room(Size size) => (
    above: anchor.top - gap - padding.top - margin,
    below: size.height - padding.bottom - margin - anchor.bottom - gap,
  );

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final room = _room(size);
    final across = math.max(0.0, size.width - padding.horizontal - margin * 2);
    final tall = math.max(0.0, math.min(maxHeight, math.max(room.above, room.below)));
    final wide = math.min(width, across);
    return BoxConstraints(minWidth: wide, maxWidth: wide, maxHeight: tall);
  }

  /// Whether the panel goes above its control.
  bool opensAbove(Size size, Size childSize) {
    final room = _room(size);
    final fitsBelow = childSize.height <= room.below;
    final fitsAbove = childSize.height <= room.above;
    return switch (prefer) {
      AnchoredSide.above => fitsAbove || (!fitsBelow && room.above >= room.below),
      AnchoredSide.below => !fitsBelow && (fitsAbove || room.above > room.below),
    };
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final y = opensAbove(size, childSize) ? anchor.top - gap - childSize.height : anchor.bottom + gap;
    final minX = padding.left + margin;
    final maxX = size.width - padding.right - margin - childSize.width;
    final minY = padding.top + margin;
    final maxY = size.height - padding.bottom - margin - childSize.height;
    // Its start on the control's start; past the screen's end, its end on
    // the control's end - a button at the right edge opens leftwards.
    double x;
    if (textDirection == TextDirection.ltr) {
      x = anchor.left;
      if (x > maxX) x = anchor.right - childSize.width;
    } else {
      x = anchor.right - childSize.width;
      if (x < minX) x = anchor.left;
    }
    return Offset(maxX < minX ? minX : x.clamp(minX, maxX), maxY < minY ? minY : y.clamp(minY, maxY));
  }

  @override
  bool shouldRelayout(AnchoredLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      width != oldDelegate.width ||
      maxHeight != oldDelegate.maxHeight ||
      prefer != oldDelegate.prefer ||
      padding != oldDelegate.padding ||
      textDirection != oldDelegate.textDirection;
}

/// Puts the selection inside what it wraps once it is up, on the entry a
/// keyboard or a remote most likely wants: one marked [PopoverInitialFocus],
/// else the selected one (a [LookButton] that is [LookButton.selected], or a
/// ticked radio), else the first - unless something in there took the
/// selection itself (a search box). Brought into view, so a choice far down
/// a long list is not chosen out of sight.
///
/// The look's focus mark only shows once the keys are used, so under a mouse
/// this shows nothing until the arrows are pressed - and then they start
/// from the right place.
class AnchoredFocus extends StatefulWidget {
  const AnchoredFocus({required this.child, super.key});

  final Widget child;

  @override
  State<AnchoredFocus> createState() => _AnchoredFocusState();
}

class _AnchoredFocusState extends State<AnchoredFocus> {
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'anchoredSurface');

  @override
  void initState() {
    super.initState();
    // After the frame and after the autofocus requests made in it, which
    // Flutter settles in a microtask: those win.
    WidgetsBinding.instance.addPostFrameCallback((_) => scheduleMicrotask(_place));
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  void _place() {
    if (!mounted) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary != _scope && primary.ancestors.contains(_scope)) {
      _reveal(primary);
      return;
    }
    final target = initialFocusIn(_scope);
    if (target == null) {
      _scope.requestFocus();
      return;
    }
    target.requestFocus();
    _reveal(target);
  }

  void _reveal(FocusNode node) {
    final target = node.context;
    if (target != null && target.mounted) Scrollable.ensureVisible(target, alignment: 0.5);
  }

  @override
  Widget build(BuildContext context) => FocusScope(node: _scope, autofocus: true, child: widget.child);
}

/// The entry under [scope] the selection starts on: see [AnchoredFocus].
FocusNode? initialFocusIn(FocusScopeNode scope) {
  FocusNode? marked;
  FocusNode? selected;
  FocusNode? first;
  for (final node in scope.traversalDescendants) {
    final context = node.context;
    if (!node.canRequestFocus || context == null || !context.mounted) continue;
    // A group round other controls is not an entry.
    if (node is FocusScopeNode) continue;
    first ??= node;
    if (marked == null && context.findAncestorWidgetOfExactType<PopoverInitialFocus>() != null) marked = node;
    if (selected == null) {
      final button = context.findAncestorWidgetOfExactType<LookButton>();
      if (button != null && (button.selected || (button.inMutuallyExclusiveGroup == true && button.checked == true))) {
        selected = node;
      }
    }
  }
  return marked ?? selected ?? first;
}

/// The surface of a panel that hangs off its control: the look's panel
/// ([LookPanel]) with its corners a step smaller than a dialog's and a light
/// shadow lifting it off the page it leaves uncovered, and an optional
/// compact header over [child], which scrolls in what is left under it.
class AnchoredPanel extends StatelessWidget {
  const AnchoredPanel({
    required this.child,
    this.title,
    this.subtitle,
    this.actions = const [],
    this.header,
    this.padding,
    super.key,
  }) : assert(header == null || title == null, 'a panel has a title or a header of its own, not both');

  /// How wide a panel is unless its opener says.
  static const double defaultWidth = 360;

  /// How tall a panel may get, room permitting.
  static const double defaultMaxHeight = 560;

  /// Its corners.
  static const BorderRadius radius = BorderRadius.all(Radius.circular(18));

  final Widget child;
  final String? title;
  final String? subtitle;

  /// On the header's line, after the title.
  final List<Widget> actions;

  /// A header of the caller's in place of [title], [subtitle] and [actions].
  final Widget? header;

  /// Round [child]; a little room at its foot (and its head, without a
  /// header) when not given.
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final title = this.title;
    final head =
        header ?? (title == null ? null : AnchoredPanelHeader(title: title, subtitle: subtitle, actions: actions));
    return DecoratedBox(
      // Light: it lifts the panel off a page it does not dim.
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      child: LookPanel(
        radius: radius,
        elevation: 0,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?head,
            Flexible(
              child: Padding(
                padding: padding ?? EdgeInsets.only(top: head == null ? 6 : 0, bottom: 6),
                child: child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An [AnchoredPanel]'s header: its title a size down from a dialog's, as
/// befits a panel by its button, with a quieter line under it and the
/// panel's own tools at the end.
class AnchoredPanelHeader extends StatelessWidget {
  const AnchoredPanelHeader({required this.title, this.subtitle, this.actions = const [], super.key});

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  /// The type of a panel's title.
  static TextStyle titleStyle(BuildContext context) {
    final theme = Theme.of(context);
    return (theme.textTheme.titleMedium ?? const TextStyle(fontSize: 16)).copyWith(
      fontWeight: FontWeight.w700,
      color: theme.colorScheme.onSurface,
    );
  }

  @override
  Widget build(BuildContext context) {
    final line = subtitle;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(24, 10, 12, 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36),
        child: Row(
          spacing: 4,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle(context)),
                    if (line != null && line.isNotEmpty)
                      Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: LookPanel.subtitleStyle(context)),
                  ],
                ),
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}
