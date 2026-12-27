import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_rule_editor.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';

/// [labels] as cards, in as many columns as fit.
class SliverLabelGrid extends StatelessWidget {
  const SliverLabelGrid({required this.labels, super.key});

  final List<MediaLabel> labels;

  @override
  Widget build(BuildContext context) => SliverGrid.builder(
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 460,
      mainAxisExtent: 124,
      crossAxisSpacing: 16,
      mainAxisSpacing: 12,
    ),
    itemCount: labels.length,
    itemBuilder: (context, index) => LabelCard(key: ValueKey(labels[index].id), label: labels[index]),
  );
}

/// A label with its first three posters, and how much is in it.
class LabelCard extends ConsumerWidget {
  const LabelCard({required this.label, super.key});

  final MediaLabel label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    final contents = ref.watch(labelContentsProvider((id: label.id, row: true)));
    final theme = Theme.of(context);
    final count = contents == null
        ? 0
        : contents.complete && !contents.more
        ? contents.items.length
        : contents.marked - contents.watched.length;
    return Row(
      spacing: 4,
      children: [
        Expanded(
          child: LookButton(
            role: LookRole.row,
            height: 124,
            padding: const EdgeInsets.all(8),
            onFocusChanged: (focused) {
              if (focused) context.ensureVisible();
            },
            onTap: () => context.router.push(LabelRoute(labelId: label.id)),
            child: Row(
              spacing: 16,
              children: [
                _Fan(items: contents?.items.take(3).toList() ?? const [], icon: label.lineIcon),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Row(
                        spacing: 8,
                        children: [
                          Icon(label.boldIcon, size: 18),
                          Flexible(
                            child: Text(
                              label.title(context),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: DefaultTextStyle.of(context).style.color,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        [
                          l10n.labelTitleCount(count),
                          if (label.rule != null) l10n.labelFillsItself,
                          if (!ref.watch(homeRowsProvider).shows('${HomeRowKeys.label}${label.id}'))
                            l10n.labelNotOnHome,
                          if (ref
                              .watch(barArrangementProvider(barKindOf(context)))
                              .shows('${HomeRowKeys.label}${label.id}'))
                            barKindOf(context) == BarKind.phone ? l10n.arrangeBarHas : l10n.arrangeSideBarHas,
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        LookMenuButton(
          role: LookRole.plain,
          items: (context) => [
            ItemActionButton(
              icon: const Icon(IconsaxPlusLinear.edit_2),
              label: Text(l10n.labelEdit),
              action: () => showLabelEditor(context, label),
            ),
            ...labelPlaceActions(context, ref, label.id),
            if (!label.isWatchLater)
              ItemActionButton(
                icon: const Icon(IconsaxPlusLinear.filter),
                label: Text(l10n.labelFilters),
                action: () => showLabelFilters(context, label),
              ),
            if (!label.isWatchLater)
              ItemActionButton(
                icon: const Icon(IconsaxPlusLinear.trash),
                label: Text(l10n.labelDelete),
                danger: true,
                action: () => deleteLabel(context, label),
              ),
          ],
        ),
      ],
    );
  }
}

/// Up to three posters, the first one in front.
class _Fan extends StatelessWidget {
  const _Fan({required this.items, required this.icon});

  final List<ItemBaseModel> items;
  final IconData icon;

  static const _width = 138.0;
  static const _front = Size(64, 96);
  static const _back = Size(56, 84);

  Widget _poster(BuildContext context, int index) {
    final size = index == 0 ? _front : _back;
    return Container(
      width: size.width,
      height: size.height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: FladderImage(image: items[index].images?.primary),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: _width,
        height: 108,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: items.isEmpty
            ? Icon(icon, size: 28, color: Theme.of(context).colorScheme.onSurfaceVariant)
            : Stack(
                alignment: Alignment.center,
                children: [
                  if (items.length > 1) Positioned(left: 6, child: _poster(context, 1)),
                  if (items.length > 2) Positioned(right: 6, child: _poster(context, 2)),
                  _poster(context, 0),
                ],
              ),
      ),
    );
  }
}
