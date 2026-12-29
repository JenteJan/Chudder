import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/settings_search.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';

/// One subject of a settings page (Theme, Downloads, Audio), with a screen of
/// its own: the page lists its subjects, and a subject shows its rows.
class SettingsCategory {
  const SettingsCategory({required this.id, required this.icon, required this.title, required this.items})
    : onOpen = null;

  /// A subject whose screen is somewhere else in the app: the labels.
  const SettingsCategory.elsewhere({
    required this.id,
    required this.icon,
    required this.title,
    required VoidCallback this.onOpen,
  }) : items = const [];

  /// What it is called in the page's address, so never translated.
  final String id;
  final IconData icon;
  final String title;

  /// Its rows, in one or more groups. Empty where nothing in it applies to
  /// this device: it is left out of the list then (see [offered]).
  final List<Widget> items;

  final VoidCallback? onOpen;

  /// Those with something in them here: more than a heading.
  static List<SettingsCategory> offered(Iterable<SettingsCategory> categories) => [
    for (final category in categories)
      if (category.onOpen != null || category.items.any((item) => item is SettingsListChild)) category,
  ];

  /// The first few of its settings by name, for the line under its title:
  /// always what this device really has, in the language of the rows.
  String summary(BuildContext context) => [
    for (final item in items)
      if (item is SettingsListChild && item.child is! SettingsLabelDivider) settingsRowText(context, item).firstOrNull,
  ].nonNulls.toSet().take(3).join(', ');

  /// The rows as its own screen shows them: under a title that already names
  /// the subject, so without the same words again over the first group.
  List<Widget> get rowsUnderTitle {
    final first = items.firstOrNull;
    final heading = first is SettingsListGroupTitle ? first.label : null;
    if (heading is! SettingsLabelDivider || heading.label != title || items.length < 2) return items;
    final row = items[1];
    if (row is! SettingsListChild) return items;
    return [SettingsListChild(isFirst: true, isLast: row.isLast, child: row.child), ...items.skip(2)];
  }
}

/// A settings page made of [categories]: the list of them, or the screen of
/// the one that is open.
class SettingsCategoriesPage extends ConsumerStatefulWidget {
  const SettingsCategoriesPage({
    required this.label,
    required this.categories,
    required this.openId,
    required this.routeOf,
    super.key,
  });

  final String label;
  final List<SettingsCategory> categories;

  /// The [SettingsCategory.id] of the one open. One this device does not
  /// have (an address from elsewhere) shows the list.
  final String? openId;

  /// This page with a category open, or with its list.
  final PageRouteInfo Function(String? id) routeOf;

  @override
  ConsumerState<SettingsCategoriesPage> createState() => _SettingsCategoriesPageState();
}

class _SettingsCategoriesPageState extends ConsumerState<SettingsCategoriesPage> {
  /// Round the whole page: holds a remote's selection while the rows it was
  /// on make way for others, or it would jump to the list beside the page.
  final _page = FocusNode(debugLabel: 'settings categories', skipTraversal: true);
  final _rows = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    if (widget.openId != null) _select(null);
  }

  @override
  void didUpdateWidget(SettingsCategoriesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openId == widget.openId) return;
    if (widget.openId != null) {
      _select(null);
    } else if (_page.hasFocus) {
      // Back on the list: on the entry it came from.
      _page.requestFocus();
      _select(oldWidget.openId);
    }
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  /// Puts a remote's selection on the entry of [category], or on the first
  /// row. The rows come a frame or two after the page (see
  /// [SettingsScaffold]), so it is asked again until there is one.
  void _select(String? category, [int tries = 6]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad) return;
      final within = category == null ? context : _rows[category]?.currentContext;
      final target = within == null ? null : _firstIn(within);
      if (target != null) return target.requestFocus();
      if (tries > 0) {
        WidgetsBinding.instance.scheduleFrame();
        _select(category, tries - 1);
      }
    });
  }

  /// The list is shown for a category that is not here (any more): the
  /// address follows, or Back would go from the list to the list.
  void _forget(String id) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && widget.openId == id) context.tabsRouter.navigate(widget.routeOf(null));
  });

  FocusNode? _firstIn(BuildContext within) {
    final box = within.findRenderObject();
    if (box is! RenderBox || !box.attached) return null;
    final area = (box.localToGlobal(Offset.zero) & box.size).inflate(1);
    final nodes =
        _page.traversalDescendants
            .where((node) => node.canRequestFocus && node.context != null && area.contains(node.rect.center))
            .toList()
          ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
    return nodes.firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.categories
        .where((category) => category.id == widget.openId && category.onOpen == null)
        .firstOrNull;
    if (open == null && widget.openId != null) _forget(widget.openId!);
    return Focus(
      focusNode: _page,
      child: open == null
          ? SettingsScaffold(
              key: const ValueKey('categories'),
              label: widget.label,
              items: settingsListGroup(context, null, [
                for (final category in widget.categories)
                  KeyedSubtree(
                    key: _rows.putIfAbsent(category.id, GlobalKey.new),
                    child: SettingsCategoryTile(
                      category: category,
                      onTap: category.onOpen ?? () => context.tabsRouter.navigate(widget.routeOf(category.id)),
                    ),
                  ),
              ]),
            )
          : SettingsScaffold(
              key: ValueKey(open.id),
              label: open.title,
              titleNested: true,
              onBack: () => Navigator.of(context).maybePop(),
              items: open.rowsUnderTitle,
            ),
    );
  }
}

/// A category's entry in its page's list.
class SettingsCategoryTile extends StatelessWidget {
  const SettingsCategoryTile({required this.category, required this.onTap, super.key});

  final SettingsCategory category;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final summary = category.summary(context);
    return SettingsListTile(
      icon: category.icon,
      label: Text(category.title),
      subLabel: summary.isEmpty ? null : Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap,
    );
  }
}
