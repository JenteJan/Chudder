import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

/// Which labels [target] has: a sheet on a phone, a dialog elsewhere.
Future<void> showLabelPicker(BuildContext context, LabelTarget target) => showLabelPickerFor(context, [target]);

/// [showLabelPicker] for several titles at once: a label is ticked when all
/// of them have it.
Future<void> showLabelPickerFor(BuildContext context, List<LabelTarget> targets) {
  if (targets.isEmpty) return Future.value();
  final title = targets.length == 1 ? targets.single.name : context.localized.selectedCount(targets.length);
  final ofShow = targets.length == 1 && targets.single.ofShow;
  if (AdaptiveLayout.viewSizeOf(context) < ViewSize.tablet) {
    return showLookModalBottomSheet(
      context: context,
      builder: (sheet) => LookSheet(
        title: title,
        subtitle: ofShow ? sheet.localized.labelForShow : null,
        child: LabelPicker(targets: targets, opener: context),
      ),
    );
  }
  return showDialogAdaptive(
    context: context,
    builder: (dialog) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: ActionContent(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: LookPanel.titleStyle(dialog)),
            if (ofShow)
              Text(
                dialog.localized.labelForShow,
                style: Theme.of(
                  dialog,
                ).textTheme.bodyMedium?.copyWith(color: Theme.of(dialog).colorScheme.onSurfaceVariant),
              ),
          ],
        ),
        actions: [LookDialogAction(label: dialog.localized.close, onTap: () => Navigator.of(dialog).pop())],
        child: LabelPicker(targets: targets, opener: context),
      ),
    ),
  );
}

/// One field to find a label or make one, over all of them.
class LabelPicker extends ConsumerStatefulWidget {
  const LabelPicker({required this.targets, required this.opener, super.key});

  final List<LabelTarget> targets;

  /// What opened this, to open a label's page from.
  final BuildContext opener;

  @override
  ConsumerState<LabelPicker> createState() => _LabelPickerState();
}

class _LabelPickerState extends ConsumerState<LabelPicker> {
  final _query = TextEditingController();

  /// On top: those it had when this opened, and those made here since. A row
  /// does not move when it is ticked.
  late final Set<String> _onTop = _has(ref.read);

  /// The labels all of them have, by hand or by their filters.
  Set<String> _has(List<MediaLabel> Function(ProviderListenable<List<MediaLabel>>) labels) => {
    for (final MapEntry(key: label, value: count) in _counts(labels).entries)
      if (count == widget.targets.length) label,
  };

  /// How many of them have each label.
  Map<String, int> _counts(List<MediaLabel> Function(ProviderListenable<List<MediaLabel>>) labels) {
    final counts = <String, int>{};
    for (final target in widget.targets) {
      for (final label in labels(labelsOfItemProvider(target.id))) {
        counts[label.id] = (counts[label.id] ?? 0) + 1;
      }
    }
    return counts;
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _set(String label, bool inside) =>
      setAllLabelled(ProviderScope.containerOf(context, listen: false), label, widget.targets, inside: inside);

  void _create(String name, {String icon = 'tag'}) {
    final id = ref.read(labelsProvider.notifier).create(name, icon: icon);
    _onTop.add(id);
    _set(id, true);
    _clear();
  }

  void _clear() => setState(_query.clear);

  /// Enter: the label called that, the first one found, or a new one.
  void _submit(String text) {
    if (foldLabelName(text).isEmpty) return;
    final label = _called(text) ?? _found(text).firstOrNull;
    if (label == null) {
      _create(text);
    } else {
      _set(label.id, true);
      _clear();
    }
  }

  MediaLabel? _called(String name) =>
      ref.read(labelsProvider).named(name, watchLater: context.localized.labelWatchLater);

  List<MediaLabel> _found(String text) {
    final wanted = foldLabelName(text);
    final labels = ref
        .read(labelsProvider)
        .labels
        .where((label) => foldLabelName(label.title(context)).contains(wanted));
    return [
      ...labels.where((label) => _onTop.contains(label.id)),
      ...labels.where((label) => !_onTop.contains(label.id)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final book = ref.watch(labelsProvider);
    final counts = _counts(ref.watch);
    final all = widget.targets.length;
    final has = {
      for (final entry in counts.entries)
        if (entry.value == all) entry.key,
    };
    final text = _query.text;
    final typed = foldLabelName(text).isNotEmpty;
    final found = _found(text);
    final device = AdaptiveLayout.inputDeviceOf(context);
    final ideas = typed || (book.labels.length > 4 && device != InputDevice.dPad)
        ? const <(String, String)>[]
        : labelIdeas(context).where((idea) => _called(idea.$1) == null).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          // In line with the rows under it.
          padding: LookRowMetrics.inset.copyWith(top: 8, bottom: 8),
          child: OutlinedTextField(
            controller: _query,
            placeHolder: context.localized.labelFind,
            showPlaceHolderUnfocused: true,
            // With a finger the keyboard would cover the labels to choose
            // from, and a remote starts on those.
            autoFocus: device == InputDevice.pointer,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            onSubmitted: _submit,
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              for (final (index, label) in found.indexed)
                LookChoiceRow(
                  key: ValueKey(label.id),
                  title: label.title(context),
                  mark: all > 1 ? LookChoiceMark.checkbox : LookChoiceMark.check,
                  partly: counts.containsKey(label.id),
                  subtitle: switch (counts[label.id]) {
                    final some? when some < all => context.localized.labelOnSome(some, all),
                    _ => null,
                  },
                  selected: has.contains(label.id),
                  autofocus: device == InputDevice.dPad && index == 0 && !typed,
                  onTap: () => _set(label.id, !has.contains(label.id)),
                  trailing: Icon(label.lineIcon, size: LookRowMetrics.iconSize),
                  // Its own stop, so a remote reaches it with right.
                  // Off the edges, which would cut its focus mark.
                  menu: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 4),
                    child: LookIconButton(
                      tooltip: context.localized.labelOpen(label.title(context)),
                      size: device == InputDevice.dPad ? 36 : 44,
                      iconSize: 20,
                      icon: const Icon(IconsaxPlusLinear.arrow_right_3),
                      onTap: () => _open(label),
                    ),
                  ),
                ),
              if (typed && _called(text) == null)
                LookActionRow(
                  title: context.localized.labelCreateNamed(cleanLabelName(text)),
                  leading: const Icon(IconsaxPlusLinear.add),
                  onTap: () => _create(text),
                ),
              if (ideas.isNotEmpty) ...[
                LookSectionLabel(context.localized.labelIdeas),
                for (final (name, icon) in ideas)
                  LookActionRow(
                    title: name,
                    leading: const Icon(IconsaxPlusLinear.add),
                    onTap: () => _create(name, icon: icon),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  void _open(MediaLabel label) {
    final opener = widget.opener;
    Navigator.of(context).pop();
    if (opener.mounted) opener.router.push(LabelRoute(labelId: label.id));
  }
}
