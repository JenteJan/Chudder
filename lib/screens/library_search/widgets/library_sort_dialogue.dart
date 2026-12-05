import 'package:flutter/material.dart';

import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';

Future<(SortingOptions? sortOptions, SortingOrder? sortingOrder)?> openSortByDialogue(
  BuildContext context, {
  required (SortingOptions sortOptions, SortingOrder sortingOrder) options,
  required LibrarySearchNotifier libraryProvider,
  required Key uniqueKey,
}) async {
  SortingOptions? newSortingOptions = options.$1;
  SortingOrder? newSortOrder = options.$2;
  // By the button it came from, with a pointer: a picker, not a decision.
  await showAnchoredDialog(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, state) {
          // The dialog's title in every panel's type and the second group
          // under the app's section label: two light headings inside the
          // list were a second title system.
          return LookAlertDialog(
            title: Text(context.localized.sortBy),
            contentScrolls: true,
            contentPadding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            content: ListView(
              shrinkWrap: true,
              children: [
                ...SortingOptions.byUse.map(
                  (e) => _CheckBoxListItem(
                    value: e,
                    current: newSortingOptions,
                    onSelected: (value) => state(() => newSortingOptions = e),
                    title: Text(e.label(context)),
                  ),
                ),
                LookSectionLabel(context.localized.sortOrder, padding: const EdgeInsets.fromLTRB(12, 20, 12, 6)),
                ...SortingOrder.values.map(
                  (e) => _CheckBoxListItem(
                    value: e,
                    current: newSortOrder,
                    onSelected: (value) => state(() => newSortOrder = e),
                    title: Text(e.label(context)),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
  if (newSortingOptions == null && newSortOrder == null) {
    return null;
  } else {
    return (newSortingOptions, newSortOrder);
  }
}

class _CheckBoxListItem<T> extends StatelessWidget {
  final T value;
  final T current;
  final Widget? title;
  final Function(T selected) onSelected;
  const _CheckBoxListItem({
    required this.value,
    required this.current,
    required this.onSelected,
    this.title,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return LookTile.radio(
      value: current == value,
      markLeading: false,
      onFocusChanged: (focused) {
        if (focused) {
          context.ensureVisible();
        }
      },
      onTap: () => onSelected(value),
      title: title ?? const SizedBox.shrink(),
    );
  }
}
