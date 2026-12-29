import 'package:flutter/material.dart';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

/// The filters [label] fills itself by, or only its [part]; every press counts
/// at once, and afterwards there is the way back to what it was.
Future<void> showLabelFilters(BuildContext context, MediaLabel label, {LabelRulePart? part}) async {
  // The chip this was opened from may be gone once it closes.
  final site = ActionSite.of(context);
  final container = site.container;
  final labels = container.read(labelsProvider.notifier);
  final l10n = context.localized;
  var cleared = false;
  final before = container.read(labelsProvider).label(label.id)?.rule;
  final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
  await showLabelRule(
    context,
    title: part?.label(l10n) ?? l10n.labelFiltersOf(label.title(context)),
    rule: before,
    part: part,
    own: label.id,
    onChanged: (rule) {
      // Without any filters left it is one to fill by hand, starting from what
      // was in it. That is looked up as this closes; until then they stand.
      cleared = rule.isEmpty && before != null;
      if (!cleared) labels.setRule(label.id, rule);
    },
  );
  if (cleared) return stopFilling(site, label, before!, remote: remote);
  final after = container.read(labelsProvider).label(label.id);
  // A remote cannot reach a button in a toast.
  if (after == null || after.rule == before || remote) return;
  FladderSnack.show(
    l10n.labelFiltersChanged(after.titleIn(l10n)),
    context: site.context,
    tag: LabelRuleEditor,
    actionLabel: l10n.labelUndo,
    onActionPressed: () => labels.setRule(label.id, before),
  );
}

/// Chooses filters, starting from [rule].
Future<void> showLabelRule(
  BuildContext context, {
  required LabelRule? rule,
  required ValueChanged<LabelRule> onChanged,
  LabelRulePart? part,
  String? own,
  String? title,
}) {
  title ??= context.localized.labelFilters;
  if (AdaptiveLayout.viewSizeOf(context) < ViewSize.tablet) {
    return showLookModalBottomSheet(
      context: context,
      builder: (_) => LookSheet(
        title: title,
        child: LabelRuleEditor(rule: rule ?? LabelRule(), part: part, own: own, onChanged: onChanged, dialog: false),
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
        child: LabelRuleEditor(rule: rule ?? LabelRule(), part: part, own: own, onChanged: onChanged, dialog: true),
      ),
    ),
  );
}

class LabelRuleEditor extends ConsumerStatefulWidget {
  const LabelRuleEditor({
    required this.rule,
    required this.onChanged,
    required this.dialog,
    this.part,
    this.own,
    super.key,
  });

  final LabelRule rule;
  final ValueChanged<LabelRule> onChanged;
  final bool dialog;

  /// The one thing to choose here, or null for all of them.
  final LabelRulePart? part;

  /// The label these are for, which cannot ask about itself.
  final String? own;

  @override
  ConsumerState<LabelRuleEditor> createState() => _LabelRuleEditorState();
}

class _LabelRuleEditorState extends ConsumerState<LabelRuleEditor> {
  late LabelRule _rule = widget.rule;

  /// Genres that were on when this opened stay where they are.
  late final List<String> _first = [...widget.rule.genres, ...widget.rule.notGenres];
  bool _allGenres = false;

  /// How many matched before the last press, until it is known how many now.
  int? _count;

  /// The first of them, as [_count].
  List<ItemBaseModel> _shown = const [];

  static const _genresAtFirst = 12;

  void _set(LabelRule rule) {
    setState(() => _rule = rule);
    widget.onChanged(rule);
  }

  Widget _chips(LabelRulePart part, List<Widget> chips) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.part == null) LookSectionLabel(part.label(context.localized)),
      if (part == LabelRulePart.genres || part == LabelRulePart.labels)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            context.localized.labelRuleNotHint,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
      Padding(
        padding: LookRowMetrics.inset,
        child: Wrap(spacing: 8, runSpacing: 8, children: chips),
      ),
    ],
  );

  Widget _chip(String label, bool on, LabelRule Function() next, {Widget? icon}) => Builder(
    builder: (cell) => LookChip(
      selected: on,
      icon: icon,
      label: Text(label),
      onFocusChanged: (focused) {
        if (focused) cell.ensureVisible();
      },
      onTap: () => _set(next()),
    ),
  );

  /// One of several to have or, chosen once more, to have none of: on, left
  /// out, off.
  Widget _eitherWay(
    String value,
    String name, {
    required List<String> on,
    required List<String> not,
    required LabelRule Function(List<String> on, List<String> not) next,
    Widget? icon,
  }) {
    List<String> without(List<String> values) => [
      for (final other in values)
        if (other != value) other,
    ];
    final isOn = on.contains(value), isNot = not.contains(value);
    return _chip(
      isNot ? context.localized.labelRuleNot(name) : name,
      isOn || isNot,
      () => isOn
          ? next(without(on), [...not, value])
          : isNot
          ? next(on, without(not))
          : next([...on, value], not),
      icon: isNot ? const Icon(IconsaxPlusLinear.minus_cirlce) : icon,
    );
  }

  List<Widget> _genreChips() {
    final here = ref.watch(labelGenresProvider).value ?? const <String>[];
    final chosen = {..._rule.genres, ..._rule.notGenres};
    final all = {..._first, ...chosen, ...here}.toList();
    final short = !_allGenres && all.length > _genresAtFirst + 2;
    final shown = short
        ? [
            for (final (index, genre) in all.indexed)
              if (index < _genresAtFirst || chosen.contains(genre)) genre,
          ]
        : all;
    return [
      for (final genre in shown)
        _eitherWay(
          genre,
          genre,
          on: _rule.genres,
          not: _rule.notGenres,
          next: (on, not) => _rule.withGenres(on).withNotGenres(not),
        ),
      if (short)
        Builder(
          builder: (cell) => LookChip(
            icon: const Icon(IconsaxPlusLinear.arrow_down_1),
            label: Text(context.localized.labelRuleMoreGenres),
            onFocusChanged: (focused) {
              if (focused) cell.ensureVisible();
            },
            onTap: () => setState(() => _allGenres = true),
          ),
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
    final own = _rule.years;
    return [
      for (final span in [...own.where((span) => !spans.contains(span)), ...spans])
        _chip(
          labelYears(l10n, span.$1, span.$2)!,
          own.contains(span),
          () => _rule.withYears(own.contains(span) ? own.where((other) => other != span) : [...own, span]),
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

  /// The labels filled by hand, and those asked about that are so no more.
  List<Widget> _labelChips() {
    final l10n = context.localized;
    final book = ref.watch(labelsProvider);
    final chosen = {..._rule.labels, ..._rule.notLabels};
    return [
      for (final label in book.labels)
        if (label.id != widget.own && (label.rule == null || chosen.remove(label.id)))
          _eitherWay(
            label.id,
            label.title(context),
            on: _rule.labels,
            not: _rule.notLabels,
            next: (on, not) => _rule.withLabels(on).withNotLabels(not),
            icon: Icon(label.lineIcon),
          ),
      for (final id in chosen)
        if (book.label(id) == null)
          _chip(
            l10n.labelRuleGone,
            true,
            () => _rule
                .withLabels(_rule.labels.where((other) => other != id))
                .withNotLabels(_rule.notLabels.where((other) => other != id)),
            icon: const Icon(IconsaxPlusLinear.minus_cirlce),
          ),
    ];
  }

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

  /// The choices of [part]; the selection of a remote starts on the [first].
  List<Widget> _chipsOf(LabelRulePart part, {required bool first}) {
    final l10n = context.localized;
    final chips = switch (part) {
      LabelRulePart.kind => [
        for (final shows in const [false, true])
          _chip(
            (shows ? FladderItemType.series : FladderItemType.movie).label(l10n, count: 2),
            _rule.series == shows,
            () => _rule.withSeries(_rule.series == shows ? null : shows),
          ),
      ],
      LabelRulePart.watched => [
        for (final watched in LabelRuleWatched.values)
          _chip(
            watched.label(l10n),
            _rule.watched == watched,
            () => _rule.withWatched(_rule.watched == watched ? null : watched),
          ),
        _chip(l10n.favorites, _rule.favourite, () => _rule.withFavourite(!_rule.favourite)),
      ],
      LabelRulePart.status => [
        for (final status in LabelRuleStatus.values)
          _chip(
            status.label(l10n),
            _rule.status == status,
            () => _rule.withStatus(_rule.status == status ? null : status),
          ),
      ],
      LabelRulePart.genres => _genreChips(),
      LabelRulePart.score => _numbers<double>(
        const [6, 7, 7.5, 8],
        _rule.score,
        (value) => l10n.filterScoreFrom(scoreText(value)),
        _rule.withScore,
      ),
      LabelRulePart.critics => _numbers<double>(
        const [60, 75, 90],
        _rule.critics,
        (value) => l10n.filterScoreFrom('${scoreText(value)}%'),
        _rule.withCritics,
      ),
      LabelRulePart.year => _yearChips(),
      LabelRulePart.length => [
        ..._numbers<int>(
          const [30, 60, 90, 120],
          _rule.minutes,
          l10n.labelRuleMinutes,
          (minutes) => _rule.withMinutes(minutes).withLonger(null),
        ),
        ..._numbers<int>(
          const [120],
          _rule.longer,
          l10n.labelRuleLonger,
          (minutes) => _rule.withLonger(minutes).withMinutes(null),
        ),
      ],
      LabelRulePart.added => _numbers<int>(const [7, 30, 90], _rule.days, l10n.labelRuleDays, _rule.withDays),
      LabelRulePart.labels => _labelChips(),
      LabelRulePart.other => _others(),
    };
    return [
      for (final (index, chip) in chips.indexed)
        if (first && index == 0) _FirstChoice(child: chip) else chip,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final theme = Theme.of(context);
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final titles = <ItemBaseModel>[];
    if (_rule.isEmpty) {
      _count = null;
      _shown = const [];
    } else {
      final matches = ref.watch(labelMatchesProvider((rule: _rule, sort: LabelSort.added, row: false)));
      if (!matches.loading) {
        _count = matches.total;
        _shown = LabelContents.filtered(
          LabelBook.empty,
          MediaLabel(id: '', rule: _rule, rowSort: LabelSort.added),
          const LabelItemsState(),
          matches,
          clock.now(),
          limit: _Preview.titles,
        ).items;
      }
      titles.addAll(_shown);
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
              if (widget.part == null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    l10n.labelFiltersIntro,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              for (final part in widget.part == null ? LabelRulePart.values : [widget.part!])
                if (_chipsOf(part, first: remote && part == (widget.part ?? LabelRulePart.kind)) case final chips
                    when chips.isNotEmpty)
                  _chips(part, chips),
            ],
          ),
        ),
        // Where there is height for both the choices and what comes of them.
        if (MediaQuery.sizeOf(context).height >= 640)
          Padding(
            padding: EdgeInsets.fromLTRB(widget.dialog ? 0 : LookSheet.gutter, 8, widget.dialog ? 0 : LookSheet.gutter, 0),
            child: _Preview(items: titles),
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
              if (widget.part == null && !_rule.isEmpty)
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

/// Has the selection of a remote when the choices open.
class _FirstChoice extends StatefulWidget {
  const _FirstChoice({required this.child});

  final Widget child;

  @override
  State<_FirstChoice> createState() => _FirstChoiceState();
}

class _FirstChoiceState extends State<_FirstChoice> {
  final _scope = FocusNode(skipTraversal: true, canRequestFocus: false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scope.descendants.where((node) => node.canRequestFocus).firstOrNull?.requestFocus();
    });
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(focusNode: _scope, child: widget.child);
}

/// The posters of the first titles the filters let in. As high without any,
/// so nothing moves under a finger that is choosing.
class _Preview extends StatelessWidget {
  const _Preview({required this.items});

  static const titles = 12;
  static const _height = 84.0;
  static const _gap = 6.0;

  final List<ItemBaseModel> items;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: _height,
      child: LayoutBuilder(
        builder: (context, box) {
          const width = _height * 2 / 3;
          final room = ((box.maxWidth + _gap) / (width + _gap)).floor().clamp(1, titles);
          return Row(
            spacing: _gap,
            children: [
              for (var at = 0; at < room; at++)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: width,
                    height: _height,
                    child: ColoredBox(
                      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.06),
                      child: at < items.length
                          ? FladderImage(
                              key: ValueKey(items[at].id),
                              image: items[at].getPosters?.primary ?? items[at].images?.primary,
                              decodeToLayout: true,
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}
