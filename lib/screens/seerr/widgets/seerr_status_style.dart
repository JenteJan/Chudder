import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/theme/button_look.dart';

/// How a Seerr status is drawn in the chosen look.
///
/// The statuses carry stock Material colours (orange, blue, green), which
/// were painted as solid slabs with white words: loud against the app's dark
/// palette and the same in every look. Here each keeps its hue, softened and
/// set as a tinted fill with its own lighter tone for the words - readable
/// over a poster, and in glass a see-through tint with a hairline, as every
/// other glass control is.
({Color fill, Color content, Color? border}) seerrStatusColors(BuildContext context, Color status) {
  final colors = Theme.of(context).colorScheme;
  final dark = colors.brightness == Brightness.dark;
  final hsl = HSLColor.fromColor(status);
  final hue = hsl.withSaturation((hsl.saturation * 0.75).clamp(0.0, 1.0));
  final content = hue.withLightness(dark ? 0.78 : 0.30).toColor();
  final tint = hue.withLightness(dark ? 0.45 : 0.55).toColor();
  final glass = ButtonLookData.of(context).look == ButtonLook.glass;
  if (glass) {
    // Glass's fill is a dark tint in either theme, so its words are the
    // light tone in either: a light theme's dark tone vanished into it.
    final onTint = hue.withLightness(0.78).toColor();
    return (
      fill: Color.alphaBlend(tint.withValues(alpha: 0.32), Colors.black.withValues(alpha: 0.45)),
      content: onTint,
      border: onTint.withValues(alpha: 0.35),
    );
  }
  // Solid enough to read over any artwork: the tint over the page's own
  // surface rather than over the picture.
  return (
    fill: Color.alphaBlend(tint.withValues(alpha: 0.30), colors.surfaceContainerHigh.withValues(alpha: 0.94)),
    content: content,
    border: null,
  );
}

/// The glyph for a poster's status in its corner, so the corner says what
/// it means without the words: a clock while it waits, a tick once it is
/// there. (It was a minus for everything but "available".)
IconData seerrStatusIcon(SeerrDashboardPosterModel poster) {
  switch (poster.requestStatus) {
    case SeerrRequestStatus.declined:
      return IconsaxPlusLinear.close_circle;
    case SeerrRequestStatus.failed:
      return IconsaxPlusLinear.warning_2;
    default:
      break;
  }
  return switch (poster.mediaStatus) {
    SeerrMediaStatus.available => IconsaxPlusLinear.tick_circle,
    SeerrMediaStatus.partiallyAvailable => IconsaxPlusLinear.tick_square,
    SeerrMediaStatus.processing => IconsaxPlusLinear.import_1,
    SeerrMediaStatus.blacklisted => IconsaxPlusLinear.slash,
    SeerrMediaStatus.deleted => IconsaxPlusLinear.trash,
    _ => switch (poster.requestStatus) {
      SeerrRequestStatus.approved || SeerrRequestStatus.completed => IconsaxPlusLinear.like_1,
      _ => IconsaxPlusLinear.clock,
    },
  };
}

/// A status as a small pill: its words, or just its glyph in a poster's
/// corner (with the words as the tooltip).
class SeerrStatusBadge extends StatelessWidget {
  const SeerrStatusBadge({required this.color, this.label, this.icon, this.tooltip, super.key});

  final Color color;
  final String? label;
  final IconData? icon;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final style = seerrStatusColors(context, color);
    Widget badge = Container(
      padding: label == null ? const EdgeInsets.all(5) : const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: style.fill,
        borderRadius: BorderRadius.circular(8),
        border: style.border == null ? null : Border.all(color: style.border!),
      ),
      child: label == null
          // Big enough to read on a poster: at 16 it was a speck.
          ? Icon(icon, size: 20, color: style.content)
          : Text(
              label!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.labelLarge?.copyWith(color: style.content, fontWeight: FontWeight.w600),
            ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) badge = Tooltip(message: tooltip!, child: badge);
    return badge;
  }
}
