import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_card.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/scroll_when_short.dart';

/// The labels called something like [query]; all of them for nothing typed.
List<MediaLabel> _called(BuildContext context, WidgetRef ref, String query) {
  ref.watch(labelsProvider.select((book) => book.records));
  final wanted = foldLabelName(query);
  return ref
      .read(labelsProvider)
      .labels
      .where((label) => foldLabelName(label.title(context)).contains(wanted))
      .toList();
}

/// The labels a search finds, as cards. With nothing typed all of them, and
/// the way to where they are made and changed.
class SliverSearchLabels extends ConsumerWidget {
  const SliverSearchLabels({required this.query, super.key});

  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = _called(context, ref, query);
    if (labels.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 24),
          child: noResultsState(context, query: query),
        ),
      );
    }
    final grid = SliverLabelGrid(labels: labels);
    if (query.trim().isNotEmpty) return grid;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(child: LookSectionLabel(context.localized.labelsMine, large: true, padding: EdgeInsets.zero)),
                LookButton(
                  role: LookRole.plain,
                  icon: const Icon(IconsaxPlusLinear.edit_2),
                  onTap: () => context.router.push(const LabelsRoute()),
                  child: Text(context.localized.labelsManage),
                ),
              ],
            ),
          ),
        ),
        grid,
      ],
    );
  }
}

/// The labels in a line over the titles: those called what is searched for,
/// or all of them while nothing is typed.
class SearchLabelChips extends ConsumerWidget {
  const SearchLabelChips({required this.query, required this.padding, super.key});

  final String query;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = query.trim().isEmpty;
    // Signs alone are no name.
    final labels = !all && foldLabelName(query).isEmpty ? const <MediaLabel>[] : _called(context, ref, query);
    if (labels.isEmpty) return const SizedBox.shrink();
    void seen(BuildContext chip, bool focused) {
      if (focused) chip.ensureVisible();
    }

    return ScrollWhenShort(
      scrollDirection: Axis.horizontal,
      child: Padding(
        padding: padding.copyWith(top: 12, bottom: 4),
        child: Row(
          spacing: 8,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: Text(context.localized.labelsFound, style: Theme.of(context).textTheme.titleSmall),
            ),
            for (final label in labels)
              Builder(
                key: ValueKey('search-label-${label.id}'),
                builder: (chip) => LookChip(
                  icon: Icon(label.boldIcon),
                  label: Text(label.title(context)),
                  onFocusChanged: (focused) => seen(chip, focused),
                  onTap: () => context.router.push(LabelRoute(labelId: label.id)),
                ),
              ),
            if (all)
              Builder(
                builder: (chip) => LookChip(
                  icon: const Icon(IconsaxPlusLinear.edit_2),
                  label: Text(context.localized.labelsManage),
                  onFocusChanged: (focused) => seen(chip, focused),
                  onTap: () => context.router.push(const LabelsRoute()),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
