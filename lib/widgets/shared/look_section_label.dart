import 'package:flutter/material.dart';

/// The app's one section heading inside a sheet, dialog or settings page: the
/// title in bold primary, with an optional quieter line under it. [padding]
/// defaults to the sheet rows' inset, so it lines up with the rows below.
class LookSectionLabel extends StatelessWidget {
  const LookSectionLabel(
    this.text, {
    this.description,
    this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 6),
    this.trailing,
    this.large = false,
    super.key,
  });

  /// The bigger heading over a page's rows (a home row's title), in
  /// titleLarge; the default is the small one inside sheets and dialogs.
  final bool large;

  final String text;
  final String? description;
  final EdgeInsets padding;

  /// Something small at the end of the line, like a count or an action.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = Text(
      text,
      style: (large ? theme.textTheme.titleLarge : theme.textTheme.labelLarge)?.copyWith(
        fontWeight: FontWeight.w700,
        color: large ? theme.colorScheme.onSurface : theme.colorScheme.primary,
      ),
    );
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          if (trailing == null)
            title
          else
            Row(
              children: [
                Expanded(child: title),
                trailing!,
              ],
            ),
          if (description != null)
            Text(description!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}
