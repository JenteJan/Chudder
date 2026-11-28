import 'package:flutter/material.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// One chip of a [LookChoiceChips] row: a label, an optional icon, and
/// whether it is the chosen one.
class LookChip extends StatelessWidget {
  const LookChip({
    required this.label,
    this.icon,
    this.selected = false,
    this.onTap,
    this.autofocus = false,
    this.focusNode,
    this.tooltip,
    this.overMedia = false,
    this.fill,
    this.content,
    this.onFocusChanged,
    super.key,
  });

  final Widget label;

  /// Told when the remote's selection arrives or leaves, to scroll into view.
  final ValueChanged<bool>? onFocusChanged;

  /// On the playing picture: glass tints it dark underneath (see [LookButton]).
  final bool overMedia;

  /// A fill and content colour of the caller's own, for a chip whose colour
  /// means something.
  final Color? fill;
  final Color? content;
  final Widget? icon;
  final bool selected;
  final VoidCallback? onTap;
  final bool autofocus;
  final FocusNode? focusNode;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return LookButton(
      role: LookRole.chip,
      selected: selected,
      onTap: onTap,
      autofocus: autofocus,
      focusNode: focusNode,
      tooltip: tooltip,
      overMedia: overMedia,
      fill: fill,
      content: content,
      onFocusChanged: onFocusChanged,
      height: lookChipHeight,
      padding: lookChipPadding,
      child: lookChipContent(context, icon: icon, label: label),
    );
  }
}

/// The app's one row of "pick one" chips: the look's chip, 32 tall, the
/// chosen one in the look's selected colours. Wraps by default; [scrollable]
/// keeps it on one line that scrolls sideways. [leading] and [trailing] go
/// before and after the options (an extra action chip, say), in the same row
/// and spacing.
class LookChoiceChips<T> extends StatelessWidget {
  const LookChoiceChips({
    required this.options,
    required this.selected,
    required this.onSelected,
    this.icons = const {},
    this.scrollable = false,
    this.leading = const [],
    this.trailing = const [],
    this.spacing = 8,
    this.autofocusSelected = false,
    super.key,
  });

  /// Each value and its label, in order.
  final Map<T, String> options;
  final T? selected;
  final ValueChanged<T> onSelected;
  final Map<T, Widget> icons;
  final bool scrollable;
  final List<Widget> leading;
  final List<Widget> trailing;
  final double spacing;

  /// Puts the remote's focus on the chosen chip when the row appears.
  final bool autofocusSelected;

  @override
  Widget build(BuildContext context) {
    final chips = [
      ...leading,
      for (final entry in options.entries)
        LookChip(
          label: Text(entry.value),
          icon: icons[entry.key],
          selected: entry.key == selected,
          autofocus: autofocusSelected && entry.key == selected,
          onTap: () => onSelected(entry.key),
        ),
      ...trailing,
    ];
    if (!scrollable) {
      return Wrap(spacing: spacing, runSpacing: spacing, children: chips);
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(spacing: spacing, children: chips),
    );
  }
}
