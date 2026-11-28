import 'package:flutter/material.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/media/external_urls.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// A button in the look that opens [url] in the browser (through [launchUrl],
/// which refuses anything but a web address): an icon, a label, or both.
///
/// The one link button: the about page's socials, the update's downloads, a
/// metadata link, the sign-in page's "open Quick Connect". [stacked] puts the
/// icon above the label, for a tile.
class LookLinkButton extends StatelessWidget {
  const LookLinkButton({
    required this.url,
    this.label,
    this.icon,
    this.role = LookRole.secondary,
    this.tooltip,
    this.stacked = false,
    this.height = lookActionHeight,
    this.width,
    this.minWidth,
    this.padding,
    this.autofocus = false,
    this.onOpened,
    super.key,
  }) : assert(label != null || icon != null, 'A link button needs a label or an icon');

  final String url;
  final String? label;
  final Widget? icon;
  final LookRole role;
  final String? tooltip;
  final bool stacked;

  /// Null hugs the content.
  final double? height;
  final double? width;
  final double? minWidth;

  /// Null is 16 a side with a label, none for an icon alone.
  final EdgeInsetsGeometry? padding;
  final bool autofocus;

  /// After the link was handed to the browser.
  final VoidCallback? onOpened;

  @override
  Widget build(BuildContext context) {
    final text = label == null ? null : Text(label!, maxLines: 1, overflow: TextOverflow.ellipsis);
    final Widget child = switch ((icon, text)) {
      (final Widget icon, null) => icon,
      (null, final Widget text) => text,
      (final Widget icon, final Widget text) when stacked => Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          icon,
          Flexible(child: text),
        ],
      ),
      (final Widget icon, final Widget text) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          icon,
          Flexible(child: text),
        ],
      ),
      _ => const SizedBox.shrink(),
    };
    return LookButton(
      role: role,
      tooltip: tooltip,
      autofocus: autofocus,
      height: height,
      width: width,
      minWidth: minWidth ?? (label == null ? height : null),
      padding:
          padding ??
          (label == null
              ? EdgeInsets.zero
              : stacked
              ? const EdgeInsets.all(12)
              : const EdgeInsets.symmetric(horizontal: 16)),
      onTap: () async {
        await launchUrl(context, url);
        onOpened?.call();
      },
      child: IconTheme.merge(
        data: const IconThemeData(size: lookActionIconSize),
        child: child,
      ),
    );
  }
}
