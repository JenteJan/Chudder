import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

/// The measure every row of a picker or a dialog list is drawn to - a choice
/// ([LookChoiceRow]) or a thing to do ([LookActionRow]) - so a list of tracks
/// in the player, the languages in a dialog and the profiles in the settings
/// are the same rows at the same height.
abstract final class LookRowMetrics {
  /// Round the row, inside the list: the room the look's focus mark has.
  static const EdgeInsets inset = EdgeInsets.symmetric(horizontal: 12, vertical: 2);

  /// Inside the row, round its words.
  static const EdgeInsets padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

  /// The least a row's words stand in, so one line is 48 tall with [padding].
  static const double minHeight = 32;

  /// The slot at the start of a row, for its mark or its icon, so the words
  /// of a choice and an action under it start in one line.
  static const double leadingWidth = LookStateMark.slot;
  static const double iconSize = 20;
  static const double gap = 14;
}

/// The quieter shade of a row's own colour, for the line under its title, a
/// value or an icon: on a lit spotlight row the row's dark ink, a step down.
Color lookRowQuiet(BuildContext context) {
  final ink = DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.onSurface;
  return ink.withValues(alpha: 0.65 * ink.a);
}

/// A row's title and the quieter line under it, in the row's own colour.
class LookRowText extends StatelessWidget {
  const LookRowText({required this.title, this.subtitle, this.subtitleLines = 2, super.key});

  final String title;
  final String? subtitle;
  final int subtitleLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = DefaultTextStyle.of(context).style.color ?? theme.colorScheme.onSurface;
    final line = subtitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.textTheme.bodyLarge?.copyWith(color: ink, fontWeight: FontWeight.w500),
        ),
        if (line != null && line.isNotEmpty)
          Text(
            line,
            maxLines: subtitleLines,
            overflow: TextOverflow.ellipsis,
            // 13: the quiet line of a row is still read, from a sofa too.
            style: theme.textTheme.bodySmall?.copyWith(fontSize: 13, color: lookRowQuiet(context)),
          ),
      ],
    );
  }
}

/// What a [LookChoiceRow] draws at its start to say it is the chosen one.
enum LookChoiceMark {
  /// A radio, filled on the chosen row: one of a few, all on screen.
  radio,

  /// A tick on the chosen row only: one of many (languages), or the one that
  /// is (this device, the profile it follows).
  check,

  /// A box, ticked on every chosen row, with a dash where it is so of part of
  /// what is asked about: any number of them.
  checkbox,

  /// Nothing; the selected fill alone says it.
  none,
}

/// Opens the menu inside [key] - a [PopupMenuButton], an [IconButton] or a
/// look button that opens one - whichever kind it is. For a row whose menu
/// sits beside it, so holding the row (a long press, or OK held on a remote)
/// opens the menu too. Resolves with whether there was one to open.
bool openMenuIn(GlobalKey key) {
  final menuContext = key.currentContext;
  if (menuContext == null) return false;
  var opened = false;
  void visit(Element element) {
    if (opened) return;
    if (element is StatefulElement && element.state is PopupMenuButtonState) {
      (element.state as PopupMenuButtonState).showButtonMenu();
      opened = true;
      return;
    }
    switch (element.widget) {
      case IconButton(:final onPressed?):
        onPressed();
        opened = true;
        return;
      case LookButton(:final onTap?):
        onTap();
        opened = true;
        return;
      case FocusButton(:final onTap?):
        onTap();
        opened = true;
        return;
    }
    element.visitChildElements(visit);
  }

  // [key] sits on the subtree round the menu (a KeyedSubtree), never on the
  // button itself: the search starts at its children.
  (menuContext as Element).visitChildElements(visit);
  return opened;
}

/// One choice in a list of them - a track, a speed, a language, a profile:
/// its mark, its name, a quieter line under it and small [tags] (SDH,
/// DEFAULT). The chosen one is drawn as every selected row in the app is,
/// with the look's selected fill and nothing of its own.
///
/// [menu] is the row's own menu, a stop of its own beside it rather than in
/// it: inside, it shared the row's box and right from the row found nothing.
/// Holding the row - a long press, or OK held on a remote - opens it too.
///
/// Left to itself ([autofocus] null) only a remote lands on the chosen row
/// when the list opens; under a mouse it would wear the focus mark on top of
/// its fill and shine brighter than any selected row elsewhere.
class LookChoiceRow extends StatefulWidget {
  const LookChoiceRow({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.tags = const [],
    this.partly = false,
    this.mark = LookChoiceMark.radio,
    this.trailing,
    this.menu,
    this.autofocus,
    this.focusNode,
    this.subtitleLines = 2,
    super.key,
  });

  final String title;
  final String? subtitle;
  final List<String> tags;
  final bool selected;

  /// With [LookChoiceMark.checkbox], not [selected]: chosen for some.
  final bool partly;
  final VoidCallback? onTap;
  final LookChoiceMark mark;

  /// At the end of the row, part of it (a language's code).
  final Widget? trailing;

  /// Beside the row, its own stop: the row's menu.
  final Widget? menu;

  /// Null lands a remote on the chosen row; true or false decide it.
  final bool? autofocus;
  final FocusNode? focusNode;
  final int subtitleLines;

  @override
  State<LookChoiceRow> createState() => _LookChoiceRowState();
}

class _LookChoiceRowState extends State<LookChoiceRow> {
  // Kept across rebuilds, so a remote's focus on the menu survives the list
  // changing under it.
  final GlobalKey _menuKey = GlobalKey();

  // The app's one radio and tick, the same as a [LookTile]'s: the look's
  // accent when on, the row's ink on a lit row.
  Widget? _mark() => switch (widget.mark) {
    LookChoiceMark.radio => LookStateMark(kind: LookMarkKind.radio, value: widget.selected),
    LookChoiceMark.check => LookStateMark(kind: LookMarkKind.check, value: widget.selected),
    LookChoiceMark.checkbox => LookStateMark(
      kind: LookMarkKind.checkbox,
      value: widget.selected ? true : (widget.partly ? null : false),
    ),
    LookChoiceMark.none => null,
  };

  @override
  Widget build(BuildContext context) {
    final menu = widget.menu;
    final autofocus =
        widget.autofocus ?? (widget.selected && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad);
    final row = LookButton(
      role: LookRole.row,
      selected: widget.selected,
      onTap: widget.onTap,
      onLongPress: menu == null ? null : () => openMenuIn(_menuKey),
      autofocus: autofocus,
      focusNode: widget.focusNode,
      height: null,
      padding: LookRowMetrics.padding,
      // The look gives the row its colour - dark content on a lit spotlight
      // row - and the mark and words take theirs from it.
      child: Builder(
        builder: (context) {
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: LookRowMetrics.minHeight),
            child: Row(
              spacing: LookRowMetrics.gap,
              children: [
                if (widget.mark != LookChoiceMark.none) SizedBox(width: LookRowMetrics.leadingWidth, child: _mark()),
                Expanded(
                  child: LookRowText(
                    title: widget.title,
                    subtitle: widget.subtitle,
                    subtitleLines: widget.subtitleLines,
                  ),
                ),
                for (final tag in widget.tags) LookRowTag(tag),
                if (widget.trailing case final trailing?)
                  DefaultTextStyle.merge(
                    style: TextStyle(color: lookRowQuiet(context)),
                    child: ExcludeFocus(child: trailing),
                  ),
              ],
            ),
          );
        },
      ),
    );
    return Padding(
      padding: LookRowMetrics.inset,
      child: menu == null
          ? row
          : Row(
              children: [
                Expanded(child: row),
                KeyedSubtree(key: _menuKey, child: menu),
              ],
            ),
    );
  }
}

/// A small tag at the end of a row: SDH, FORCED, EXTERNAL, DEFAULT.
class LookRowTag extends StatelessWidget {
  const LookRowTag(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final look = ButtonLookData.of(context);
    // On a lit spotlight row the tag is the row's dark ink on a faint wash of
    // it; elsewhere the theme's quiet chip.
    final lit = look.focusMark == FocusMark.light && DefaultTextStyle.of(context).style.color == look.focusContent;
    final ink = DefaultTextStyle.of(context).style.color ?? colors.onSurface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: lit ? ink.withValues(alpha: 0.10) : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: lit ? ink : colors.onSurfaceVariant,
        ),
      ),
    );
  }
}
