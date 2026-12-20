import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/settings/settings_row_layout.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/size_select.dart';

class SettingsListTileCheckbox extends StatelessWidget {
  final Widget label;
  final Widget? subLabel;
  final Function(bool?)? onChanged;
  final bool value;
  const SettingsListTileCheckbox({
    required this.label,
    this.subLabel,
    this.onChanged,
    required this.value,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return SettingsListTile(
      label: label,
      subLabel: subLabel,
      enabled: onChanged != null,
      onTap: onChanged != null
          ? () {
              onChanged!(!value);
            }
          : null,
      // The app's one switch, a picture of the setting: the row is the
      // control, so the remote has one stop per setting, not two.
      trailing: LookStateMark(kind: LookMarkKind.toggle, value: value),
      toggled: value,
    );
  }
}

class SettingsListTileEnum extends StatelessWidget {
  final Widget label;
  final Widget? subLabel;
  final String? current;
  final Widget? currentWidget;
  final List<ItemAction> Function(BuildContext context) itemBuilder;
  final bool selected;
  final bool autoFocus;
  final IconData? icon;
  final Widget? leading;
  final bool trailingInlineWithLabel;
  final Color? contentColor;

  const SettingsListTileEnum({
    required this.label,
    this.subLabel,
    this.current,
    this.currentWidget,
    required this.itemBuilder,
    this.selected = false,
    this.autoFocus = false,
    this.icon,
    this.leading,
    this.trailingInlineWithLabel = false,
    this.contentColor,
    super.key,
  }) : assert(
          current != null || currentWidget != null,
          "At least one of 'current' or 'currentWidget' must be provided",
        );

  /// The row for a setting that is one of [choices]: each named by [labelOf]
  /// (with [iconOf] beside it), the one equal to [value] marked. A [value]
  /// that is not among them - stored before these were the choices - is
  /// offered too, so the row still says what is set and it can be picked
  /// again.
  static SettingsListTileEnum choice<T>(
    BuildContext context, {
    required Widget label,
    Widget? subLabel,
    required T value,
    required Iterable<T> choices,
    required String Function(BuildContext context, T choice) labelOf,
    Widget? Function(T choice)? iconOf,
    required void Function(T choice) onChanged,
    Key? key,
  }) {
    final offered = [...choices, if (!choices.contains(value)) value];
    return SettingsListTileEnum(
      key: key,
      label: label,
      subLabel: subLabel,
      current: labelOf(context, value),
      itemBuilder: (context) => [
        for (final choice in offered)
          ItemActionButton(
            selected: choice == value,
            icon: iconOf?.call(choice),
            label: Text(labelOf(context, choice)),
            action: () => onChanged(choice),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final itemList = itemBuilder(context);
    final useBottomSheet = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final hasMultipleItems = itemList.length > 1;

    void openSelectionSheet() {
      if (!hasMultipleItems) return;
      showBottomSheetPill(
        context: context,
        content: (context, scrollController) => ListView(
          shrinkWrap: true,
          controller: scrollController,
          children: [
            const SizedBox(height: 6),
            ...itemList.map((e) => e.toListItem(context)),
          ],
        ),
      );
    }

    return SettingsListTile(
      label: label,
      subLabel: subLabel,
      selected: selected,
      autoFocus: autoFocus,
      icon: icon,
      leading: leading,
      trailingInlineWithLabel: trailingInlineWithLabel,
      contentColor: contentColor,
      onTap: useBottomSheet ? openSelectionSheet : null,
      // On a remote the row opens the choices; the value box beside its label
      // would be a second stop on the same row that the arrows never land on.
      trailing: ExcludeFocus(
        excluding: useBottomSheet,
        child: EnumBox(
          current: current,
          currentWidget: currentWidget,
          autoFocus: autoFocus,
          itemBuilder: itemBuilder,
        ),
      ),
    );
  }
}

class SettingsListTile extends StatelessWidget {
  final Widget label;
  final Widget? subLabel;
  final Widget? trailing;
  final bool selected;
  final bool autoFocus;
  final IconData? icon;
  final Widget? leading;

  /// The control on the title line, the description under both, on a wide
  /// row too.
  final bool trailingInlineWithLabel;
  final Color? contentColor;
  final Function()? onTap;

  /// Off dims the row. Left out, a row is off only when it has nothing to
  /// press at all: one with no [onTap] whose [trailing] is the control (a
  /// picker, a number field) is at full strength - dimmed, every picker row
  /// of the player settings read as disabled.
  final bool? enabled;

  /// A row that is a switch: its state, for a screen reader.
  final bool? toggled;

  /// The choices the row opens, which it does not show: the settings search
  /// finds the row by them ("dark" finds the theme's mode).
  final List<String> searchValues;
  const SettingsListTile({
    required this.label,
    this.subLabel,
    this.trailing,
    this.selected = false,
    this.autoFocus = false,
    this.leading,
    this.icon,
    this.trailingInlineWithLabel = false,
    this.contentColor,
    this.onTap,
    this.enabled,
    this.toggled,
    this.searchValues = const [],
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final rowEnabled = enabled ?? (onTap != null || trailing != null);
    final iconWidget = icon != null ? Icon(icon) : null;
    final classic = ButtonLookData.of(context).look == ButtonLook.classic;

    // A selected entry is the one a press from the page beside it lands on.
    return DpadPaneEntry(
      current: selected,
      child: Container(
        // Classic keeps its open-ended highlight, which meets the pane beside
        // it; the other looks mark the selected row their own way.
        decoration: BoxDecoration(
          color: selected && classic ? Theme.of(context).colorScheme.surfaceContainerLow : Colors.transparent,
          borderRadius: const BorderRadiusDirectional.only(
            topStart: Radius.circular(12),
            bottomStart: Radius.circular(12),
          ),
        ),
        margin: EdgeInsets.zero,
        // The look's row: a wash under the mouse and the remote's mark - a
        // ring, a glow, or the row lit - in the row's own corners.
        child: onTap == null && rowEnabled
            // Nothing to press on the row itself: its words at the look's
            // resting strength, without the dimming of a disabled button.
            ? Builder(builder: (context) {
                final ink = contentColor ?? ButtonLookData.of(context).restContent;
                return IconTheme.merge(
                  data: IconThemeData(color: ink),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: ink),
                    child: Builder(builder: (context) => _content(context, iconWidget, classic)),
                  ),
                );
              })
            : LookButton(
                role: LookRole.row,
                selected: selected && !classic,
                toggled: toggled,
                onTap: onTap,
                autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad && autoFocus,
                content: contentColor,
                height: null,
                padding: EdgeInsets.zero,
                onFocusChanged: (value) {
                  if (value) {
                    context.ensureVisible();
                  }
                },
                child: Builder(builder: (context) => _content(context, iconWidget, classic)),
              ),
      ),
    );
  }

  Widget _content(BuildContext context, Widget? iconWidget, bool classic) {
    // What the look gave the content (dark on a lit row), for the
    // label, the icon and the hint line alike.
    final content = DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.onSurface;
    final leadingWidget = (leading ?? iconWidget) != null
        ? Padding(
            padding: const EdgeInsetsDirectional.only(end: 12.0),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 125),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .primaryContainer
                    .withValues(alpha: selected && classic ? 1 : 0),
                borderRadius: BorderRadius.circular(selected ? 5 : 20),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.all(12),
                child: (leading ?? iconWidget),
              ),
            ),
          )
        : leading;
    final trailing = this.trailing;
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: SettingsRowLayout.inset,
        vertical: 6,
      ).copyWith(
        start: (leading ?? iconWidget) != null ? 4 : null,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: 50,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.max,
          spacing: 4,
          children: [
            if (leadingWidget != null)
              DefaultTextStyle.merge(
                style: TextStyle(color: content),
                child: IconTheme(
                  data: IconThemeData(color: content),
                  child: leadingWidget,
                ),
              ),
            Expanded(
              // The title, its description and the control, where
              // [SettingsRowLayout] puts them for the room the row has.
              child: SettingsRowBody(
                label: Material(
                  color: Colors.transparent,
                  textStyle: Theme.of(context).textTheme.titleMedium?.copyWith(color: content),
                  child: label,
                ),
                // The quieter line in the body's weight: in the label's
                // semibold it flattened a row's title and hint into one.
                subLabel: subLabel == null
                    ? null
                    : Material(
                        color: Colors.transparent,
                        textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w400,
                          color: content.withValues(alpha: 0.7),
                        ),
                        child: subLabel,
                      ),
                control: trailing == null ? null : ExcludeFocusTraversal(excluding: onTap != null, child: trailing),
                controlIsSwitch: toggled != null || trailing is LookStateMark,
                controlOnTitleLine: trailingInlineWithLabel,
              ),
            ),
            // A row that opens something (a picker, a folder, a dialog) and
            // shows its value under its label says so at its end, as the rows
            // beside it do with their value pills: without it Path, Download
            // quality or Time-out read as plain text. Rows with an icon of
            // their own are a list of places (the settings' own list).
            if (trailing == null && onTap != null && (leading ?? iconWidget) == null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 16),
                child: Icon(IconsaxPlusLinear.arrow_right_3, size: 18, color: content.withValues(alpha: 0.7)),
              ),
          ],
        ),
      ),
    );
  }
}

/// A setting and the ones that only mean something while it is on, as one
/// row of its group: no line between them, the dependents indented under it,
/// folding away when [show] is false so a remote never lands on a choice
/// that does nothing.
class SettingsWithDependents extends StatelessWidget {
  final Widget parent;
  final bool show;
  final List<Widget> dependents;

  const SettingsWithDependents({
    required this.parent,
    required this.show,
    required this.dependents,
    super.key,
  });

  /// How far a dependent stands in from the setting it hangs from on a wide
  /// row.
  static const indent = 24.0;

  /// On a narrow row: a small step in, with a thin line at the start that
  /// ties the dependents to their setting. The wide step cost the words of
  /// a phone's row another 24 points, and they wrapped the most.
  static const narrowIndent = 14.0;
  static const lineWidth = 2.0;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        parent,
        AnimatedFadeSize(
          alignment: Alignment.topCenter,
          child: show
              ? LayoutSelect<bool>(
                  // Narrow when the dependents' own rows, stood in, are.
                  select: (constraints) =>
                      SettingsRowLayout.isNarrow(constraints.maxWidth - indent - 2 * SettingsRowLayout.inset),
                  builder: (context, narrow) {
                    final dependentsColumn = Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: dependents,
                    );
                    if (!narrow) {
                      return Padding(
                        padding: const EdgeInsetsDirectional.only(start: indent),
                        child: dependentsColumn,
                      );
                    }
                    // The rows' divider, a little stronger: two points
                    // wide at the divider's strength it hardly showed.
                    final divider = settingsGroupDivider(context);
                    return CustomPaint(
                      painter: _DependentsLine(
                        color: divider.withValues(alpha: math.min(1, divider.a * 2)),
                        textDirection: Directionality.of(context),
                      ),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: narrowIndent),
                        child: dependentsColumn,
                      ),
                    );
                  },
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// The line at the start of a narrow row's dependents, where the words of
/// the setting they hang from begin.
class _DependentsLine extends CustomPainter {
  const _DependentsLine({required this.color, required this.textDirection});

  final Color color;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = SettingsRowLayout.inset;
    const width = SettingsWithDependents.lineWidth;
    final start = textDirection == TextDirection.ltr ? inset : size.width - inset - width;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(start, 6, width, math.max(0, size.height - 12)),
        const Radius.circular(width / 2),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_DependentsLine oldDelegate) =>
      oldDelegate.color != color || oldDelegate.textDirection != textDirection;
}
