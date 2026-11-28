import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';

/// Something to do from a list - a page to open, a setting with its value, a
/// fix to run - in the same shape and at the same height as the choices of a
/// [LookChoiceRow] above or below it.
///
/// [leading] goes in the slot the choices keep for their mark, so the words
/// line up. [value] is the setting's current value at the end; [trailing]
/// takes its place for a switch or a checkbox, which is a picture of the
/// state and never a stop of its own - the row is. [beside] is a stop of its
/// own next to the row (debanding's "?", a remembered choice's remove): right
/// from the row lands on it. [chevron] marks a row that opens another page.
class LookActionRow extends StatelessWidget {
  const LookActionRow({
    required this.title,
    required this.onTap,
    this.leading,
    this.subtitle,
    this.value,
    this.trailing,
    this.beside,
    this.chevron = false,
    this.danger = false,
    this.autofocus = false,
    this.focusNode,
    this.onLongPress,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final String? value;
  final Widget? trailing;
  final Widget? beside;
  final bool chevron;

  /// Title and icon in the error colour: remove, delete.
  final bool danger;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool autofocus;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final row = LookButton(
      role: LookRole.row,
      onTap: onTap,
      onLongPress: onLongPress,
      autofocus: autofocus,
      focusNode: focusNode,
      content: danger ? theme.colorScheme.error : null,
      height: null,
      padding: LookRowMetrics.padding,
      child: Builder(
        builder: (context) {
          final quiet = lookRowQuiet(context);
          // On a lit row (spotlight) the leading glyph takes the row's own
          // dark ink, whole: a quiet or tinted one faded into the light fill.
          final look = ButtonLookData.of(context);
          final ink = DefaultTextStyle.of(context).style.color;
          final lit = look.focusMark == FocusMark.light && ink == look.focusContent;
          final shown = value;
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: LookRowMetrics.minHeight),
            child: Row(
              spacing: LookRowMetrics.gap,
              children: [
                if (leading case final leading?)
                  SizedBox(
                    width: LookRowMetrics.leadingWidth,
                    child: IconTheme.merge(
                      data: IconThemeData(size: LookRowMetrics.iconSize, color: lit ? ink : (danger ? null : quiet)),
                      child: Center(child: leading),
                    ),
                  ),
                Expanded(
                  child: LookRowText(title: title, subtitle: subtitle),
                ),
                if (trailing case final trailing?)
                  ExcludeFocus(child: trailing)
                else if (shown != null && shown.isNotEmpty)
                  // Capped rather than flexed: a flexed value took half the
                  // row whatever its length, and a title next to a short
                  // value broke onto two lines.
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Text(
                      shown,
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: quiet),
                    ),
                  ),
                if (chevron) Icon(IconsaxPlusLinear.arrow_right_3, size: 18, color: quiet),
              ],
            ),
          );
        },
      ),
    );
    return Padding(
      padding: LookRowMetrics.inset,
      child: beside == null
          ? row
          : Row(
              children: [
                Expanded(child: row),
                Padding(padding: const EdgeInsets.only(left: 4), child: beside!),
              ],
            ),
    );
  }
}
