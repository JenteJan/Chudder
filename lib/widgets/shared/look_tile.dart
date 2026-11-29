import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';

/// What a [LookTile] draws at its end to show its state.
enum LookTileMark { none, checkbox, toggle, radio }

/// A row in a dialog, sheet or list - the [ListTile], [CheckboxListTile],
/// [SwitchListTile] and [RadioListTile] of the button looks.
///
/// The whole row is the one stop: it takes the remote's mark the look's way
/// (ring, glow or lit) where the Material tiles only took a faint wash, and
/// the checkbox, switch or radio on it is a picture of the state rather than
/// a second control the pad would have to find. Tapping either toggles.
class LookTile extends StatelessWidget {
  const LookTile({
    required this.title,
    this.leading,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapDown,
    this.selected = false,
    this.autofocus = false,
    this.focusNode,
    this.danger = false,
    this.dense = false,
    this.mark = LookTileMark.none,
    this.value,
    this.tristate = false,
    this.markLeading = false,
    this.padding,
    this.onFocusChanged,
    super.key,
  });

  /// A row with a checkbox that shows [value]; null is the tristate dash.
  const LookTile.checkbox({
    required this.title,
    required this.value,
    this.leading,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.autofocus = false,
    this.focusNode,
    this.dense = false,
    this.tristate = false,
    this.markLeading = false,
    this.padding,
    this.onFocusChanged,
    super.key,
  })  : mark = LookTileMark.checkbox,
        onLongPress = null,
        onSecondaryTapDown = null,
        danger = false;

  /// A row with a switch that shows [value].
  const LookTile.toggle({
    required this.title,
    required bool this.value,
    this.leading,
    this.subtitle,
    this.onTap,
    this.autofocus = false,
    this.focusNode,
    this.dense = false,
    this.padding,
    this.onFocusChanged,
    super.key,
  })  : mark = LookTileMark.toggle,
        trailing = null,
        selected = false,
        onLongPress = null,
        onSecondaryTapDown = null,
        tristate = false,
        markLeading = false,
        danger = false;

  /// A row with a radio that shows [value].
  const LookTile.radio({
    required this.title,
    required bool this.value,
    this.leading,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.autofocus = false,
    this.focusNode,
    this.dense = false,
    this.markLeading = true,
    this.padding,
    this.onFocusChanged,
    super.key,
  })  : mark = LookTileMark.radio,
        selected = false,
        onLongPress = null,
        onSecondaryTapDown = null,
        tristate = false,
        danger = false;

  final Widget title;
  final Widget? leading;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final void Function(TapDownDetails details)? onSecondaryTapDown;
  final bool selected;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Title and icon in the error colour: Remove, Delete.
  final bool danger;
  final bool dense;
  final LookTileMark mark;
  final bool? value;
  final bool tristate;

  /// The checkbox or radio before the title instead of after it.
  final bool markLeading;
  final EdgeInsetsGeometry? padding;
  final ValueChanged<bool>? onFocusChanged;

  Widget? _mark(BuildContext context, Color content) {
    // A picture of the state: the row is the control, so neither the pad nor
    // the pointer should find a second one inside it.
    final kind = switch (mark) {
      LookTileMark.none => null,
      LookTileMark.checkbox => LookMarkKind.checkbox,
      LookTileMark.toggle => LookMarkKind.toggle,
      LookTileMark.radio => LookMarkKind.radio,
    };
    if (kind == null) return null;
    return LookStateMark(kind: kind, value: kind == LookMarkKind.checkbox && tristate ? value : value ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = theme.colorScheme.error;
    return LookButton(
      role: LookRole.row,
      selected: selected,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTapDown: onSecondaryTapDown,
      autofocus: autofocus,
      focusNode: focusNode,
      onFocusChanged: onFocusChanged,
      content: danger ? error : null,
      // What the mark shows, said to a screen reader.
      toggled: mark == LookTileMark.toggle ? value == true : null,
      checked: mark == LookTileMark.checkbox || mark == LookTileMark.radio ? value == true : null,
      inMutuallyExclusiveGroup: mark == LookTileMark.radio,
      height: null,
      padding: padding ?? EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: dense ? 2 : 6),
      child: Builder(builder: (context) {
        // The look decides the content colour (lit rows go dark); everything
        // on the row takes it from here, the hint line a step quieter.
        final content = DefaultTextStyle.of(context).style.color ?? theme.colorScheme.onSurface;
        final control = _mark(context, content);
        // A choice row's measure ([LookRowMetrics]): 48 tall with its padding
        // (40 dense), its title in the rows' type and weight, the same gap
        // after a mark or an icon. A tile was 60 tall in bold beside the
        // 48 of a choice row, in the same list.
        final vertical = (padding ?? EdgeInsets.symmetric(vertical: dense ? 2 : 6)).vertical;
        Widget row = ConstrainedBox(
          constraints: BoxConstraints(minHeight: (dense ? 40 : 48) - vertical),
          child: Row(
            spacing: LookRowMetrics.gap,
            children: [
              if (control != null && markLeading) control,
              // The row's own colour for its glyph, the lit row's dark ink
              // included, unless the glyph brings a colour of its own.
              if (leading case final leading?) IconTheme.merge(data: IconThemeData(color: content), child: leading),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DefaultTextStyle(
                      style: theme.textTheme.bodyLarge!.copyWith(color: content, fontWeight: FontWeight.w500),
                      child: title,
                    ),
                    if (subtitle != null)
                      DefaultTextStyle(
                        style: theme.textTheme.bodyMedium!.copyWith(
                          color: content.withValues(alpha: 0.7),
                        ),
                        child: subtitle!,
                      ),
                  ],
                ),
              ),
              ?trailing,
              if (control != null && !markLeading) control,
            ],
          ),
        );
        // A row with nothing to do is dimmed once, by its button.
        return row;
      }),
    );
  }
}

/// Which picture of a state a [LookStateMark] draws.
enum LookMarkKind {
  /// One of a few, all on screen.
  radio,

  /// On or off, one of several that may all be on; null is the tristate dash.
  checkbox,

  /// A setting switched on or off.
  toggle,

  /// A tick on the chosen one only: one of many.
  check,
}

/// The state of a row - its radio, checkbox, switch or tick - drawn the same
/// size and in the same colour wherever a row carries one, as a picture: the
/// row is the control, so nothing inside it takes a tap or the remote.
///
/// [slot] square (the switch [toggleWidth] wide), the marks 20 across. On
/// is the look's accent - white in glass, the theme's primary in classic and
/// spotlight - and on a lit spotlight row the row's own dark ink; off is the
/// row's ink, quieter, and a switch's track stays visible in every look.
class LookStateMark extends StatelessWidget {
  const LookStateMark({required this.kind, required this.value, super.key});

  final LookMarkKind kind;
  final bool? value;

  /// The room a mark takes in its row.
  static const double slot = 24;
  static const double toggleWidth = 40;

  /// The colour an "on" mark takes in the current look.
  static Color onColor(BuildContext context) {
    final look = ButtonLookData.of(context);
    final scheme = Theme.of(context).colorScheme;
    // Glass: the main action's solid fill, with its dark content inside -
    // the same pair as the theme's own switches and checkboxes.
    return look.look == ButtonLook.glass ? look.primaryFill : scheme.primary;
  }

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final scheme = Theme.of(context).colorScheme;
    final ink = DefaultTextStyle.of(context).style.color ?? scheme.onSurface;
    // On a lit row the look's accent would vanish into the light fill: the
    // mark is the row's dark ink there, its inside the light.
    final lit = look.focusMark == FocusMark.light && ink == look.focusContent;
    final on = lit ? ink : onColor(context);
    final onInk = lit
        ? look.focusFill
        : look.look == ButtonLook.glass
            ? look.primaryContent
            : scheme.onPrimary;
    final off = ink.withValues(alpha: 0.6 * ink.a);
    const duration = Duration(milliseconds: 140);
    final Widget mark = switch (kind) {
      LookMarkKind.radio => AnimatedContainer(
          duration: duration,
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: value == true ? on : off, width: 2),
          ),
          alignment: Alignment.center,
          child: value == true
              ? DecoratedBox(
                  decoration: BoxDecoration(shape: BoxShape.circle, color: on),
                  child: const SizedBox.square(dimension: 10),
                )
              : null,
        ),
      LookMarkKind.checkbox => AnimatedContainer(
          duration: duration,
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(look.look == ButtonLook.classic ? 4 : 6),
            color: value == false ? Colors.transparent : on,
            border: Border.all(color: value == false ? off : on, width: 2),
          ),
          alignment: Alignment.center,
          child: value == false
              ? null
              : Icon(value == null ? Icons.remove_rounded : Icons.check_rounded, size: 16, color: onInk),
        ),
      LookMarkKind.toggle => _Toggle(value: value == true, on: on, onInk: onInk, ink: ink, duration: duration),
      LookMarkKind.check => value == true
          ? Icon(IconsaxPlusBold.tick_circle, size: 22, color: on)
          : const SizedBox.square(dimension: 22),
    };
    return ExcludeSemantics(
      child: SizedBox(
        width: kind == LookMarkKind.toggle ? toggleWidth : slot,
        height: slot,
        child: Center(child: mark),
      ),
    );
  }
}

/// A switch as a picture: a 40 x 24 track, its thumb at the start when off
/// and at the end when on. Off, the track is a faint fill of the row's ink
/// with an outline of it, so it shows on every look's surface.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.value, required this.on, required this.onInk, required this.ink, required this.duration});

  final bool value;
  final Color on;
  final Color onInk;
  final Color ink;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: duration,
      width: LookStateMark.toggleWidth,
      height: LookStateMark.slot,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(LookStateMark.slot),
        color: value ? on : ink.withValues(alpha: 0.12 * ink.a),
        border: Border.all(color: value ? on : ink.withValues(alpha: 0.55 * ink.a), width: 1.5),
      ),
      child: AnimatedAlign(
        duration: duration,
        curve: Curves.easeOut,
        alignment: value ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        child: DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, color: value ? onInk : ink.withValues(alpha: 0.75 * ink.a)),
          child: const SizedBox.square(dimension: 15),
        ),
      ),
    );
  }
}
