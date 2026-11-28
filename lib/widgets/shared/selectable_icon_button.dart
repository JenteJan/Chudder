import 'dart:async';
import 'dart:developer';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
class SelectableIconButton extends ConsumerStatefulWidget {
  final FutureOr<void>? Function()? onPressed;
  final String? label;

  /// What the tooltip says when the button carries no visible [label].
  final String? tooltip;
  final IconData? icon;

  /// A glyph that is not an [IconData] - the Chudder play wedge - in place
  /// of [icon], drawn at the same size.
  final Widget? iconWidget;
  final IconData? selectedIcon;
  final bool selected;
  final Color? backgroundColor;
  final Color? iconColor;
  final bool refreshOnEnd;
  final bool autofocus;
  const SelectableIconButton({
    required this.onPressed,
    this.selected = false,
    this.icon,
    this.iconWidget,
    this.selectedIcon,
    this.label,
    this.tooltip,
    this.backgroundColor,
    this.iconColor,
    this.refreshOnEnd = true,
    this.autofocus = false,
    super.key,
  }) : assert(icon != null || iconWidget != null);

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _SelectableIconButtonState();
}

class _SelectableIconButtonState extends ConsumerState<SelectableIconButton> {
  bool loading = false;

  /// What reads on a fill of the caller's own when no content colour came
  /// with it: the look's selected content belongs to the look's selected
  /// fill, and on the person page's red it was pink on red. A see-through
  /// fill is judged over the page under it.
  static Color _onFill(BuildContext context, Color fill) {
    final solid = Color.alphaBlend(fill, Theme.of(context).colorScheme.surface);
    return ThemeData.estimateBrightnessForColor(solid) == Brightness.dark ? Colors.white : Colors.black;
  }

  @override
  Widget build(BuildContext context) {
    const duration = Duration(milliseconds: 250);
    const iconSize = lookActionIconSize;
    final look = ButtonLookData.of(context);
    final enabled = widget.onPressed != null;
    // A secondary control in the look; switched on it takes the look's
    // selected colours - the album's play is "on" only to stand out as the
    // page's main action - and a colour of the caller's (the person page's
    // red favourite) wins over both.
    final fill = widget.backgroundColor ?? (widget.selected ? look.selectedFill : null);
    final given = widget.backgroundColor;
    final content =
        widget.iconColor ?? (given != null ? _onFill(context, given) : (widget.selected ? look.selectedContent : null));
    // Dimmed by the look's button itself when there is nothing to do.
    return LookButton(
      role: LookRole.secondary,
      autofocus: widget.autofocus,
      tooltip: widget.tooltip ?? widget.label,
      fill: fill,
      content: content,
      // The action row's height, and square for an icon alone: the same
      // button as the favourite / more beside a film's play button
      // ([SubtleIconButton]). It was a 64-wide elevated button 44 tall.
      height: lookActionHeight,
      minWidth: lookActionHeight,
      padding: EdgeInsets.symmetric(horizontal: widget.label != null ? 16 : 0),
      onFocusChanged: (value) {
        if (value) {
          context.ensureVisible(
            alignment: 1.0,
          );
        }
      },
      // Still pressable while its action runs, so the selection stays on
      // it: a button that drops its tap drops out of the focus tree too,
      // and the remote's selection went with it.
      onTap: !enabled
          ? null
          : () async {
              if (loading) return;
              setState(() => loading = true);
              try {
                if (widget.onPressed != null) {
                  await widget.onPressed!();
                }
              } catch (e) {
                log(e.toString());
              } finally {
                if (context.mounted && widget.refreshOnEnd) await context.refreshData();
                if (mounted) setState(() => loading = false);
              }
            },
      child: Builder(builder: (context) {
        final color = IconTheme.of(context).color;
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            AnimatedFadeSize(
              duration: duration,
              child: loading
                  ? Opacity(
                      opacity: 0.75,
                      child: SizedBox(
                        width: iconSize,
                        height: iconSize,
                        child: LookSpinner(color: color),
                      ),
                    )
                  : !widget.selected || widget.selectedIcon == null
                      // Full strength off as well as on: dimmed off, a row's
                      // favourite and watched stood fainter than the ⋯
                      // beside them (which has no on), and the row read as
                      // two colours. The outline against the filled glyph
                      // says which it is.
                      ? KeyedSubtree(
                          key: const Key("selected-off"),
                          child: IconTheme.merge(
                            data: const IconThemeData(size: iconSize),
                            child: widget.iconWidget ?? Icon(widget.icon, size: iconSize),
                          ),
                        )
                      : Icon(
                          key: const Key("selected-on"),
                          widget.selectedIcon,
                          size: iconSize,
                        ),
            ),
            if (widget.label != null) ...{
              Text(
                widget.label.toString(),
              ),
            },
          ],
        );
      }),
    );
  }
}
