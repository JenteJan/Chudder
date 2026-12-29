import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/arrange/home_row_menu.dart';
import 'package:chudder/screens/labels/label_picker.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/action_site.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

/// The label whose titles are shown under here, for their menus to offer
/// taking them out of it.
class LabelScope extends InheritedWidget {
  const LabelScope({required this.id, required super.child, super.key});

  final String id;

  static String? of(BuildContext context) => context.getInheritedWidgetOfExactType<LabelScope>()?.id;

  @override
  bool updateShouldNotify(LabelScope oldWidget) => oldWidget.id != id;
}

/// Puts [target] in [label] or takes it out, on this device at once and on
/// the others a moment later. Returns what undoes it.
VoidCallback setLabelled(ProviderContainer container, String label, LabelTarget target, {required bool inside}) =>
    setAllLabelled(container, label, [target], inside: inside);

/// [setLabelled] for several titles, as one change.
VoidCallback setAllLabelled(
  ProviderContainer container,
  String label,
  List<LabelTarget> targets, {
  required bool inside,
}) {
  final known = container.read(labelItemsProvider).items;
  final items = {for (final target in targets) target.id: ?(target.item ?? known[target.id])};
  if (inside) {
    container.read(labelItemsProvider.notifier).seed(items.values, refresh: true);
    for (final target in targets) {
      if (!items.containsKey(target.id)) _putInWatched(container, label, target).ignore();
    }
  }
  return container
      .read(labelsProvider.notifier)
      .setItems(
        label,
        [for (final target in targets) target.id],
        inside: inside,
        cleared: inside ? const {} : _notLetIn(container, label, targets),
        seen: {
          for (final item in items.values)
            if (item.userData.played) item.id,
        },
        titles: {
          for (final target in targets)
            target.id: LabelTitle.of(
              name: target.name,
              year: items[target.id]?.overview.productionYear,
              series: target.ofShow || items[target.id]?.type == FladderItemType.series,
            ),
        },
      );
}

/// Those of [targets] the filters of [label] are known not to let in: they are
/// in it by hand only.
Set<String> _notLetIn(ProviderContainer container, String label, List<LabelTarget> targets) {
  final about = container.read(labelsProvider).label(label);
  final rule = about?.rule;
  if (about == null || rule == null) return const {};
  Set<String>? all;
  for (final row in const [false, true]) {
    final query = labelMatchesProvider(labelQueryOf(about, rule, row: row));
    if (all != null || !container.exists(query)) continue;
    final matches = container.read(query);
    if (matches.loading || matches.more || matches.failed) continue;
    all = {for (final title in matches.titles) title.id};
  }
  bool out(String item) {
    if (all case final all?) return !all.contains(item);
    final labels = labelsByRuleProvider(item);
    final known = container.exists(labels) ? container.read(labels).value : null;
    return known != null && !known.contains(label);
  }

  return {
    for (final target in targets)
      if (out(target.id)) target.id,
  };
}

/// A show given a label from one of its episodes, which does not say whether
/// all of it has been watched. If so it is in there to be watched again.
Future<void> _putInWatched(ProviderContainer container, String label, LabelTarget target) async {
  final items = container.read(labelItemsProvider.notifier);
  await items.refresh([target.id]);
  if (container.read(labelItemsProvider).items[target.id]?.userData.played != true) return;
  if (container.read(labelsProvider).mark(label, target.id)?.state != LabelMark.inside) return;
  container.read(labelsProvider.notifier).setItems(label, [target.id], inside: true, seen: {target.id});
}

/// [setLabelled], and a word about it with the way back. A remote cannot
/// reach a button in a toast; there the menu it came from does the same.
void toggleLabel(BuildContext context, String label, LabelTarget target, {required bool inside}) {
  final site = ActionSite.of(context);
  final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
  final name = site.container.read(labelsProvider).label(label)?.titleIn(site.l10n) ?? site.l10n.labelWatchLater;
  final undo = setLabelled(site.container, label, target, inside: inside);
  FladderSnack.show(
    inside ? site.l10n.labelAddedTo(name) : site.l10n.labelRemovedFrom(name),
    context: site.context,
    tag: LabelScope,
    actionLabel: remote ? null : (inside ? site.l10n.labelOthers : site.l10n.labelUndo),
    onActionPressed: remote ? null : (inside ? () => showLabelPicker(site.context, target) : undo),
  );
}

/// Deletes [label] and offers the way back; a remote is asked first, as it
/// has no way to a toast's button. Says whether it is gone.
Future<bool> deleteLabel(BuildContext context, MediaLabel label) async {
  final site = ActionSite.of(context);
  final name = label.titleIn(site.l10n);
  final labels = site.container.read(labelsProvider.notifier);
  final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
  if (remote) {
    var sure = false;
    await showDefaultAlertDialog(
      context,
      site.l10n.labelDeleteTitle(name),
      site.l10n.labelDeleteBody,
      (dialog) {
        sure = true;
        Navigator.of(dialog).pop();
      },
      site.l10n.delete,
      (dialog) => Navigator.of(dialog).pop(),
      site.l10n.labelKeepIt,
    );
    if (!sure) return false;
  }
  labels.delete(label.id);
  FladderSnack.show(
    site.l10n.labelDeleted(name),
    context: site.context,
    tag: LabelScope,
    actionLabel: remote ? null : site.l10n.labelUndo,
    onActionPressed: remote ? null : () => labels.restore(label.id),
  );
  return true;
}

/// The labels whose titles are being looked up to be left in them.
final _stopping = <String>{};

/// Turns off the filters [rule] of [label], and leaves in it what they let in
/// now. When not all of that can be known - away from the server only the
/// downloads are - they stay on, and [rule] is what they are. Changed
/// meanwhile, here or on another device, that change stands.
Future<void> stopFilling(ActionSite site, MediaLabel label, LabelRule rule, {required bool remote}) async {
  if (!_stopping.add(label.id)) return;
  try {
    await _stopFilling(site, label, rule, remote: remote);
  } finally {
    _stopping.remove(label.id);
  }
}

Future<void> _stopFilling(ActionSite site, MediaLabel label, LabelRule rule, {required bool remote}) async {
  final labels = site.container.read(labelsProvider.notifier);
  LabelRule? current() => site.container.read(labelsProvider).label(label.id)?.rule;
  bool away() => site.container.read(offlineStateProvider) || site.container.read(settledOfflineProvider);
  final asked = current();
  if (asked == null) return;
  var known = !away();
  final name = label.titleIn(site.l10n);
  final query = labelMatchesProvider(labelQueryOf(label, rule));
  final hold = site.container.listen(query, (_, _) {});
  var matches = const LabelMatches();
  try {
    if (known) matches = await site.container.read(query.notifier).whole();
  } catch (_) {
    known = false;
  } finally {
    hold.close();
  }
  if (current() != asked) return;
  if (!known || away() || matches.failed || matches.loading || matches.more) {
    labels.setRule(label.id, rule);
    site.snack(site.l10n.labelStopFailed(name));
    return;
  }
  final newest = [...matches.titles]
    ..sort((a, b) => (b.added?.millisecondsSinceEpoch ?? 0).compareTo(a.added?.millisecondsSinceEpoch ?? 0));
  labels.stopFilling(label.id, rule, [for (final title in newest) title.id]);
  FladderSnack.show(
    site.l10n.labelStopped(
      name,
      site.l10n.labelTitleCount(site.container.read(labelsProvider).contents(label.id).length),
    ),
    context: site.context,
    tag: LabelScope,
    actionLabel: remote ? null : site.l10n.labelUndo,
    onActionPressed: remote ? null : () => labels.setRule(label.id, rule),
  );
}

/// Takes everything out of [label]. With a way back, but for a remote, which
/// is asked first.
Future<void> emptyLabel(BuildContext context, MediaLabel label) async {
  final site = ActionSite.of(context);
  final name = label.titleIn(site.l10n);
  final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
  if (remote &&
      !await showLookConfirm(
        context,
        title: site.l10n.labelEmptyTitle(name),
        message: site.l10n.labelEmptyBody,
        confirmLabel: site.l10n.labelEmptyOut,
      )) {
    return;
  }
  final undo = site.container.read(labelsProvider.notifier).empty(label.id);
  FladderSnack.show(
    site.l10n.labelEmptied(name),
    context: site.context,
    tag: LabelScope,
    actionLabel: remote ? null : site.l10n.labelUndo,
    onActionPressed: remote ? null : undo,
  );
}

/// The labels in an item's menu: Watch later with its tick, the list of all
/// of them, and - in a label's own row or page - the way out of that one.
class LabelMenuRows extends ConsumerWidget {
  const LabelMenuRows({required this.target, required this.opener, this.scope, super.key});

  final LabelTarget target;

  /// Where the menu was opened, which is still there once it has closed.
  final BuildContext opener;

  /// The label the item was found in.
  final String? scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = ref.watch(labelsOfItemProvider(target.id));
    final later = labels.any((label) => label.isWatchLater);
    final watchLater = ref.watch(labelsProvider.select((book) => book.label(kWatchLaterId)));
    final others = labels.where((label) => !label.isWatchLater).toList();
    final found = scope == null || scope == kWatchLaterId ? null : ref.read(labelsProvider).label(scope!);
    // One with filters says a moment later that this is in it.
    final here = found == null || found.rule != null || others.any((label) => label.id == found.id) ? found : null;
    final row = HomeRowScope.of(opener);
    void close(VoidCallback then) {
      Navigator.of(context).pop();
      if (opener.mounted) then();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (watchLater != null)
          LookActionRow(
            title: watchLater.title(context),
            leading: Icon(later ? watchLater.boldIcon : watchLater.lineIcon),
            autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
            subtitle: target.ofShow ? context.localized.labelForShow : null,
            trailing: LookStateMark(kind: LookMarkKind.checkbox, value: later),
            onTap: () => close(() => toggleLabel(opener, kWatchLaterId, target, inside: !later)),
          ),
        LookActionRow(
          title: context.localized.labelsTitle,
          leading: const Icon(IconsaxPlusLinear.tag),
          subtitle: others.isEmpty ? null : others.map((label) => label.title(context)).join(', '),
          chevron: true,
          onTap: () => close(() => showLabelPicker(opener, target)),
        ),
        if (here != null)
          LookActionRow(
            title: context.localized.labelRemoveFrom(here.title(context)),
            leading: const Icon(IconsaxPlusLinear.tag_cross),
            onTap: () => close(() => toggleLabel(opener, here.id, target, inside: false)),
          ),
        // By mouse or finger the row itself has it.
        if (row != null && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad)
          LookActionRow(
            title: context.localized.arrangeThisRow,
            leading: const Icon(IconsaxPlusLinear.row_vertical),
            chevron: true,
            onTap: () => close(() => showHomeRowMenu(opener, row)),
          ),
        const Divider(),
      ],
    );
  }
}

/// Watch later on a film's or a show's own page, beside its play button.
class WatchLaterButton extends ConsumerWidget {
  const WatchLaterButton({required this.target, super.key});

  final LabelTarget target;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = ref.watch(labelsProvider.select((book) => book.label(kWatchLaterId)));
    if (label == null) return const SizedBox.shrink();
    final on = ref.watch(labelsProvider.select((book) => book.contains(kWatchLaterId, target.id)));
    return LookButton(
      role: LookRole.secondary,
      toggled: on,
      tooltip: label.title(context),
      height: lookActionHeight,
      width: lookActionHeight,
      padding: EdgeInsets.zero,
      onFocusChanged: (focused) {
        if (focused) context.ensureVisible(alignment: 1.0);
      },
      onTap: () => toggleLabel(context, kWatchLaterId, target, inside: !on),
      onLongPress: () => showLabelPicker(context, target),
      child: Icon(on ? label.boldIcon : label.lineIcon, size: lookActionIconSize),
    );
  }
}

/// [labels] as chips to their pages. Watch later is not among them: its
/// button says it already.
List<Widget> labelChips(BuildContext context, List<MediaLabel> labels) => [
  for (final label in labels)
    if (!label.isWatchLater)
      LookChip(
        key: ValueKey('label-${label.id}'),
        icon: Icon(label.boldIcon),
        label: Text(label.title(context)),
        onFocusChanged: (focused) {
          if (focused) context.ensureVisible();
        },
        onTap: () => context.router.push(LabelRoute(labelId: label.id)),
      ),
];

/// Makes another label like [label] and opens it.
void copyLabel(BuildContext context, MediaLabel label) {
  final l10n = context.localized;
  final labels = ProviderScope.containerOf(context, listen: false);
  final book = labels.read(labelsProvider);
  final name = book.copyName(label.title(context), l10n.labelCopyOf, watchLater: l10n.labelWatchLater);
  final made = labels.read(labelsProvider.notifier).copy(label.id, name);
  context.router.push(LabelRoute(labelId: made));
}

/// What was taken out of a label its filters keep putting in, to put back.
Future<void> showTakenOut(BuildContext context, MediaLabel label) => showBottomSheetPill(
  context: context,
  title: context.localized.labelTakenOut,
  content: (sheet, controller) => Consumer(
    builder: (context, ref, _) {
      final book = ref.watch(labelsProvider);
      final out = book.takenOut(label.id);
      if (out.isEmpty) {
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Text(context.localized.labelTakenOutNone, textAlign: TextAlign.center),
        );
      }
      final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
      return ListView.builder(
        controller: controller,
        shrinkWrap: true,
        itemCount: out.length,
        itemBuilder: (context, index) {
          final title = book.titles[out[index]];
          return LookActionRow(
            key: ValueKey(out[index]),
            title: title?.name ?? '',
            subtitle: title?.year == null ? null : '${title?.year}',
            value: context.localized.labelPutBack,
            autofocus: remote && index == 0,
            onTap: () => ref.read(labelsProvider.notifier).leaveToFilters(label.id, [out[index]]),
          );
        },
      );
    },
  ),
);
