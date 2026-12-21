import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/navigation_scaffold/components/side_navigation_bar.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';

class NavigationButton extends ConsumerStatefulWidget {
  final String? label;
  final Widget selectedIcon;
  final Widget icon;
  final Widget? badge;
  final bool navFocusNode;

  /// A node of the caller's, ahead of [navFocusNode].
  final FocusNode? focusNode;
  final bool horizontal;
  final bool expanded;
  final Function()? onPressed;
  final Function()? onLongPress;
  final Function(TapDownDetails details)? onSecondaryTapDown;
  final List<ItemAction> trailing;
  final Widget? customIcon;
  final bool selected;
  final Duration duration;
  const NavigationButton({
    required this.label,
    required this.selectedIcon,
    required this.icon,
    this.badge,
    this.navFocusNode = false,
    this.focusNode,
    this.horizontal = false,
    this.expanded = false,
    this.onPressed,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.customIcon,
    this.selected = false,
    this.trailing = const [],
    this.duration = const Duration(milliseconds: 125),
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _NavigationButtonState();
}

class _NavigationButtonState extends ConsumerState<NavigationButton> {
  /// A side bar entry's height, and the square its icon sits in.
  static const double _railSide = 48;

  bool onHover = false;
  bool hasFocus = false;

  /// OK held down on the entry, and whether it has been held long enough to
  /// count as a long press: the remote's way to an entry's menu, as it is on
  /// a poster ([FocusButton]).
  Timer? _okHold;
  bool _okDown = false;
  bool _okHeld = false;

  static const Duration _longOk = Duration(milliseconds: 500);

  static FocusNode? _nodeOf(NavigationButton button) =>
      button.focusNode ?? (button.navFocusNode ? homeNavBarNode : null);

  /// A library's entry takes the bar's node as it becomes the open one, and
  /// a node swapped is not told of as focus lost: the entry kept its ring
  /// with the selection long on the page.
  @override
  void didUpdateWidget(NavigationButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final node = _nodeOf(widget);
    if (identical(node, _nodeOf(oldWidget))) return;
    hasFocus = node?.hasFocus ?? false;
    if (!hasFocus) _letGoOfOk();
  }

  @override
  void dispose() {
    _okHold?.cancel();
    super.dispose();
  }

  /// With a menu to open, OK presses the entry when it comes up again, and
  /// opens the menu instead once held; the menu key opens it at once.
  /// Without one, OK is left to the ink well, which presses on the way down.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final onLongPress = widget.onLongPress;
    if (onLongPress == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.contextMenu) {
      if (event is KeyDownEvent) onLongPress();
      return KeyEventResult.handled;
    }
    if (!acceptKeys.contains(key)) return KeyEventResult.ignored;
    switch (event) {
      case KeyDownEvent():
        if (_okDown) return KeyEventResult.handled;
        _okDown = true;
        _okHeld = false;
        _okHold?.cancel();
        // The menu takes the selection with OK still down, and its release
        // with it: the press is over here, or the next one would be taken
        // for its end.
        _okHold = Timer(_longOk, () {
          _okDown = false;
          _okHeld = true;
          if (mounted) onLongPress();
        });
      case KeyUpEvent():
        if (!_okDown) return _okHeld ? KeyEventResult.handled : KeyEventResult.ignored;
        _letGoOfOk();
        widget.onPressed?.call();
      case KeyRepeatEvent():
        break;
    }
    return KeyEventResult.handled;
  }

  void _letGoOfOk() {
    _okHold?.cancel();
    _okDown = false;
  }

  /// The selection moving off the entry takes a press under way with it.
  void _onFocusChange(bool focused) {
    if (!focused) _letGoOfOk();
    setState(() => hasFocus = focused);
  }

  @override
  Widget build(BuildContext context) {
    // The entry you are on says so in the colour of its icon and its label
    // and in its filled glyph; behind them the ground is the look's quiet
    // selected fill, and a hover gives the look's wash. It used to be a
    // solid block of the primary colour with the label inverted on it, which
    // outshouted everything else on the screen.
    final look = ButtonLookData.of(context);
    final colors = Theme.of(context).colorScheme;
    final lit = hasFocus && look.focusMark == FocusMark.light;
    final restContent = look.restContent.withValues(alpha: look.restContent.a * 0.62);
    final (selectedFill, selectedContent, selectedBorder) = look.navSelected(colors);
    final foreGroundColor = lit
        ? look.focusContent
        : widget.selected
        ? selectedContent
        : onHover
        ? colors.onSurface
        : restContent;

    final glass = look.look == ButtonLook.glass;
    // Glass's open entry is its chosen pane, like a chosen chip: the brighter
    // translucent fill with a light outline, as a pill. It was the row's
    // faint grey square, which read as no glass at all.
    var backgroundColor = widget.selected ? selectedFill : Colors.transparent;
    if (lit) {
      backgroundColor = look.focusFill;
    } else if (onHover || hasFocus) {
      backgroundColor = Color.alphaBlend(look.hoverWash, backgroundColor);
    }
    // The folded side bar's entries: a 48 square round the icon - a circle in
    // the pill looks, as the bottom bar's are - rather than a row as wide as
    // the bar.
    // A side bar's entry (not the profile's or a library poster's): one
    // layout folded and open. Its icon sits in a 48 square at the same place
    // either way, the ground's left edge with it; opening the bar only
    // stretches the ground to the right to take the label. Folded, it is that
    // square alone - a circle in the pill looks, as the bottom bar's are. It
    // used to be laid out anew when the bar opened, and every icon jumped.
    final rail = widget.horizontal && widget.customIcon == null;
    final radius = glass || (rail && look.pill) ? BorderRadius.circular(999) : look.radiusFor(LookRole.nav);
    final icon = widget.selected ? widget.selectedIcon : widget.icon;

    final Widget entry = InkWell(
      focusNode: _nodeOf(widget),
      // The entry draws its own ground and focus mark; the ink well only
      // ripples, in the entry's own rounded shape - its wash used to be a
      // square under the rounded ground.
      focusColor: Colors.transparent,
      hoverColor: Colors.transparent,
      // No ripple: no other button in the app has one, and the entry's own
      // wash says it was pressed.
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      borderRadius: radius,
      onHover: (value) => setState(() => onHover = value),
      onFocusChange: _onFocusChange,
      onTap: widget.onPressed,
      onSecondaryTapDown: widget.onSecondaryTapDown,
      onLongPress: widget.onLongPress,
      // The look's focus mark, stroked round the entry (never grown: it
      // runs the width of its pane).
      child: LookFocusMark(
        visible: hasFocus,
        radius: radius,
        child: AnimatedContainer(
          duration: widget.duration,
          margin: EdgeInsets.zero,
          padding: EdgeInsets.zero,
          decoration: BoxDecoration(color: backgroundColor, borderRadius: radius),
          // Painted over, so the outline takes no room: as a border it
          // nudged the open entry's icon a pixel off its neighbours'.
          foregroundDecoration: selectedBorder != null && widget.selected && !lit
              ? BoxDecoration(borderRadius: radius, border: Border.all(color: selectedBorder))
              : null,
          child: DefaultTextStyle(
            style:
                Theme.of(context).textTheme.bodyMedium?.copyWith(color: foreGroundColor) ??
                TextStyle(color: foreGroundColor),
            child: IconTheme(
              data: IconThemeData(color: foreGroundColor, size: 24),
              child: ExcludeFocusTraversal(
                child: rail
                    ? SizedBox(
                        height: _railSide,
                        child: Row(
                          children: [
                            SizedBox.square(
                              dimension: _railSide,
                              child: Center(
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    AnimatedSwitcher(
                                      duration: widget.duration,
                                      child: KeyedSubtree(key: ValueKey(widget.selected), child: icon),
                                    ),
                                    if (widget.badge != null && !widget.expanded)
                                      Transform.translate(offset: const Offset(8, -8), child: widget.badge),
                                  ],
                                ),
                              ),
                            ),
                            if (widget.expanded)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsetsDirectional.only(end: 12),
                                  child: Row(
                                    spacing: 4,
                                    children: [
                                      if (widget.label != null)
                                        Expanded(
                                          child: Text(
                                            widget.label!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            softWrap: false,
                                          ),
                                        ),
                                      ?widget.badge,
                                      if (widget.trailing.isNotEmpty && onHover)
                                        LookMenuButton(
                                          role: LookRole.plain,
                                          size: 32,
                                          iconSize: 18,
                                          content: foreGroundColor,
                                          tooltip: context.localized.options,
                                          items: (context) => widget.trailing,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      )
                    : widget.horizontal
                    ? Padding(
                        padding: widget.customIcon != null
                            ? EdgeInsetsGeometry.zero
                            : const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
                        child: SizedBox(
                          height: widget.customIcon != null ? 60 : 35,
                          child: Row(
                            spacing: 4,
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              // Where the selected entry's accent bar used to stand: the
                              // entry's ground is its one mark now, and the room is kept so
                              // nothing in the rail moves.
                              const SizedBox(width: 6),
                              widget.customIcon ??
                                  Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      AnimatedSwitcher(
                                        duration: widget.duration,
                                        child: KeyedSubtree(key: ValueKey(widget.selected), child: icon),
                                      ),
                                      if (widget.badge != null && !widget.expanded)
                                        Transform.translate(offset: const Offset(8, -8), child: widget.badge),
                                    ],
                                  ),
                              const SizedBox(width: 6),
                              if (widget.horizontal && widget.expanded) ...[
                                if (widget.label != null)
                                  Expanded(
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(minWidth: 80),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        crossAxisAlignment: CrossAxisAlignment.center,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              widget.label!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              softWrap: false,
                                            ),
                                          ),
                                          if (widget.badge != null) widget.badge!,
                                        ],
                                      ),
                                    ),
                                  ),
                                if (widget.trailing.isNotEmpty && onHover)
                                  LookMenuButton(
                                    role: LookRole.plain,
                                    size: 32,
                                    iconSize: 18,
                                    content: foreGroundColor,
                                    tooltip: context.localized.options,
                                    items: (context) => widget.trailing,
                                  ),
                              ],
                            ],
                          ),
                        ),
                      )
                    // The bottom bar's entry: the icon in the middle of whatever
                    // box the bar gives it - a square, wherever the bar has the
                    // room - on the selected ground when it is the one you are on.
                    // (It had a dot under the icon as well, a second mark that
                    // also pushed the icon up off the bar's centre line.)
                    : Padding(
                        padding: widget.customIcon != null ? EdgeInsetsGeometry.zero : const EdgeInsets.all(8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              spacing: 8,
                              children: [
                                widget.customIcon ??
                                    Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        AnimatedSwitcher(
                                          duration: widget.duration,
                                          child: KeyedSubtree(key: ValueKey(widget.selected), child: icon),
                                        ),
                                        if (widget.badge != null && !widget.expanded)
                                          Transform.translate(offset: const Offset(8, -8), child: widget.badge),
                                      ],
                                    ),
                                if (widget.label != null && widget.horizontal && widget.expanded)
                                  Flexible(child: Text(widget.label!)),
                              ],
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );

    return Padding(
      // A side bar's entry stands in from the bar's edge as far as the folded
      // bar's circle does ((72 - 48) / 2), open or folded.
      padding: EdgeInsets.symmetric(horizontal: rail ? 12 : (widget.horizontal ? 6 : 0)),
      // Hears the keys of the ink well's own node, which never takes one
      // itself: no stop for the remote of its own.
      child: Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: _onKey, child: entry),
    );
  }
}
