import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// An icon in the same quiet fill the stream pickers wear - see [EnumBox] -
/// so a row of play, pickers and this reads as one row with one loud thing
/// in it.
class SubtleIconButton extends StatelessWidget {
  final IconData icon;
  final String? tooltip;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool autoFocus;

  const SubtleIconButton({
    required this.icon,
    this.tooltip,
    this.onTap,
    this.onLongPress,
    this.autoFocus = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    // With nothing to do (a shuffle with nothing to shuffle) the look's button
    // dims itself: it used to look exactly like the one beside it that would
    // play.
    return LookButton(
      role: LookRole.secondary,
      onTap: onTap,
      onLongPress: onLongPress,
      autofocus: autoFocus,
      tooltip: tooltip,
      // Square, and the height of everything else in the action row on
      // every layout. See [OverviewHeader].
      height: lookActionHeight,
      width: lookActionHeight,
      padding: EdgeInsets.zero,
      onFocusChanged: (value) {
        if (value) context.ensureVisible(alignment: 1.0);
      },
      child: Icon(icon, size: lookActionIconSize),
    );
  }
}
