// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/anchored_popover.dart' show PopoverInitialFocus;
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';

abstract class ItemAction {
  Widget toMenuItemButton();
  PopupMenuEntry toPopupMenuItem({bool useIcons = false});
  Widget toLabel();
  Widget toListItem(BuildContext context, {bool useIcons = false, bool shouldPop = true});
  Widget toButton();
  Widget toGroupButton(BuildContext context, {required bool useIcons, required bool shouldPop});
}

class ItemActionDivider extends ItemAction {
  Widget toWidget() => const Divider();

  @override
  Divider toMenuItemButton() => const Divider();

  @override
  PopupMenuEntry toPopupMenuItem({bool useIcons = false}) => const PopupMenuDivider(height: 3);

  @override
  Widget toLabel() => Container();

  @override
  Widget toListItem(BuildContext context, {bool useIcons = false, bool shouldPop = true}) => const Divider();

  @override
  Widget toButton() => const VerticalDivider();

  @override
  Widget toGroupButton(BuildContext context, {required bool useIcons, required bool shouldPop}) => const Divider();
}

class ItemActionButton extends ItemAction {
  final bool selected;
  final Widget? icon;
  final Widget? label;
  final FutureOr<void> Function()? action;
  final Color? backgroundColor;
  final Color? foregroundColor;

  /// Which of an item's standard actions this is, when it is one - so a menu
  /// that shows some of them another way (the item sheet's state buttons) can
  /// tell them apart from the rest. An `ItemActions` value in practice; any
  /// enum here, to keep this file free of the item model.
  final Enum? kind;

  /// Destroys or removes something (delete, remove from): its label and icon
  /// in the error colour wherever it is drawn, as [LookActionRow.danger].
  final bool danger;
  ItemActionButton({
    this.selected = false,
    this.icon,
    this.label,
    this.action,
    this.backgroundColor,
    this.foregroundColor,
    this.kind,
    this.danger = false,
  });

  ItemActionButton copyWith({
    bool? selected,
    Widget? icon,
    Widget? label,
    Future<void> Function()? action,
    Color? backgroundColor,
    Color? foregroundColor,
    Enum? kind,
    bool? danger,
  }) {
    return ItemActionButton(
      selected: selected ?? this.selected,
      icon: icon ?? this.icon,
      label: label ?? this.label,
      action: action ?? this.action,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      foregroundColor: foregroundColor ?? this.foregroundColor,
      kind: kind ?? this.kind,
      danger: danger ?? this.danger,
    );
  }

  /// The colour the item brings: its own, or the error colour of a [danger]
  /// one.
  Color? _ownForeground(BuildContext context) =>
      foregroundColor ?? (danger ? Theme.of(context).colorScheme.error : null);

  Color _resolveForegroundColor(BuildContext context) {
    final theme = Theme.of(context);
    final baseColor =
        _ownForeground(context) ?? (selected ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.onSurface);
    return baseColor.withAlpha(action == null ? 75 : 255);
  }

  @override
  Widget toMenuItemButton() => Builder(
        builder: (context) {
          final own = _ownForeground(context);
          return MenuItemButton(
            leadingIcon: icon,
            onPressed: action,
            style: ButtonStyle(
              backgroundColor: backgroundColor == null ? null : WidgetStatePropertyAll(backgroundColor),
              foregroundColor: own == null ? null : WidgetStatePropertyAll(own),
              iconColor: own == null ? null : WidgetStatePropertyAll(own),
            ),
            child: label,
          );
        },
      );

  @override
  Widget toButton() => Builder(
        // The look's icon button, filled in the given colours when it has
        // them; the look's focus mark round it either way.
        builder: (context) => LookButton(
          role: backgroundColor != null ? LookRole.secondary : LookRole.plain,
          width: 40,
          height: 40,
          padding: EdgeInsets.zero,
          radius: BorderRadius.circular(40),
          fill: backgroundColor,
          content: _ownForeground(context),
          tooltip: label is Text ? (label as Text).data : null,
          onTap: action == null ? null : () => action!(),
          child: IconTheme.merge(data: const IconThemeData(size: 20), child: icon ?? const SizedBox.shrink()),
        ),
      );

  @override
  PopupMenuItem toPopupMenuItem({bool useIcons = false}) {
    return LookPopupMenuItem(
      onTap: action,
      enabled: action != null,
      selected: selected,
      child: Builder(
        builder: (context) {
          // In classic the colours are the item's own; in the other looks the
          // row decides them (a lit row goes dark), unless the item brings a
          // colour that means something.
          final classic = ButtonLookData.of(context).look == ButtonLook.classic;
          final resolvedForegroundColor = classic || _ownForeground(context) != null
              ? _resolveForegroundColor(context)
              : (DefaultTextStyle.of(context).style.color ?? _resolveForegroundColor(context))
                  .withAlpha(action == null ? 75 : 255);

          final child = _LookMenuRowContent(
            icon: useIcons ? icon : null,
            leadingSlot: useIcons,
            label: label,
            selected: selected,
          );

          return IconTheme(
            data: IconThemeData(color: resolvedForegroundColor),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: resolvedForegroundColor),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget toLabel() {
    return label ?? const Text("Empty");
  }

  @override
  Widget toListItem(BuildContext context, {bool useIcons = false, bool shouldPop = true}) {
    // A row in the look's way: the selected entry tinted the look's way, the
    // remote's mark a ring, a glow or the row lit. Colours an item brings (a
    // red Remove) are kept at rest. It was an ElevatedButton with its colours
    // pinned for every state, so focus showed nothing but a ring.
    //
    // The measure of every list row ([LookRowMetrics]): inset from the
    // sheet's edge, 48 tall, the icon in the same slot a choice keeps for
    // its mark. An action reads at full strength - the look's quiet rest
    // colour made a sheet of actions look disabled - and one with nothing
    // to do is dimmed by its button.
    final selectedRow = selected && backgroundColor == null;
    final enabled = action != null;
    return Padding(
      padding: LookRowMetrics.inset,
      child: LookButton(
        role: LookRole.row,
        selected: selectedRow,
        autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad && selected,
        fill: backgroundColor,
        content: _ownForeground(context) ?? (selectedRow ? null : Theme.of(context).colorScheme.onSurface),
        height: null,
        padding: LookRowMetrics.padding,
        onTap: !enabled
            ? null
            : () {
                if (shouldPop) {
                  Navigator.of(context).pop();
                }
                action?.call();
              },
        child: _LookMenuRowContent(icon: useIcons ? icon : null, leadingSlot: useIcons, label: label, selected: false),
      ),
    );
  }

  @override
  Widget toGroupButton(BuildContext context, {required bool useIcons, required bool shouldPop}) {
    final labelWidget = label ?? const Text("");
    return Builder(
      builder: (buttonContext) {
        return LookButton(
          role: LookRole.chip,
          selected: selected,
          // A compact chip, the size the app's chips are.
          height: 32,
          minWidth: 60,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          onTap: () {
            if (shouldPop) {
              Navigator.of(context).pop();
            }
            action?.call();
          },
          onFocusChanged: (focus) {
            if (focus) {
              buttonContext.ensureVisible(
                alignment: 0,
                onlyNearest: true,
              );
            }
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 24),
            child: Center(
              widthFactor: 1,
              child: DefaultTextStyle.merge(
                style: const TextStyle(fontWeight: FontWeight.bold),
                child: labelWidget,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// An entry that is only known to belong in the menu once [later] answers -
/// a trailer, which has to be asked of the server. Drawn as [later]'s button
/// once it has one, and as nothing until then or when it answers null; a
/// remote's selection never lands on an entry that is not there.
///
/// [known] is the answer when it is already in hand, for the first frame.
class ItemActionLater extends ItemAction {
  ItemActionLater({required this.later, this.known, this.kind});

  final Future<ItemActionButton?> later;
  final ItemActionButton? known;
  final Enum? kind;

  Widget _when(Widget Function(ItemActionButton action) build) => FutureBuilder<ItemActionButton?>(
        future: later,
        initialData: known,
        builder: (context, snapshot) {
          final action = snapshot.data;
          return action == null ? const SizedBox.shrink() : build(action);
        },
      );

  @override
  Widget toMenuItemButton() => _when((action) => action.toMenuItemButton());

  /// A popup menu is built once, as it opens: only an answer already in hand.
  @override
  PopupMenuEntry toPopupMenuItem({bool useIcons = false}) =>
      known?.toPopupMenuItem(useIcons: useIcons) ?? const _NoPopupEntry();

  @override
  Widget toLabel() => _when((action) => action.toLabel());

  @override
  Widget toListItem(BuildContext context, {bool useIcons = false, bool shouldPop = true}) =>
      _when((action) => action.toListItem(context, useIcons: useIcons, shouldPop: shouldPop));

  @override
  Widget toButton() => _when((action) => action.toButton());

  @override
  Widget toGroupButton(BuildContext context, {required bool useIcons, required bool shouldPop}) =>
      _when((action) => action.toGroupButton(context, useIcons: useIcons, shouldPop: shouldPop));
}

/// An entry that changes while its menu is open - work that starts when the
/// menu opens and answers while it is up. [builder] draws it, handing the
/// entry as it stands now to `draw`, which lays it out the way the menu lays
/// out its other entries (a popup row, a sheet row); `draw(null)` is
/// nothing. [builder] is free to wrap the result, to follow a provider or to
/// start and stop the work with the entry's own life: the entry is built
/// when the menu opens and disposed when it closes.
class ItemActionLive extends ItemAction {
  ItemActionLive({required this.builder});

  final Widget Function(BuildContext context, Widget Function(ItemActionButton? action) draw) builder;

  /// [builder] with `draw` making each entry with [make].
  Widget _live(Widget Function(ItemActionButton action) make) =>
      Builder(
        builder: (context) => builder(context, (action) => action == null ? const SizedBox.shrink() : make(action)),
      );

  @override
  Widget toMenuItemButton() => _live((action) => action.toMenuItemButton());

  @override
  PopupMenuEntry toPopupMenuItem({bool useIcons = false}) => _LivePopupEntry(builder: builder, useIcons: useIcons);

  @override
  Widget toLabel() => _live((action) => action.toLabel());

  @override
  Widget toListItem(BuildContext context, {bool useIcons = false, bool shouldPop = true}) =>
      _live((action) => action.toListItem(context, useIcons: useIcons, shouldPop: shouldPop));

  @override
  Widget toButton() => _live((action) => action.toButton());

  @override
  Widget toGroupButton(BuildContext context, {required bool useIcons, required bool shouldPop}) =>
      _live((action) => action.toGroupButton(context, useIcons: useIcons, shouldPop: shouldPop));
}

/// An [ItemActionLive] in a popup menu: the entry as it stands, drawn as the
/// menu's own row (which closes the menu when chosen, as any row does).
class _LivePopupEntry extends PopupMenuEntry<Never> {
  const _LivePopupEntry({required this.builder, required this.useIcons});

  final Widget Function(BuildContext context, Widget Function(ItemActionButton? action) draw) builder;
  final bool useIcons;

  @override
  double get height => LookRowMetrics.minHeight;

  @override
  bool represents(void value) => false;

  @override
  State<_LivePopupEntry> createState() => _LivePopupEntryState();
}

class _LivePopupEntryState extends State<_LivePopupEntry> {
  @override
  Widget build(BuildContext context) => widget.builder(
        context,
        (action) => action?.toPopupMenuItem(useIcons: widget.useIcons) ?? const SizedBox.shrink(),
      );
}

/// Nothing, in a popup menu: an [ItemActionLater] without its answer yet.
class _NoPopupEntry extends PopupMenuEntry<Never> {
  const _NoPopupEntry();

  @override
  double get height => 0;

  @override
  bool represents(void value) => false;

  @override
  State<_NoPopupEntry> createState() => _NoPopupEntryState();
}

class _NoPopupEntryState extends State<_NoPopupEntry> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// What a menu row or a sheet row of actions shows: the icon in the row's
/// leading slot (the slot a choice keeps for its mark, so words line up), the
/// label at the start, a tick at the end for the chosen one.
class _LookMenuRowContent extends StatelessWidget {
  const _LookMenuRowContent({
    required this.icon,
    required this.label,
    required this.selected,
    this.leadingSlot = false,
  });

  final Widget? icon;

  /// Keep the icon's slot when this entry has none, so in a list of icons its
  /// words still start in line with its neighbours'.
  final bool leadingSlot;
  final Widget? label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final ink = DefaultTextStyle.of(context).style.color;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: LookRowMetrics.minHeight),
      child: Row(
        spacing: LookRowMetrics.gap,
        children: [
          if (icon != null || leadingSlot)
            SizedBox(
              width: LookRowMetrics.leadingWidth,
              child: IconTheme.merge(
                data: const IconThemeData(size: LookRowMetrics.iconSize),
                child: Center(child: icon),
              ),
            ),
          Expanded(
            child: DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: ink, fontWeight: FontWeight.w500),
              textAlign: TextAlign.start,
              child: Align(alignment: AlignmentDirectional.centerStart, child: label ?? const SizedBox.shrink()),
            ),
          ),
          if (selected) Icon(IconsaxPlusBold.tick_circle, size: LookRowMetrics.iconSize, color: ink),
        ],
      ),
    );
  }
}

/// A [PopupMenuItem] drawn as a row of the button look: classic is the
/// Material item as it always was; glass and spotlight rows take the look's
/// hover and its remote mark (lit, in spotlight) instead of a flat ink wash
/// with no ring.
///
/// For a menu entry that is not an [ItemAction] (a row with a picture of its
/// own), shown with [showLookMenu].
class LookPopupMenuItem<T> extends PopupMenuItem<T> {
  const LookPopupMenuItem({
    super.value,
    super.onTap,
    super.enabled,
    this.selected = false,
    required super.child,
    super.key,
  });

  final bool selected;

  @override
  PopupMenuItemState<T, PopupMenuItem<T>> createState() => _LookPopupMenuItemState<T>();
}

class _LookPopupMenuItemState<T> extends PopupMenuItemState<T, LookPopupMenuItem<T>> {
  @override
  Widget build(BuildContext context) {
    // Material's own row in classic: marked, so a menu by its control
    // starts the keys on the chosen entry there too ([AnchoredFocus]).
    if (ButtonLookData.of(context).look == ButtonLook.classic) {
      final row = super.build(context);
      return widget.selected ? PopoverInitialFocus(child: row) : row;
    }
    // The rows of the look's menu surface: the list rows' padding, inset
    // from the menu's edge, full strength at rest (spotlight's quiet rest
    // colour read as disabled in a menu), stretched to the menu's width so
    // every label starts in one line.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: SizedBox(
        width: double.infinity,
        child: LookButton(
          role: LookRole.row,
          selected: widget.selected,
          content: widget.selected ? null : Theme.of(context).colorScheme.onSurface,
          onTap: widget.enabled ? handleTap : null,
          height: null,
          padding: LookRowMetrics.padding,
          child: buildChild() ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}

extension ItemActionExtension on List<ItemAction> {
  List<PopupMenuEntry> popupMenuItems({bool useIcons = false}) => map((e) => e.toPopupMenuItem(useIcons: useIcons))
      .whereNotIndexed((index, element) => (index == 0 && element is PopupMenuDivider))
      .toList();

  List<Widget> menuItemButtonItems() =>
      map((e) => e.toMenuItemButton()).whereNotIndexed((index, element) => (index == 0 && element is Divider)).toList();

  List<Widget> listTileItems(BuildContext context, {bool useIcons = false, bool shouldPop = true}) {
    return map((e) => e.toListItem(context, useIcons: useIcons, shouldPop: shouldPop))
        .whereNotIndexed((index, element) => (index == 0 && element is Divider))
        .toList();
  }

  List<Widget> groupButtons(BuildContext context, {bool useIcons = false, bool shouldPop = true}) {
    return map((e) => e.toGroupButton(context, useIcons: useIcons, shouldPop: shouldPop))
        .whereNotIndexed((index, element) => (index == 0 && element is Divider))
        .toList();
  }
}
