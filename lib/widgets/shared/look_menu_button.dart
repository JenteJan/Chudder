import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// An icon button in the look that opens a list of [ItemAction]s - the ⋯ of
/// a row, the links of a page - the way every picker does ([showItemActions]):
/// a menu under it with a mouse, the app's sheet with a finger or a remote.
///
/// Square at [size] (the action row's height by default, the same button as
/// a [SelectableIconButton] beside it). It replaces the bare
/// [PopupMenuButton]s, which had no focus mark a remote could see.
class LookMenuButton extends StatelessWidget {
  const LookMenuButton({
    required this.items,
    this.icon,
    this.tooltip,
    this.role = LookRole.secondary,
    this.size = lookActionHeight,
    this.iconSize = lookActionIconSize,
    this.useIcons = true,
    this.autofocus = false,
    this.focusNode,
    this.overMedia = false,
    this.content,
    super.key,
  });

  /// What it offers, built when it is pressed so they are never stale.
  final List<ItemAction> Function(BuildContext context) items;

  /// The ⋯ when left out.
  final Widget? icon;

  /// "More options" when left out.
  final String? tooltip;
  final LookRole role;
  final double size;
  final double iconSize;

  /// Whether the entries' icons are shown in the menu or sheet.
  final bool useIcons;
  final bool autofocus;
  final FocusNode? focusNode;
  final bool overMedia;

  /// A colour of the icon's own at rest.
  final Color? content;

  @override
  Widget build(BuildContext context) {
    return LookButton(
      role: role,
      tooltip: tooltip ?? context.localized.moreOptions,
      autofocus: autofocus,
      focusNode: focusNode,
      overMedia: overMedia,
      content: content,
      width: size,
      height: size,
      padding: EdgeInsets.zero,
      onTap: () {
        final list = items(context);
        if (list.isEmpty) return;
        // Its name heads the sheet a finger or a remote gets: a sheet of
        // actions with no title was a bare band over its first row.
        showItemActions(context, list, useIcons: useIcons, title: tooltip ?? context.localized.moreOptions);
      },
      child: IconTheme.merge(
        data: IconThemeData(size: iconSize),
        child: icon ?? const Icon(IconsaxPlusLinear.more),
      ),
    );
  }
}
