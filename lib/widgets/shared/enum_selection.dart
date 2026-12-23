import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/position_provider.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

bool hasMultipleItemsOf(List<ItemAction> items) => items.length > 1;

class EnumBox<T> extends StatelessWidget {
  final String? current;
  final Widget? currentWidget;
  final bool autoFocus;
  final List<ItemAction> Function(BuildContext context)? itemBuilder;

  /// Opens a picker of the caller's own (a searchable list) in place of
  /// [itemBuilder]'s menu of choices. With neither, there is nothing to pick
  /// and the box is dimmed.
  final VoidCallback? onPick;
  final Function(bool focused)? onFocusChanged;

  /// Where this box comes to rest on focus when [onFocusChanged] is not
  /// given; on a remote the page's own focus line wins regardless.
  final double? focusAlignment;

  /// Drawn as an outline in the text colour rather than a filled box, for a
  /// picker that sits beside a button it must not compete with.
  final bool subtle;

  /// Only the look of a box with something to pick, for a row that is itself
  /// the control (a settings row): no focus, press or hover of its own, and
  /// none of what they take to build.
  final bool picture;

  const EnumBox({
    this.current,
    this.currentWidget,
    this.autoFocus = false,
    this.itemBuilder,
    this.onPick,
    this.onFocusChanged,
    this.focusAlignment,
    this.subtle = false,
    this.picture = false,
    super.key,
  }) : assert(
            current != null || currentWidget != null, "At least one of 'current' or 'currentWidget' must be provided");

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.titleMedium;
    const padding = EdgeInsets.symmetric(horizontal: 12, vertical: 6);
    final itemList = itemBuilder?.call(context) ?? const <ItemAction>[];
    final look = ButtonLookData.of(context);
    final pick = onPick ?? (hasMultipleItemsOf(itemList) ? () => showItemActions(context, itemList) : null);
    final hasMultipleItems = picture || pick != null;

    // A secondary control in the look, the same for the pickers on a details
    // page as for a setting's value; one with nothing else to pick has no tap,
    // and the look's button dims it rather than show a picker that does
    // nothing.

    // The label takes its colour from the button, so it follows the look's
    // focus too: dark on spotlight's lit fill, as everything there is.
    final labelWidget = Builder(
      builder: (context) {
        final color = DefaultTextStyle.of(context).style.color;
        final style = textStyle?.copyWith(fontWeight: subtle ? FontWeight.w500 : FontWeight.bold, color: color);
        // A value is one line: wrapped inside the box it broke mid-word
        // ("Contin / ue Wat / ching"). Cut short only when it is wider than
        // all the room there is; a settings row moves the box to a line of
        // its own long before that.
        return DefaultTextStyle.merge(
          style: style,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              Flexible(
                child: currentWidget != null
                    ? DefaultTextStyle.merge(
                        // The same weight as a plain label: the details
                        // pickers' values were bold beside the w500 of every
                        // other control in their row.
                        style: style,
                        child: currentWidget!,
                      )
                    : Text(
                        current ?? "",
                        textAlign: TextAlign.start,
                        style: style,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
              const SizedBox(width: 6),
              if (hasMultipleItems)
                Icon(
                  Icons.keyboard_arrow_down,
                  size: subtle ? lookActionIconSize : null,
                  color: color,
                )
            ],
          ),
        );
      },
    );
    final position = PositionProvider.of(context);
    final outer = look.radiusFor(LookRole.secondary).topLeft;
    const inner = Radius.circular(4);
    final borderRadius = BorderRadius.horizontal(
      left: position == null || position.isFirst ? outer : inner,
      right: position == null || position.isLast ? outer : inner,
    );
    if (picture) {
      return LookButton(
        role: LookRole.secondary,
        frame: true,
        focusScale: 1,
        radius: borderRadius,
        height: null,
        padding: padding,
        child: labelWidget,
      );
    }
    // One button for every input: a remote's sheet or a mouse's menu, with
    // the same hover wash and the look's focus mark. The mouse's used to be a
    // bare popup button with a square wash and no ring for the keyboard.
    return LookButton(
      role: LookRole.secondary,
      autofocus: autoFocus,
      radius: borderRadius,
      height: null,
      padding: padding,
      onFocusChanged: onFocusChanged ??
          (value) {
            if (value) {
              context.ensureVisible(alignment: focusAlignment);
            }
          },
      onTap: pick,
      child: labelWidget,
    );
  }
}

class EnumSelection<T> extends StatelessWidget {
  final Widget label;
  final String current;
  final Widget? currentWidget;
  final List<ItemAction> Function(BuildContext context) itemBuilder;
  const EnumSelection({
    super.key,
    required this.label,
    required this.current,
    this.currentWidget,
    required this.itemBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      textStyle: Theme.of(context).textTheme.titleMedium,
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          runAlignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.titleMedium,
              child: label,
            ),
            EnumBox(current: current, currentWidget: currentWidget, itemBuilder: itemBuilder),
          ].toList(),
        ),
      ),
    );
  }
}

/// Offers [items] from the control at [context]: a menu just below it with a
/// mouse, the app's bottom sheet of rows otherwise (a finger, a remote). The
/// one way a picker, a ⋯ button or a links button opens its choices.
///
/// [title] heads the sheet (a menu needs none: it opens on what it is for).
Future<void> showItemActions(
  BuildContext context,
  List<ItemAction> items, {
  bool useIcons = false,
  String? title,
}) async {
  if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.pointer) {
    await showBottomSheetPill(
      context: context,
      title: title,
      content: (context, scrollController) => ListView(
        // Every row built, not only those in sight: the chosen one is where
        // a remote's selection starts, however far down the list it is.
        scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
        shrinkWrap: true,
        controller: scrollController,
        children: items.listTileItems(context, useIcons: useIcons),
      ),
    );
    return;
  }
  // Hangs off the control: below it, or above it near the foot of the
  // window, where it used to slide up over the control itself.
  final anchor = SurfaceAnchor.rectOf(context);
  if (anchor == null) return;
  await showLookMenu(
    context: context,
    anchor: anchor,
    items: items.popupMenuItems(useIcons: useIcons),
  );
}
