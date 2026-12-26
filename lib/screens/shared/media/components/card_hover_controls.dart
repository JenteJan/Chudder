import 'package:flutter/material.dart';

import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/picture_arrow_button.dart';

/// The round play button that comes up in the middle of a hovered card.
///
/// One for every card that has one - posters, episode stills - where each
/// used to be its own tonal icon button. The card holds the selection
/// (its [FocusButton] lets nothing inside take it), so this is the mouse's
/// alone.
class CardHoverPlay extends StatelessWidget {
  final VoidCallback? onPressed;
  final String? tooltip;

  /// The play glyph's size; the button is this plus its padding.
  final double iconSize;

  const CardHoverPlay({required this.onPressed, this.tooltip, this.iconSize = 32, super.key});

  @override
  Widget build(BuildContext context) {
    final size = iconSize + 16;
    final colors = mainOnBarePicture(context);
    return LookButton(
      role: LookRole.primary,
      overMedia: true,
      fill: colors.fill,
      content: colors.content,
      border: colors.border,
      onTap: onPressed,
      tooltip: tooltip,
      width: size,
      height: size,
      padding: EdgeInsets.zero,
      // Only Play is round.
      radius: BorderRadius.circular(size / 2),
      child: ChudderPlayIcon(size: iconSize),
    );
  }
}

/// The ⋯ in a hovered card's corner: white on the picture, a wash under the
/// mouse, as plain controls over a picture are in every look.
class CardHoverOptions extends StatelessWidget {
  final VoidCallback? onPressed;
  final IconData icon;

  const CardHoverOptions({required this.onPressed, this.icon = Icons.more_vert, super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: LookButton(
        role: LookRole.plain,
        overMedia: true,
        onTap: onPressed,
        tooltip: context.localized.options,
        width: 40,
        height: 40,
        padding: EdgeInsets.zero,
        child: Icon(icon),
      ),
    );
  }
}
