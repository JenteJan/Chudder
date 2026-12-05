import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/media/external_urls.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';

/// Where else something can be opened, behind one button: a menu of the
/// sites (a sheet by finger or remote), each in its own colour as a dot
/// beside the name.
///
/// The look's button, sized like the buttons beside it: the action row's
/// square next to a person's favourite, and [compact] - a plain icon the
/// height of the line - at the end of a line of scores, quiet enough not to
/// compete with anything there. Not on a television, which has no browser
/// worth sending anyone to.
class LinksMenuButton extends StatelessWidget {
  final List<ExternalLink> links;
  final bool compact;

  const LinksMenuButton({required this.links, this.compact = false, super.key});

  /// The height of a line of scores, which the compact button matches.
  static const double compactSize = 28;

  @override
  Widget build(BuildContext context) {
    if (links.isEmpty || !DeviceCan.openLinks) return const SizedBox.shrink();
    return LookMenuButton(
      tooltip: context.localized.links,
      icon: const Icon(IconsaxPlusLinear.export_3),
      role: compact ? LookRole.plain : LookRole.secondary,
      size: compact ? compactSize : lookActionHeight,
      iconSize: compact ? 16 : lookActionIconSize,
      content: compact ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6) : null,
      items: (context) => [
        for (final link in links)
          ItemActionButton(
            icon: _SiteDot(site: link.site),
            label: Text(link.site == ExternalSite.other ? link.name : context.localized.openIn(link.site.label)),
            action: () => launchUrl(context, link.url),
          ),
      ],
    );
  }
}

class _SiteDot extends StatelessWidget {
  final ExternalSite site;
  const _SiteDot({required this.site});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: site == ExternalSite.other ? Theme.of(context).colorScheme.onSurfaceVariant : site.color,
        shape: BoxShape.circle,
      ),
    );
  }
}
