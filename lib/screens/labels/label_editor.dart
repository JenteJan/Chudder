import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_rule_editor.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

/// Makes a label, starting from [name] and [icon] when those were suggested,
/// and filling itself by [rule] when that is given; [note] is something to
/// know about it. Returns its id, or null when nothing was made.
Future<String?> showNewLabel(
  BuildContext context, {
  String name = '',
  String icon = 'tag',
  LabelRule? rule,
  LabelSort sort = LabelSort.added,
  String? note,
}) async {
  final draft = _Draft(name: name, icon: icon)
    ..rule = rule
    ..sort = sort
    ..note = note;
  await _show(context, draft, title: context.localized.labelNew);
  return draft.made;
}

/// Changes a label. Everything counts as it is pressed; its name once this
/// closes, as half a name is none.
Future<void> showLabelEditor(BuildContext context, MediaLabel label) async {
  final site = ActionSite.of(context);
  final draft = _Draft(id: label.id, name: label.titleIn(site.l10n), icon: label.icon);
  final was = draft.name;
  await _show(context, draft, title: context.localized.labelEdit);
  final book = site.container.read(labelsProvider);
  final name = cleanLabelName(draft.name);
  if (draft.gone || name.isEmpty || name == was || book.label(label.id) == null) return;
  if (book.named(name, watchLater: site.l10n.labelWatchLater, except: label.id) != null) return;
  site.container.read(labelsProvider.notifier).rename(label.id, name);
}

class _Draft {
  _Draft({required this.name, required this.icon, this.id});

  /// Null while it is a new one.
  final String? id;
  String name;
  String icon;
  bool onHome = true;
  bool hideWatched = false;
  LabelRule? rule;

  /// The filters it had until those were turned off here.
  LabelRule? kept;
  LabelSort sort = LabelSort.added;
  String? note;

  String? made;
  bool gone = false;
}

Future<void> _show(BuildContext context, _Draft draft, {required String title}) {
  if (AdaptiveLayout.viewSizeOf(context) < ViewSize.tablet) {
    return showLookModalBottomSheet(
      context: context,
      builder: (_) => LookSheet(
        title: title,
        child: _LabelEditor(draft: draft, dialog: false),
      ),
    );
  }
  return showDialogAdaptive(
    context: context,
    builder: (dialog) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: ActionContent(
        title: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(title, style: LookPanel.titleStyle(dialog)),
        ),
        child: _LabelEditor(draft: draft, dialog: true),
      ),
    ),
  );
}

class _LabelEditor extends ConsumerStatefulWidget {
  const _LabelEditor({required this.draft, required this.dialog});

  final _Draft draft;
  final bool dialog;

  @override
  ConsumerState<_LabelEditor> createState() => _LabelEditorState();
}

class _LabelEditorState extends ConsumerState<_LabelEditor> {
  _Draft get draft => widget.draft;
  late final _name = TextEditingController(text: draft.name);

  LabelsNotifier get _labels => ref.read(labelsProvider.notifier);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    if (draft.made != null) return;
    draft.made = _labels.create(
      draft.name,
      icon: draft.icon,
      onHome: draft.onHome,
      watched: draft.hideWatched ? LabelWatched.hide : LabelWatched.keep,
      rule: draft.rule,
      sort: draft.sort,
    );
    Navigator.of(context).pop();
  }

  void _filters(MediaLabel? label) => label != null
      ? showLabelFilters(context, label)
      : showLabelRule(
          context,
          rule: draft.rule,
          onChanged: (rule) => setState(() => draft.rule = rule.isEmpty ? null : rule),
        );

  /// Its titles are being looked up, to be left in it.
  bool _stopping = false;

  /// Whether it fills itself. On without filters to go back to, those are
  /// chosen first; off, what is in it now stays.
  Future<void> _fill(MediaLabel? label, bool on) async {
    if (label == null) {
      if (!on) {
        setState(() {
          draft.kept = draft.rule;
          draft.rule = null;
        });
      } else if (draft.kept case final kept?) {
        setState(() => draft.rule = kept);
      } else {
        _filters(null);
      }
      return;
    }
    if (!on) {
      if (_stopping) return;
      setState(() => _stopping = true);
      final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
      await stopFilling(ActionSite.of(context), label, label.rule!, remote: remote);
      if (mounted) setState(() => _stopping = false);
      return;
    }
    if (label.keptRule case final kept?) return _labels.setRule(label.id, kept);
    _filters(label);
  }

  /// Everything goes to the label that has the name already.
  void _merge(MediaLabel into) {
    final site = ActionSite.of(context);
    draft.gone = true;
    _labels.merge(draft.id!, into.id);
    Navigator.of(context).pop();
    site.snack(site.l10n.labelMerged(into.titleIn(site.l10n)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final book = ref.watch(labelsProvider);
    final id = draft.id;
    final label = id == null ? null : book.label(id);
    final taken = book.named(draft.name, watchLater: l10n.labelWatchLater, except: id);
    final icon = label?.icon ?? draft.icon;
    final key = '${HomeRowKeys.label}$id';
    final kind = barKindOf(context);
    final onHome = label == null ? draft.onHome : ref.watch(homeRowsProvider).shows(key);
    final inBar = label != null && ref.watch(barArrangementProvider(kind)).shows(key);
    final rule = label == null ? draft.rule : label.rule;
    final kept = label == null ? draft.kept : label.keptRule;
    final hides = label == null ? draft.hideWatched : label.watched == LabelWatched.hide;
    final device = AdaptiveLayout.inputDeviceOf(context);
    final fresh = id == null;
    final ready = foldLabelName(draft.name).isNotEmpty && taken == null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              Padding(
                padding: LookRowMetrics.inset.copyWith(top: 8, bottom: 4),
                child: OutlinedTextField(
                  controller: _name,
                  label: l10n.labelName,
                  autoFocus: device != InputDevice.touch || (fresh && draft.name.isEmpty),
                  textInputAction: TextInputAction.done,
                  errorText: taken == null
                      ? null
                      : l10n.labelNameTaken(taken.title(context), l10n.labelTitleCount(book.contents(taken.id).length)),
                  onChanged: (value) => setState(() => draft.name = value),
                  onSubmitted: (value) {
                    if (fresh && ready) _create();
                  },
                ),
              ),
              // Two sets of filters do not make one.
              if (!fresh && taken != null && id != kWatchLaterId && (rule == null || taken.rule == null))
                LookActionRow(
                  title: l10n.labelMergeInto(taken.title(context)),
                  leading: const Icon(IconsaxPlusLinear.tag),
                  onTap: () => _merge(taken),
                ),
              if (id != kWatchLaterId) ...[
                LookActionRow(
                  title: l10n.labelFillsTitle,
                  subtitle: rule != null
                      ? l10n.labelFillsOn
                      : (kept == null ? l10n.labelFillsOff : l10n.labelFillsKept(kept.describe(l10n, book.names(l10n)))),
                  leading: const Icon(IconsaxPlusLinear.flash_1),
                  trailing: LookStateMark(kind: LookMarkKind.toggle, value: rule != null && !_stopping),
                  onTap: () => _fill(label, rule == null),
                ),
                if (rule != null && !_stopping)
                  LookActionRow(
                    title: l10n.labelFilters,
                    subtitle: rule.describe(l10n, book.names(l10n)),
                    leading: const Icon(IconsaxPlusLinear.filter),
                    chevron: true,
                    onTap: () => _filters(label),
                  ),
              ],
              if (draft.note case final note?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Text(
                    note,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
              LookSectionLabel(l10n.labelIcon),
              Padding(
                padding: LookRowMetrics.inset,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (index, entry) in kLabelIcons.entries.indexed)
                      LookButton(
                        role: LookRole.tile,
                        selected: entry.key == icon,
                        checked: entry.key == icon,
                        inMutuallyExclusiveGroup: true,
                        tooltip: l10n.labelIconNumber(index + 1),
                        width: 44,
                        height: 44,
                        padding: EdgeInsets.zero,
                        onTap: () {
                          if (id != null) {
                            _labels.setIcon(id, entry.key);
                          } else {
                            setState(() => draft.icon = entry.key);
                          }
                        },
                        child: Icon(entry.key == icon ? entry.value.$2 : entry.value.$1, size: 22),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              LookActionRow(
                title: l10n.labelOnHome,
                subtitle: homeRowReach(context, ref),
                leading: const Icon(IconsaxPlusLinear.home_2),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: onHome),
                onTap: () {
                  if (id != null) {
                    putOnHome(context, key, !onHome, say: false);
                  } else {
                    setState(() => draft.onHome = !onHome);
                  }
                },
              ),
              if (label != null)
                LookActionRow(
                  title: kind == BarKind.phone ? l10n.arrangeBarHas : l10n.arrangeSideBarHas,
                  subtitle: barReach(context),
                  leading: const Icon(IconsaxPlusLinear.menu_1),
                  trailing: LookStateMark(kind: LookMarkKind.toggle, value: inBar),
                  onTap: () => putInBar(context, key, !inBar, say: false),
                ),
              LookActionRow(
                title: l10n.labelHideWatched,
                subtitle: l10n.labelHideWatchedDesc,
                leading: const Icon(IconsaxPlusLinear.eye_slash),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: hides),
                onTap: () {
                  if (id != null) {
                    _labels.setWatched(id, hides ? LabelWatched.keep : LabelWatched.hide);
                  } else {
                    setState(() => draft.hideWatched = !hides);
                  }
                },
              ),
              if (label != null && !label.isWatchLater)
                LookActionRow(
                  title: l10n.labelDelete,
                  leading: const Icon(IconsaxPlusLinear.trash),
                  danger: true,
                  onTap: () async {
                    final gone = await deleteLabel(context, label);
                    if (!gone) return;
                    draft.gone = true;
                    if (context.mounted) Navigator.of(context).pop();
                  },
                ),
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
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: 8,
            children: fresh
                ? [
                    LookDialogAction.cancel(label: l10n.cancel, onTap: () => Navigator.of(context).pop()),
                    LookDialogAction(label: l10n.labelMake, onTap: ready ? _create : null),
                  ]
                : [LookDialogAction(label: l10n.close, onTap: () => Navigator.of(context).pop())],
          ),
        ),
      ],
    );
  }
}
