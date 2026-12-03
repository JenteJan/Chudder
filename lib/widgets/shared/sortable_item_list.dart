import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

class SortableItemList<T> extends StatelessWidget {
  final T? selected;
  final List<T> items;
  final List<T>? included;
  final Function(T item) itemBuilder;
  final Function(List<T> items)? onReorder;
  final Function(List<T> items) onIncludeChange;
  final double? maxHeight;
  const SortableItemList({
    this.selected,
    required this.items,
    this.included,
    required this.itemBuilder,
    this.onReorder,
    required this.onIncludeChange,
    this.maxHeight,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final bigDragHandles = AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer;
    final list = ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      onReorderItem: (oldIndex, newIndex) {
        onReorder?.call(items.moved(oldIndex, newIndex));
      },
      buildDefaultDragHandles: false,
      itemBuilder: (context, index) {
        final item = items[index];
        return ReorderableDragStartListener(
          key: ValueKey(item),
          index: index,
          enabled: onReorder != null && bigDragHandles,
          // Into view when a remote selects anything on the row, as every
          // settings row does: the checkboxes scrolled off the page's top
          // with the selection on them.
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) {
              if (focused) {
                Scrollable.ensureVisible(context,
                    duration: const Duration(milliseconds: 200),
                    alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
                Scrollable.ensureVisible(context,
                    duration: const Duration(milliseconds: 200),
                    alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
              }
            },
            child: MouseRegion(
            cursor: bigDragHandles ? SystemMouseCursors.grab : SystemMouseCursors.basic,
            // The measure of every list row ([LookRowMetrics]): inset from
            // the panel's edge, 48 tall, the words where a choice row's start
            // - the checkbox in the slot a choice keeps for its mark.
            child: Padding(
              padding: LookRowMetrics.inset,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: LookRowMetrics.minHeight + 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: included != null ? LookRowMetrics.gap - 8 : 0,
                  children: [
                    if (included == null) SizedBox(width: LookRowMetrics.padding.left),
                    if (included != null)
                      // The look's own checkbox, a stop of its own with the
                      // look's focus mark, centred on a choice row's mark.
                      Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: LookRowMetrics.padding.left + LookRowMetrics.leadingWidth / 2 - 20,
                        ),
                        child: LookButton(
                          role: LookRole.plain,
                          width: 40,
                          height: 40,
                          padding: EdgeInsets.zero,
                          radius: BorderRadius.circular(40),
                          onTap: () {
                            final updatedIncluded = List<T>.from(included ?? []);
                            if (!updatedIncluded.remove(item)) updatedIncluded.add(item);
                            onIncludeChange(updatedIncluded);
                          },
                          child: LookStateMark(kind: LookMarkKind.checkbox, value: included?.contains(item) ?? false),
                        ),
                      ),
                    Expanded(child: itemBuilder(item)),
                    if (items.length > 1 && onReorder != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Both arrows stay pressable at the list's ends: a
                          // disabled button drops the remote's focus, so the
                          // end is guarded here instead.
                          LookIconButton(
                            onTap: () {
                              if (index <= 0) return;
                              final updatedList = List<T>.from(items);
                              final temp = updatedList[index - 1];
                              updatedList[index - 1] = updatedList[index];
                              updatedList[index] = temp;
                              onReorder?.call(updatedList);
                            },
                            // The line chevrons of the app's icon set, not
                            // filled triangles from another family.
                            icon: const Icon(IconsaxPlusLinear.arrow_up_2),
                          ),
                          LookIconButton(
                            onTap: () {
                              if (index >= items.length - 1) return;
                              final updatedList = List<T>.from(items);
                              final temp = updatedList[index + 1];
                              updatedList[index + 1] = updatedList[index];
                              updatedList[index] = temp;
                              onReorder?.call(updatedList);
                            },
                            icon: const Icon(IconsaxPlusLinear.arrow_down_1),
                          ),
                          ReorderableDragStartListener(
                            index: index,
                            enabled: !bigDragHandles,
                            child: const Icon(
                              IconsaxPlusLinear.menu,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
          ),
        );
      },
    );
    if (maxHeight != null) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxHeight ?? 150,
        ),
        child: SingleChildScrollView(
          child: list,
        ),
      );
    }
    return list;
  }
}
