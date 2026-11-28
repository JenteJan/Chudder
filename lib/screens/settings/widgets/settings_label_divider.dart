import 'package:flutter/material.dart';

import 'package:chudder/widgets/shared/look_section_label.dart';

/// The heading over a group of settings: the app's one section label, so a
/// settings page heads its groups the way a sheet or dialog does.
class SettingsLabelDivider extends StatelessWidget {
  final String label;
  const SettingsLabelDivider({required this.label, super.key});

  @override
  Widget build(BuildContext context) {
    return LookSectionLabel(label, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8));
  }
}
