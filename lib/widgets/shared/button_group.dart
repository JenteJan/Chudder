import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/position_provider.dart';
import 'package:chudder/widgets/shared/look_button.dart';

class ExpressiveButtonGroup<T> extends StatelessWidget {
  final List<ButtonGroupOption<T>> options;
  final Set<T> selectedValues;
  final ValueChanged<Set<T>> onSelected;
  final bool multiSelection;

  const ExpressiveButtonGroup({
    super.key,
    required this.options,
    required this.selectedValues,
    required this.onSelected,
    this.multiSelection = false,
  });

  @override
  Widget build(BuildContext context) {
    // Flush: one track, not chips with slivers of page between them - for a
    // pick-one choice. Pick-any toggles are chips of their own with a check
    // on each that is on: joined into one track, three that were all on read
    // as a segmented control with every segment selected at once.
    return Row(
      mainAxisSize: MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: multiSelection ? lookChipGap + 2 : 0,
      children: List.generate(
        options.length,
        (index) {
          final option = options[index];
          final isSelected = selectedValues.contains(option.value);
          if (multiSelection) {
            return ExpressiveButton(
              isSelected: isSelected,
              label: option.child,
              icon: isSelected ? const Icon(Icons.check_rounded) : option.icon,
              onPressed: () {
                final newSet = Set<T>.from(selectedValues);
                isSelected ? newSet.remove(option.value) : newSet.add(option.value);
                onSelected(newSet);
              },
            );
          }

          final position = index == 0
              ? PositionContext.first
              : (index == options.length - 1 ? PositionContext.last : PositionContext.middle);

          return PositionProvider(
            position: position,
            child: ExpressiveButton(
              isSelected: isSelected,
              label: option.child,
              icon: isSelected ? option.selected ?? const Icon(Icons.check_rounded) : option.icon,
              onPressed: () {
                final newSet = Set<T>.from(selectedValues);
                if (multiSelection) {
                  isSelected ? newSet.remove(option.value) : newSet.add(option.value);
                } else {
                  newSet
                    ..clear()
                    ..add(option.value);
                }
                onSelected(newSet);
              },
            ),
          );
        },
      ),
    );
  }
}

class ExpressiveButton extends StatelessWidget {
  const ExpressiveButton({
    super.key,
    required this.isSelected,
    required this.label,
    this.icon,
    required this.onPressed,
    this.onLongPress,
    this.roundWhenSelected = false,
    this.dropDown = false,
    this.open = false,
  });

  final bool? isSelected;

  /// Whether a selected button rounds into a pill whatever its place in the
  /// row. Off for the filter bars: a row of joined chips where every selected
  /// one turned round no longer read as one bar. A segmented choice, where
  /// the one picked is the point, keeps it.
  final bool roundWhenSelected;
  final Widget label;
  final Widget? icon;
  final Function()? onPressed;
  final Function()? onLongPress;

  /// A chip that opens something - a menu, a popover, a dialog - and says so
  /// with the arrow after its label; [open] turns the arrow up while it is.
  final bool dropDown;
  final bool open;

  @override
  Widget build(BuildContext context) {
    final position = PositionProvider.of(context);
    final round = roundWhenSelected && isSelected == true;
    // Joined to its neighbours when it sits in a row of them - round at the
    // row's two ends, nearly square between - and a chip of its own when it
    // stands alone; either way, the look's colours, wash and focus mark.
    final joined = position != null && !round;
    return LookButton(
      role: joined ? LookRole.segment : LookRole.chip,
      position: joined ? lookSegmentPosition(position) : SegmentPosition.only,
      selected: isSelected == true,
      onTap: onPressed,
      onLongPress: onLongPress,
      // A chip's size, joined or alone - the same as the genres on a details
      // page. It was 12 all round, half again as tall.
      height: lookChipHeight,
      padding: lookChipPadding,
      child: lookChipContent(
        context,
        icon: icon,
        label: dropDown
            ? Row(
                mainAxisSize: MainAxisSize.min,
                spacing: lookChipGap,
                children: [
                  Flexible(child: label),
                  Icon(open ? IconsaxPlusLinear.arrow_up_2 : IconsaxPlusLinear.arrow_down, size: 16),
                ],
              )
            : label,
      ),
    );
  }
}

class ButtonGroupOption<T> {
  final T value;
  final Icon? icon;
  final Icon? selected;
  final Widget child;

  const ButtonGroupOption({
    required this.value,
    this.icon,
    this.selected,
    required this.child,
  });
}
