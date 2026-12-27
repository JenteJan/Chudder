import 'package:flutter/material.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

/// The filters [label] fills itself by; every press counts at once.
Future<void> showLabelFilters(BuildContext context, MediaLabel label) {
  final labels = ProviderScope.containerOf(context, listen: false).read(labelsProvider.notifier);
  return showLabelRule(
    context,
    title: context.localized.labelFiltersOf(label.title(context)),
    rule: label.rule,
    onChanged: (rule) => labels.setRule(label.id, rule),
  );
}

/// Chooses filters, starting from [rule].
Future<void> showLabelRule(
  BuildContext context, {
  required LabelRule? rule,
  required ValueChanged<LabelRule> onChanged,
  String? title,
}) {
  title ??= context.localized.labelFilters;
  if (AdaptiveLayout.viewSizeOf(context) < ViewSize.tablet) {
    return showLookModalBottomSheet(
      context: context,
      builder: (_) => LookSheet(
        title: title,
        child: LabelRuleEditor(rule: rule ?? LabelRule(), onChanged: onChanged, dialog: false),
      ),
    );
  }
  return showDialogAdaptive(
    context: context,
    builder: (dialog) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: ActionContent(
        title: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(title!, style: LookPanel.titleStyle(dialog)),
        ),
        child: LabelRuleEditor(rule: rule ?? LabelRule(), onChanged: onChanged, dialog: true),
      ),
    ),
  );
}

class LabelRuleEditor extends ConsumerStatefulWidget {
  const LabelRuleEditor({required this.rule, required this.onChanged, required this.dialog, super.key});

  final LabelRule rule;
  final ValueChanged<LabelRule> onChanged;
  final bool dialog;

  @override
  ConsumerState<LabelRuleEditor> createState() => _LabelRuleEditorState();
}

class _LabelRuleEditorState extends ConsumerState<LabelRuleEditor> {
  late LabelRule _rule = widget.rule;

  /// Genres that were on when this opened stay where they are.
  late final List<String> _first = widget.rule.genres;
  bool _allGenres = false;

  /// How many matched before the last press, until it is known how many now.
  int? _count;

  static const _genresAtFirst = 12;

  void _set(LabelRule rule) {
    setState(() => _rule = rule);
    widget.onChanged(rule);
  }

  Widget _chips(String title, List<Widget> chips) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LookSectionLabel(title),
      Padding(
        padding: LookRowMetrics.inset,
        child: Wrap(spacing: 8, runSpacing: 8, children: chips),
      ),
    ],
  );

  Widget _chip(String label, bool on, LabelRule Function() next, {bool autofocus = false, Widget? icon}) => Builder(
    builder: (cell) => LookChip(
      selected: on,
      autofocus: autofocus,
      icon: icon,
      label: Text(label),
      onFocusChanged: (focused) {
        if (focused) cell.ensureVisible();
      },
      onTap: () => _set(next()),
    ),
  );

  List<Widget> _genreChips() {
    final here = ref.watch(labelGenresProvider).value ?? const <String>[];
    final all = {..._first, ..._rule.genres, ...here}.toList();
    final short = !_allGenres && all.length > _genresAtFirst + 2;
    final shown = short
        ? [
            for (final (index, genre) in all.indexed)
              if (index < _genresAtFirst || _rule.genres.contains(genre)) genre,
          ]
        : all;
    return [
      for (final genre in shown)
        _chip(
          genre,
          _rule.genres.contains(genre),
          () => _rule.withGenres(
            _rule.genres.contains(genre) ? _rule.genres.where((other) => other != genre) : [..._rule.genres, genre],
          ),
        ),
      if (short)
        LookChip(
          icon: const Icon(IconsaxPlusLinear.arrow_down_1),
          label: Text(context.localized.labelRuleMoreGenres),
          onTap: () => setState(() => _allGenres = true),
        ),
    ];
  }

  List<Widget> _yearChips() {
    final l10n = context.localized;
    final decade = clock.now().year ~/ 10 * 10;
    final spans = <(int?, int?)>[
      (decade, null),
      for (var from = decade - 10; from >= decade - 40; from -= 10) (from, from + 9),
      (null, decade - 41),
    ];
    final own = (_rule.from, _rule.to);
    final known = own == (null, null) || spans.contains(own);
    return [
      for (final span in [if (!known) own, ...spans])
        _chip(
          labelYears(l10n, span.$1, span.$2)!,
          own == span,
          () => own == span ? _rule.withYears(null, null) : _rule.withYears(span.$1, span.$2),
        ),
    ];
  }

  /// One of a few numbers, with one set elsewhere that is none of them.
  List<Widget> _numbers<T extends num>(
    List<T> steps,
    T? own,
    String Function(T value) label,
    LabelRule Function(T? value) next,
  ) => [
    for (final step in [if (own != null && !steps.contains(own)) own, ...steps])
      _chip(label(step), step == own, () => next(step == own ? null : step)),
  ];

  /// What came from a library's filters and is only taken out here.
  List<Widget> _others() {
    final l10n = context.localized;
    Widget out(String label, LabelRule Function() next) =>
        _chip(label, true, next, icon: const Icon(IconsaxPlusLinear.minus_cirlce));
    final names = {for (final library in ref.watch(labelLibrariesProvider)) library.id: library.name};
    return [
      if (_rule.text.isNotEmpty) out(l10n.labelRuleText(_rule.text), () => _rule.withText('')),
      for (final studio in _rule.studios)
        out(studio, () => _rule.withStudios(_rule.studios.where((other) => other != studio))),
      for (final tag in _rule.tags) out(tag, () => _rule.withTags(_rule.tags.where((other) => other != tag))),
      for (final age in _rule.ages) out(age, () => _rule.withAges(_rule.ages.where((other) => other != age))),
      for (final library in _rule.libraries)
        out(
          l10n.labelRuleLibrary(names[library] ?? '?'),
          () => _rule.withLibraries(_rule.libraries.where((other) => other != library)),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final theme = Theme.of(context);
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final others = _others();
    final genres = _genreChips();
    if (_rule.isEmpty) {
      _count = null;
    } else {
      final matches = ref.watch(labelMatchesProvider((rule: _rule, sort: LabelSort.added, row: false)));
      if (!matches.loading) _count = matches.total;
    }
    final count = _count;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  l10n.labelFiltersIntro,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
              _chips(l10n.labelRuleKind, [
                for (final shows in const [false, true])
                  _chip(
                    (shows ? FladderItemType.series : FladderItemType.movie).label(l10n, count: 2),
                    _rule.series == shows,
                    () => _rule.withSeries(_rule.series == shows ? null : shows),
                    autofocus: remote && !shows,
                  ),
              ]),
              _chips(l10n.labelRuleWatched, [
                for (final watched in LabelRuleWatched.values)
                  _chip(
                    watched.label(l10n),
                    _rule.watched == watched,
                    () => _rule.withWatched(_rule.watched == watched ? null : watched),
                  ),
                _chip(l10n.favorites, _rule.favourite, () => _rule.withFavourite(!_rule.favourite)),
              ]),
              if (genres.isNotEmpty) _chips(l10n.genre(2), genres),
              _chips(
                l10n.filterAudienceScore,
                _numbers<double>(
                  const [6, 7, 8],
                  _rule.score,
                  (value) => l10n.filterScoreFrom(scoreText(value)),
                  _rule.withScore,
                ),
              ),
              _chips(
                l10n.filterCriticsScore,
                _numbers<double>(
                  const [60, 75, 90],
                  _rule.critics,
                  (value) => l10n.filterScoreFrom('${scoreText(value)}%'),
                  _rule.withCritics,
                ),
              ),
              _chips(l10n.labelRuleYear, _yearChips()),
              _chips(
                l10n.labelRuleLength,
                _numbers<int>(const [60, 90, 120], _rule.minutes, l10n.labelRuleMinutes, _rule.withMinutes),
              ),
              if (others.isNotEmpty) _chips(l10n.labelRuleOther, others),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.dialog ? 0 : LookSheet.gutter,
            8,
            widget.dialog ? 0 : LookSheet.gutter,
            0,
          ),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: Text(
                  count == null ? '' : (count == 0 ? l10n.labelNoneMatch : l10n.labelTitleCount(count)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (!_rule.isEmpty)
                LookIconButton(
                  tooltip: l10n.labelFiltersClear,
                  icon: const Icon(IconsaxPlusLinear.filter_remove),
                  onTap: () => _set(LabelRule()),
                ),
              LookDialogAction(label: l10n.done, onTap: () => Navigator.of(context).pop()),
            ],
          ),
        ),
      ],
    );
  }
}
