import 'package:flutter/material.dart';

import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

bool isEditableTextFocused() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null) return false;
  final ctx = focus.context;
  if (ctx == null) return false;

  if (ctx.widget is EditableText) return true;
  return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// Takes the selection out of the text field that holds it, and leaves it on
/// the page.
///
/// On a remote it goes to the stop the field is reached by - a field on a pad
/// is a wrapper around the text (see OutlinedTextField) - so the arrows carry
/// on from the field rather than from nowhere. Only a stop of its own, not a
/// row or a page around it, which would hand it on to a child of its choice.
/// With a pointer the field is simply let go of: its wrapper gives the text
/// straight back to a pointer.
void leaveEditableText(BuildContext context) {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null) return;
  if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) {
    for (var node = focus.parent; node != null && node is! FocusScopeNode; node = node.parent) {
      if (node.canRequestFocus && !node.skipTraversal && node.traversalDescendants.isEmpty) {
        node.requestFocus();
        return;
      }
    }
  }
  focus.unfocus();
}
