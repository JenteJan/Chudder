import 'package:flutter/material.dart';

import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';

/// A genre, studio or tag: something to pick, so the look's chip.
class ChipButton extends StatelessWidget {
  final String label;
  final Function()? onPressed;

  /// A small mark before the label, for a chip that is not a genre.
  final IconData? icon;
  const ChipButton({required this.label, this.onPressed, this.icon, super.key});

  @override
  Widget build(BuildContext context) {
    // No margin of its own: the row it sits in spaces it as the buttons
    // under it are spaced. The 4 px the card it used to sit in needed set the
    // first chip in from the page's edge and doubled the gap between chips.
    //
    // To the page's focus line like every other button; without this a chip
    // stayed wherever the last move had left the page.
    return LookChip(
      onTap: onPressed,
      onFocusChanged: (focused) {
        if (focused) context.ensureVisible();
      },
      icon: icon == null ? null : Icon(icon),
      label: Text(label),
    );
  }
}
