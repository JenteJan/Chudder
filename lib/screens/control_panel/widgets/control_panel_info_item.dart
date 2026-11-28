import 'package:flutter/material.dart';

/// A label and its value on one line: the value plain text at the right, in
/// even-width figures. A filled badge round every value made a dozen accent
/// chips on the dashboard, louder than its actions.
class ControlPanelInfoItem extends StatelessWidget {
  final Widget? icon;
  final String label;
  final String info;
  const ControlPanelInfoItem({
    super.key,
    this.icon,
    required this.label,
    required this.info,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      spacing: 12,
      children: [
        ?icon,
        // Both give way, ellipsed: a long server name on a phone ran the
        // row past its edge. The value sits at the right.
        Expanded(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
          child: Text(
            info,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.8),
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
