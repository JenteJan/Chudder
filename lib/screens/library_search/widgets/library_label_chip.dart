import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/labels/label_rule_filters.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/widgets/shared/anchored_popover.dart';
import 'package:chudder/widgets/shared/button_group.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';

/// Makes a label that fills itself by [filters] over the libraries [shown],
/// and opens it.
Future<void> makeLabelOfFilters(
  BuildContext context, {
  required LibraryFilterModel filters,
  required Iterable<String> shown,
  String name = '',
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final router = context.router;
  final byHand = _byHand(container.read(labelsProvider).labels);
  final rule = filters.toLabelRule(shown: shown, libraries: container.read(labelLibrariesProvider), byHand: byHand);
  final id = await showNewLabel(
    context,
    name: name,
    rule: rule.isEmpty ? null : rule,
    sort: rule.isEmpty ? LabelSort.added : filters.labelSort,
    note: filters.hasMoreThanLabelRule(byHand: byHand) ? context.localized.labelLeftOut : null,
  );
  if (id != null) router.push(LabelRoute(labelId: id));
}

/// The labels a rule can ask about.
Set<String> _byHand(Iterable<MediaLabel> labels) => {
  for (final label in labels)
    if (label.rule == null) label.id,
};

/// The account's labels in a library's filter row: to narrow by, to make one
/// of the filters that are on, and the way to all of them.
class LibraryLabelChip extends ConsumerWidget {
  const LibraryLabelChip({required this.libraryProvider, required this.results, super.key});

  final LibrarySearchNotifier libraryProvider;
  final LibrarySearchModel results;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The panel's own context goes with it.
    final page = context;
    ref.watch(labelsProvider.select((book) => book.records));
    final labels = ref.read(labelsProvider).labels;
    final l10n = context.localized;
    final on = results.filters.labels.included.toSet();
    final picked = labels.where((label) => on.contains(label.id)).toList();
    final shown = results.views.included.map((view) => view.id).toList();
    final rule = results.filters.toLabelRule(
      shown: shown,
      libraries: ref.watch(labelLibrariesProvider),
      byHand: _byHand(labels),
    );

    return AnchoredPopover(
      width: 340,
      maxHeight: 520,
      anchorBuilder: (context, controller) => ExpressiveButton(
        isSelected: picked.isNotEmpty,
        icon: Icon(picked.isEmpty ? IconsaxPlusLinear.tag : IconsaxPlusBold.tag),
        label: Text(
          picked.isEmpty
              ? l10n.labelsTitle
              : [picked.first.title(context), if (picked.length > 1) '+${picked.length - 1}'].join(' '),
        ),
        dropDown: true,
        open: controller.isOpen,
        onPressed: controller.toggle,
      ),
      popoverBuilder: (context, controller) {
        void leave(VoidCallback then) {
          controller.close();
          then();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PopoverHeader(
              title: Text(l10n.labelsTitle),
              onClear: on.isEmpty ? null : () => libraryProvider.setLabels(const {}),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final label in labels)
                      PopoverOption(
                        key: ValueKey(label.id),
                        multiSelect: true,
                        selected: on.contains(label.id),
                        label: Row(
                          spacing: 12,
                          children: [
                            Icon(label.lineIcon),
                            Flexible(child: Text(label.title(context))),
                          ],
                        ),
                        onTap: () => libraryProvider.setLabels({
                          for (final other in labels)
                            if (on.contains(other.id) != (other.id == label.id)) other.id: true,
                        }),
                      ),
                  ],
                ),
              ),
            ),
            const Divider(),
            // A folder is no part of what a label can ask.
            if (results.folderOverwrite.isEmpty)
              LookActionRow(
                title: rule.isEmpty ? l10n.labelNewWithFilters : l10n.labelFromFilters,
                subtitle: rule.isEmpty ? null : rule.describe(l10n, ref.read(labelsProvider).names(l10n)),
                leading: const Icon(IconsaxPlusLinear.add),
                onTap: () => leave(() => makeLabelOfFilters(page, filters: results.filters, shown: shown)),
              ),
            LookActionRow(
              title: l10n.labelsMine,
              leading: const Icon(IconsaxPlusLinear.tag),
              chevron: true,
              onTap: () => leave(() => page.router.push(const LabelsRoute())),
            ),
            const SizedBox(height: 6),
          ],
        );
      },
    );
  }
}

/// The least a title was given, by the audience and by Rotten Tomatoes.
class LibraryScoreChip extends StatelessWidget {
  const LibraryScoreChip({required this.libraryProvider, required this.filters, super.key});

  final LibrarySearchNotifier libraryProvider;
  final LibraryFilterModel filters;

  static const _audience = <double>[6, 7, 8];
  static const _critics = <double>[60, 75, 90];

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final audience = filters.minCommunityRating, critics = filters.minCriticRating;
    final on = [if (audience != null) '${scoreText(audience)}+', if (critics != null) '${scoreText(critics)}%+'];

    Widget steps(List<double> steps, double? own, String unit, ValueChanged<double?> pick) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final step in steps)
            LookChip(
              selected: own == step,
              label: Text(l10n.filterScoreFrom('${scoreText(step)}$unit')),
              onTap: () => pick(own == step ? null : step),
            ),
        ],
      ),
    );

    return AnchoredPopover(
      width: 340,
      anchorBuilder: (context, controller) => ExpressiveButton(
        isSelected: on.isNotEmpty,
        icon: on.isEmpty ? null : const Icon(IconsaxPlusBold.star_1),
        label: Text(on.isEmpty ? l10n.filterScore : on.join(' · ')),
        dropDown: true,
        open: controller.isOpen,
        onPressed: controller.toggle,
      ),
      popoverBuilder: (context, controller) => SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PopoverHeader(
              title: Text(l10n.filterScore),
              onClear: on.isEmpty ? null : () => libraryProvider.setScores(audience: null, critics: null),
            ),
            LookSectionLabel(l10n.filterAudienceScore, padding: const EdgeInsets.fromLTRB(16, 4, 16, 6)),
            steps(_audience, audience, '', (value) => libraryProvider.setScores(audience: value, critics: critics)),
            LookSectionLabel(l10n.filterCriticsScore),
            steps(_critics, critics, '%', (value) => libraryProvider.setScores(audience: audience, critics: value)),
          ],
        ),
      ),
    );
  }
}
