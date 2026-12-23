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
import 'package:chudder/widgets/shared/look_field_row.dart';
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

class SettingsListTileEnum extends StatefulWidget {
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
  State<SettingsListTileEnum> createState() => _SettingsListTileEnumState();
}

class _SettingsListTileEnumState extends State<SettingsListTileEnum> {
  /// Where the box is, for the menu a mouse opens to hang off it.
  BuildContext? _boxContext;

  @override
  Widget build(BuildContext context) {
    final itemList = widget.itemBuilder(context);
    final useBottomSheet = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final hasMultipleItems = itemList.length > 1;
    final currentWidget = widget.currentWidget;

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
      label: widget.label,
      subLabel: widget.subLabel,
      selected: widget.selected,
      autoFocus: widget.autoFocus,
      icon: widget.icon,
      leading: widget.leading,
      trailingInlineWithLabel: widget.trailingInlineWithLabel,
      contentColor: widget.contentColor,
      // The whole row opens the choices, as a switch row switches: a sheet on
      // a remote, and by mouse or finger what the value box opens, hanging
      // off the box. The box is a picture of the value inside it - not a
      // second stop for the arrows, nor a second wash under the mouse.
      // On a remote a row with one choice stays a stop, as before.
      onTap: useBottomSheet
          ? openSelectionSheet
          : hasMultipleItems
              ? () => showItemActions(_boxContext ?? context, itemList)
              : null,
      trailingFrom: currentWidget == null ? (widget.current, hasMultipleItems, useBottomSheet, widget.autoFocus) : null,
      trailing: IgnorePointer(
        ignoring: hasMultipleItems,
        child: ExcludeFocus(
          excluding: useBottomSheet || hasMultipleItems,
          child: Builder(builder: (context) {
            _boxContext = context;
            return EnumBox(
              current: widget.current,
              currentWidget: currentWidget,
              autoFocus: widget.autoFocus,
              // The row's own choices: the box has nothing to open itself,
              // and made the list of them a second time to find that out.
              picture: hasMultipleItems,
              itemBuilder: hasMultipleItems ? null : widget.itemBuilder,
            );
          }),
        ),
      ),
    );
  }
}

/// One row of a settings page.
///
/// A page is built as one list from every setting it shows, so a change to
/// one of them makes every row anew. A row that comes out the same as it was
/// keeps what it had: pressing a switch builds that switch's row, not the
/// page, and opening another page leaves the list beside it as it stood.
class SettingsListTile extends StatefulWidget {
  final Widget label;
  final Widget? subLabel;
  final Widget? trailing;

  /// What [trailing] is made from, for one that cannot be compared itself:
  /// equal to the last one's, the control is taken to be the same.
  final Object? trailingFrom;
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
    this.trailingFrom,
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

  /// Whether this row shows and offers just what [other] does. What a press
  /// does is not compared: the row asks its widget at the press.
  bool _sameAs(SettingsListTile other) =>
      _sameWords(label, other.label) &&
      _sameWords(subLabel, other.subLabel) &&
      _sameControl(other) &&
      selected == other.selected &&
      autoFocus == other.autoFocus &&
      icon == other.icon &&
      identical(leading, other.leading) &&
      trailingInlineWithLabel == other.trailingInlineWithLabel &&
      contentColor == other.contentColor &&
      (onTap == null) == (other.onTap == null) &&
      enabled == other.enabled &&
      toggled == other.toggled;

  bool _sameControl(SettingsListTile other) {
    final (mine, others) = (trailing, other.trailing);
    if (identical(mine, others)) return true;
    if (mine is LookStateMark && others is LookStateMark) {
      return mine.kind == others.kind && mine.value == others.value && mine.key == others.key;
    }
    return mine != null && others != null && trailingFrom != null && trailingFrom == other.trailingFrom;
  }

  static bool _sameWords(Widget? a, Widget? b) =>
      identical(a, b) ||
      (a is Text &&
          b is Text &&
          a.data != null &&
          a.data == b.data &&
          a.key == b.key &&
          a.style == b.style &&
          a.maxLines == b.maxLines &&
          a.overflow == b.overflow &&
          a.softWrap == b.softWrap &&
          a.textAlign == b.textAlign &&
          a.semanticsLabel == b.semanticsLabel);

  @override
  State<SettingsListTile> createState() => _SettingsListTileState();
}

class _SettingsListTileState extends State<SettingsListTile> {
  /// The row as last made, for as long as it would come out the same.
  Widget? _row;

  @override
  void didUpdateWidget(SettingsListTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget._sameAs(oldWidget)) _row = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _row = null;
  }

  @override
  Widget build(BuildContext context) => _row ??= _buildRow(context);

  Widget _buildRow(BuildContext context) {
    final SettingsListTile(:enabled, :onTap, :trailing, :icon, :selected, :contentColor, :toggled, :autoFocus) = widget;
    final rowEnabled = enabled ?? (onTap != null || trailing != null);
    final iconWidget = icon != null ? Icon(icon) : null;
    final look = ButtonLookData.of(context);
    // Glass grows a focused row a little, as its other controls; the row has
    // its card's inset to grow into.
    final focusScale = look.focusMark == FocusMark.glow ? look.focusScale : null;

    // A selected entry is the one a press from the page beside it lands on.
    return DpadPaneEntry(
      current: selected,
      // The look's row: a wash under the mouse and the remote's mark - a
      // ring, a glow, or the row lit - in the row's own corners.
      child: onTap == null && rowEnabled
          // Nothing to press on the row itself: its words at the look's
          // resting strength, without the dimming of a disabled button. A
          // field in it (a number, an address) marks the whole row while it
          // has the selection, as a picker's row is marked, and a press on
          // the row puts the selection in the field.
          ? LookFieldRow(
              role: selected ? LookRole.nav : LookRole.row,
              focusScale: focusScale,
              content: contentColor,
              child: Builder(builder: (context) => _content(context, iconWidget)),
            )
          : LookButton(
              // The entry of a list of pages open beside it is marked as
              // the side bar marks its page, in every look.
              role: selected ? LookRole.nav : LookRole.row,
              selected: selected,
              focusScale: focusScale,
              toggled: toggled,
              onTap: onTap == null ? null : () => widget.onTap?.call(),
              autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad && autoFocus,
              content: contentColor,
              height: null,
              padding: EdgeInsets.zero,
              onFocusChanged: (value) {
                if (value) {
                  context.ensureVisible();
                }
              },
              child: Builder(builder: (context) => _content(context, iconWidget)),
            ),
    );
  }

  Widget _content(BuildContext context, Widget? iconWidget) {
    final SettingsListTile(:label, :subLabel, :leading, :trailing, :onTap, :toggled, :trailingInlineWithLabel) = widget;
    // What the look gave the content (dark on a lit row), for the
    // label, the icon and the hint line alike.
    final content = DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.onSurface;
    final leadingWidget = (leading ?? iconWidget) != null
        ? Padding(
            padding: const EdgeInsetsDirectional.only(end: 12.0),
            child: Padding(
              padding: const EdgeInsetsDirectional.all(12),
              child: (leading ?? iconWidget),
            ),
          )
        : leading;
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
                // Only a style for the words: a Material each, for the title
                // and the line under it, was a sixth of what a row builds.
                label: DefaultTextStyle(
                  style: (Theme.of(context).textTheme.titleMedium ?? const TextStyle()).copyWith(color: content),
                  child: label,
                ),
                // The quieter line in the body's weight: in the label's
                // semibold it flattened a row's title and hint into one.
                subLabel: subLabel == null
                    ? null
                    : DefaultTextStyle(
                        style: (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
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

  /// On a narrow row: a smaller step in. The wide step cost the words of a
  /// phone's row another 24 points, and they wrapped the most. At every
  /// width a thin line at the start ties the dependents to their setting.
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
                    // The rows' divider, a little stronger: two points
                    // wide at the divider's strength it hardly showed.
                    final divider = settingsGroupDivider(context);
                    return CustomPaint(
                      painter: _DependentsLine(
                        color: divider.withValues(alpha: math.min(1, divider.a * 2)),
                        textDirection: Directionality.of(context),
                      ),
                      child: Padding(
                        padding: EdgeInsetsDirectional.only(start: narrow ? narrowIndent : indent),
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
