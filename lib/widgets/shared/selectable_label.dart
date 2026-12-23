import 'package:flutter/material.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

/// A line of text a pointer can select and copy.
///
/// Plain text for a remote, which has nothing to select it with: a selectable
/// one is a text field underneath, and the dozen in a detail page's header
/// were a good part of what opening that page cost a television.
class SelectableLabel extends StatelessWidget {
  const SelectableLabel(this.text, {this.style, this.maxLines, super.key});

  final String text;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) => AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad
      ? Text(text, style: style, maxLines: maxLines)
      : SelectableText(text, style: style, maxLines: maxLines);
}
