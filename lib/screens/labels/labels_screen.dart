import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_card.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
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
          sliver: SliverLabelGrid(labels: labels),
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
