import 'dart:collection';

import 'package:flutter/material.dart';

import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';

Future<List<T>> openMultiSelectOptions<T>(
  BuildContext context, {
  required String label,
  bool allowMultiSelection = false,
  bool forceAtleastOne = true,
  required List<T> selected,
  required List<T> items,
  Function(List<T> values)? onChanged,
  required Widget Function(T type, bool selected, Function onTap) itemBuilder,
}) async {
  Set<T> currentSelection = selected.toSet();
  await showAnchoredDialog(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => LookAlertDialog(
        title: Text(label),
        // The list scrolls itself, in the room under the title: wrapped in
        // the dialog's own scroll view it had no height to scroll in, and on
        // a phone on its side the rows below the fold could not be reached.
        contentScrolls: true,
        content: SizedBox(
          width: MediaQuery.sizeOf(context).width * 0.85,
          child: ListView(
            shrinkWrap: true,
            children: items.map((item) {
              bool isSelected = currentSelection.contains(item);
              return itemBuilder(
                item,
                isSelected,
                () {
                  setState(() {
                    if (allowMultiSelection) {
                      if (isSelected) {
                        if (!forceAtleastOne || currentSelection.length > 1) {
                          currentSelection.remove(item);
                        }
                      } else {
                        currentSelection.add(item);
                      }
                    } else {
                      currentSelection = {item};
                    }
                  });
                  currentSelection = SplayTreeSet.of(
                    currentSelection,
                    (a, b) => items.indexOf(a).compareTo(items.indexOf(b)),
                  );
                  onChanged?.call(currentSelection.toList());
                },
              );
            }).toList(),
          ),
        ),
      ),
    ),
  );
  return currentSelection.toList();
}
