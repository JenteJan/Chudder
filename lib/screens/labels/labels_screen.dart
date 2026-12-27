import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';

/// Every label, with what is in it in a glance; new ones, and the way back
/// for deleted ones.
@RoutePage()
class LabelsScreen extends ConsumerWidget {
  const LabelsScreen({super.key});

  Future<void> _new(BuildContext context, {String name = '', String icon = 'tag'}) async {
    final router = context.router;
    final id = await showNewLabel(context, name: name, icon: icon);
    if (id != null) router.push(LabelRoute(labelId: id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // What is in them is each card's own business.
    ref.watch(labelsProvider.select((book) => book.records));
    final book = ref.read(labelsProvider);
    final labels = book.labels;
    final now = clock.now();
    final deleted = book.deletedLabels(now);
    final offline = ref.watch(offlineStateProvider);
    final l10n = context.localized;
    final theme = Theme.of(context);
    final ideas = labelIdeas(
      context,
    ).where((idea) => book.named(idea.$1, watchLater: l10n.labelWatchLater) == null).toList();
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;

    return DetailScaffold(
      label: l10n.labelsMine,
      onRefresh: () async {
        // Heard of as it comes: the page is here without it.
        ref.read(labelsProvider.notifier).sync().ignore();
        await ref.read(labelItemsProvider.notifier).refreshHome();
      },
      content: (context, padding) => Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            SizedBox(height: MediaQuery.paddingOf(context).top + AdaptiveLayout.of(context).topBarHeight + 60),
            DetailTitleLine(
              child: Text(
                l10n.labelsMine,
                style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            Text(
              offline ? l10n.labelsOffline : l10n.labelsIntro,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            LookButton(
              role: LookRole.primary,
              autofocus: remote,
              icon: const Icon(IconsaxPlusLinear.add),
              onTap: () => _new(context),
              child: Text(l10n.labelNew),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
      slivers: (context, padding) => [
        SliverPadding(
          padding: padding,
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 460,
              mainAxisExtent: 124,
              crossAxisSpacing: 16,
              mainAxisSpacing: 12,
            ),
            itemCount: labels.length,
            itemBuilder: (context, index) => _LabelCard(key: ValueKey(labels[index].id), label: labels[index]),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: padding.copyWith(top: 24, bottom: 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (ideas.isNotEmpty) ...[
                  LookSectionLabel(l10n.labelIdeas, padding: const EdgeInsets.only(bottom: 10)),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (name, icon) in ideas)
                        LookChip(
                          icon: const Icon(IconsaxPlusLinear.add),
                          label: Text(name),
                          onFocusChanged: (focused) {
                            if (focused) context.ensureVisible();
                          },
                          onTap: () => _new(context, name: name, icon: icon),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],
                if (deleted.isNotEmpty) ...[
                  LookSectionLabel(l10n.labelsDeleted, padding: const EdgeInsets.only(bottom: 6)),
                  for (final label in deleted)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: LookActionRow(
                          key: ValueKey('deleted-${label.id}'),
                          title: label.title(context),
                          leading: Icon(label.lineIcon),
                          subtitle: l10n.labelDaysLeft(book.daysLeft(label.id, now)),
                          value: l10n.labelRestore,
                          onTap: () => ref.read(labelsProvider.notifier).restore(label.id),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A label with its first three posters, and how much is in it.
class _LabelCard extends ConsumerWidget {
  const _LabelCard({required this.label, super.key});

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
                        [l10n.labelTitleCount(count), if (!label.onHome) l10n.labelNotOnHome].join(' · '),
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
