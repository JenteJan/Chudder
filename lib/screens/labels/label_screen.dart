import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/labels/label_matches_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_picker.dart';
import 'package:chudder/screens/labels/label_rule_editor.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/add_titles/add_titles_dialog.dart';
import 'package:chudder/models/title_goal.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/components/page_dots.dart';
import 'package:chudder/screens/shared/media/detailed_banner.dart' show kDetailedBannerInterval;
import 'package:chudder/screens/shared/media/poster_grid.dart';
import 'package:chudder/screens/shared/media/turns_by_itself.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/scroll_when_short.dart';
import 'package:chudder/widgets/shared/size_select.dart';
import 'package:chudder/widgets/shared/subtle_icon_button.dart';

/// Everything in one label, with its titles going by on top, one at a time.
@RoutePage()
class LabelScreen extends ConsumerStatefulWidget {
  const LabelScreen({@PathParam('labelId') required this.labelId, super.key});

  final String labelId;

  @override
  ConsumerState<LabelScreen> createState() => _LabelScreenState();
}

class _LabelScreenState extends ConsumerState<LabelScreen> {
  late final LabelItems _pool = ref.read(labelItemsProvider.notifier);

  /// The title on top, and the order they go by in: another one every visit.
  String? _pick;
  final int _seed = Random().nextInt(1 << 30);
  LabelContents? _pickedFrom;
  List<ItemBaseModel> _picks = const [];

  /// Kept from one turn to the next: only the top changes then.
  final _grid = KeptWidget<(List<ItemBaseModel>, bool?, Set<String>?)>();
  final _watchedGrid = KeptWidget<List<ItemBaseModel>>();

  /// Films or shows alone; null for both.
  bool? _series;

  bool _showWatched = false;

  /// Those chosen, while several are being chosen to do something with.
  Set<String>? _chosen;

  void _toggle(ItemBaseModel item) => setState(() {
    final id = LabelTarget.of(item)?.id ?? item.id;
    final chosen = _chosen ?? const {};
    _chosen = chosen.contains(id) ? chosen.difference({id}) : {...chosen, id};
  });

  LabelView get _view => (id: widget.labelId, row: false);

  @override
  void dispose() {
    // After this page has let go of the label.
    Future.microtask(_pool.trimLater);
    super.dispose();
  }

  Future<void> _refresh() async {
    ref.read(labelsProvider.notifier).sync().ignore();
    _pool.retry();
    final contents = ref.read(labelContentsProvider(_view));
    final label = contents?.label;
    if (label?.rule case final rule?) {
      await ref.read(labelMatchesProvider(labelQueryOf(label!, rule)).notifier).refresh();
      if (!mounted) return;
    }
    // Of one with filters only what was put in by hand is held there.
    final held = label?.rule == null ? null : ref.read(labelItemsProvider).items;
    // What is on the first screens; the rest hears of changes as they are made.
    await _pool.refresh([
      if (contents != null)
        for (final titles in [contents.items, contents.watched])
          ...LabelTitles.idsOf(titles).where((id) => held?.containsKey(id) ?? true).take(100),
      ...ref.read(labelItemsProvider).missing,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final contents = ref.watch(labelContentsProvider(_view));
    // Deleted, here or on another device.
    ref.listen(labelsProvider.select((book) => book.label(widget.labelId) == null), (was, gone) {
      if (!gone || was != false || !mounted) return;
      final router = context.router, page = context.routeData;
      // Another page may be over this one: that one stays.
      if (identical(router.current, page) || router.current.matchId == page.matchId) {
        router.maybePop();
      } else {
        router.removeRoute(page);
      }
    });
    if (contents == null) {
      return DetailScaffold(
        label: context.localized.labelsTitle,
        content: (context, padding) => ref.watch(labelsReadyProvider)
            ? _Fill(
                child: EmptyState(icon: IconsaxPlusLinear.tag, title: context.localized.labelsTitle),
              )
            : const SizedBox.shrink(),
      );
    }

    final label = contents.label;
    if (!identical(contents, _pickedFrom)) {
      _pickedFrom = contents;
      _picks = contents.picks(_seed);
    }
    final picks = _picks;
    final pick = picks.where((item) => item.id == _pick).firstOrNull ?? picks.firstOrNull;
    final both = contents.mixed;
    final series = both ? _series : null;
    final shown = series == null ? contents.items : LabelTitles.ofKind(contents.items, series: series);
    final empty = !contents.loading && !contents.failed && contents.items.isEmpty && contents.watched.isEmpty;
    // As on a show's own page: everything in it, mixed.
    final shuffle = SubtleIconButton(
      icon: IconsaxPlusLinear.shuffle,
      tooltip: context.localized.audioPlayerShuffle,
      autoFocus: picks.length > 1 && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
      onTap: shown.length > 1 || shown.firstOrNull?.type == FladderItemType.series
          ? () => _shuffle(contents, series)
          : null,
    );
    final actions = [
      if (pick == null && !empty) shuffle,
      LookButton(
        role: empty ? LookRole.primary : LookRole.secondary,
        autofocus: empty && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
        icon: const Icon(IconsaxPlusLinear.add),
        onTap: () => _addTitles(context, contents),
        child: Text(context.localized.labelAddTitles),
      ),
      // One that has filters shows them, each to be changed where it stands.
      if (!label.isWatchLater && label.rule == null)
        LookButton(
          role: LookRole.secondary,
          icon: const Icon(IconsaxPlusLinear.filter),
          onTap: () => showLabelFilters(context, label),
          child: Text(context.localized.labelFilters),
        ),
    ];

    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final page = LabelScope(
      id: label.id,
      child: DetailScaffold(
        label: label.title(context),
        backDrops: pick?.images,
        onRefresh: _refresh,
        liveIds: () => ref.read(labelItemsProvider).items.keys,
        actions: (context) => _menu(context, contents),
        content: (context, padding) => _Head(
          contents: contents,
          // With nothing in it they stand where the titles would.
          actions: empty ? const [] : actions,
          picks: picks,
          pick: pick,
          shuffle: shuffle,
          padding: padding,
          series: series,
          kinds: both,
          count: contents.loading || (contents.more && series == null)
              ? contents.marked - contents.watched.length
              : shown.length,
          onSeries: (value) => setState(() => _series = value),
          onPick: (item) => setState(() => _pick = item.id),
          onSort: (chip) => _sort(chip, label),
          onHomeSort: label.rule == null || !ref.watch(homeRowsProvider).shows('${HomeRowKeys.label}${label.id}')
              ? null
              : (chip) => _sort(chip, label, home: true),
          onEdit: () => showLabelEditor(context, label),
        ),
        slivers: (context, padding) => [
          if (_chosen != null && remote)
            SliverToBoxAdapter(
              child: Padding(
                padding: padding.copyWith(top: 12),
                child: Text(
                  '${context.localized.selectedCount(_chosenOf(shown).length)}. ${context.localized.labelChooseRemote}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ),
          if (shown.isNotEmpty)
            SliverPadding(
              padding: padding,
              sliver: _grid.of(
                (contents.items, series, _chosen),
                () => SliverPosterGrid(
                  posters: shown,
                  type: FladderItemType.movie,
                  selected: _chosen,
                  onPressed: _chosen == null ? null : (_, item) => _toggle(item),
                  onOptions: _chosen == null ? null : () => showItemActions(context, _chosenActions(contents, shown)),
                ),
              ),
            ),
          if (contents.more && !contents.loading && !contents.failed)
            // Built once the end of the grid comes near.
            SliverList.builder(
              itemCount: 1,
              itemBuilder: (context, _) => _More(contents: contents, onMore: () => _more(label)),
            ),
          SliverToBoxAdapter(
            child: _Foot(contents: contents, padding: padding, actions: actions, onRetry: () => _retry(label)),
          ),
          if (contents.watched.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: _WatchedLine(
                count: contents.watched.length,
                shown: _showWatched,
                padding: padding,
                onShow: () => setState(() => _showWatched = !_showWatched),
                onTakeOut: () => _takeOutWatched(context, contents),
              ),
            ),
            if (_showWatched)
              SliverPadding(
                padding: padding,
                sliver: _watchedGrid.of(
                  contents.watched,
                  () => SliverPosterGrid(posters: contents.watched, type: FladderItemType.movie),
                ),
              ),
          ],
          SliverToBoxAdapter(child: SizedBox(height: _chosen == null ? 48 : 128)),
        ],
      ),
    );
    final chosen = _chosen;
    // Back puts the choosing away first.
    return PopScope(
      canPop: chosen == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _chosen = null);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          page,
          if (chosen != null && !remote)
            Align(
              alignment: Alignment.bottomCenter,
              child: _ChosenBar(count: _chosenOf(shown).length, actions: _chosenActions(contents, shown)),
            ),
        ],
      ),
    );
  }

  List<ItemBaseModel> _chosenOf(List<ItemBaseModel> shown) => [
    for (final item in shown)
      if (_chosen?.contains(LabelTarget.of(item)?.id ?? item.id) ?? false) item,
  ];

  /// What can be done with those chosen: in a bar under the page, and on a
  /// remote behind a held OK.
  List<ItemAction> _chosenActions(LabelContents contents, List<ItemBaseModel> shown) {
    final l10n = context.localized;
    final items = _chosenOf(shown);
    final none = items.isEmpty;
    final watched = !none && items.every((item) => item.userData.played);
    final favourite = !none && items.every((item) => item.userData.isFavourite);
    final all = items.length == shown.length;
    return [
      ItemActionButton(
        icon: const Icon(IconsaxPlusLinear.tag),
        label: Text(l10n.labelsTitle),
        action: none
            ? null
            : () => showLabelPickerFor(context, items.map(LabelTarget.of).nonNulls.toList()),
      ),
      ItemActionButton(
        icon: const Icon(IconsaxPlusLinear.tag_cross),
        label: Text(l10n.labelTakeOut),
        action: none ? null : () => _takeOut(contents.label, items),
      ),
      ItemActionButton(
        icon: Icon(watched ? IconsaxPlusLinear.eye_slash : IconsaxPlusLinear.eye),
        label: Text(watched ? l10n.markAsUnwatched : l10n.markAsWatched),
        action: none ? null : () => _each(items, (user, id) => user.markAsPlayed(!watched, id)),
      ),
      ItemActionButton(
        icon: Icon(favourite ? IconsaxPlusBold.heart : IconsaxPlusLinear.heart),
        label: Text(favourite ? l10n.removeAsFavorite : l10n.addAsFavorite),
        action: none ? null : () => _each(items, (user, id) => user.setAsFavorite(!favourite, id)),
      ),
      ItemActionButton(
        icon: Icon(all ? IconsaxPlusLinear.minus_square : IconsaxPlusLinear.tick_square),
        label: Text(all ? l10n.clearSelection : l10n.selectAll),
        action: () => setState(() => _chosen = all ? {} : LabelTitles.idsOf(shown).toSet()),
      ),
      ItemActionButton(
        icon: const Icon(LookCloseButton.glyph),
        label: Text(l10n.done),
        action: () => setState(() => _chosen = null),
      ),
    ];
  }

  void _takeOut(MediaLabel label, List<ItemBaseModel> items) {
    final undo = setAllLabelled(
      ProviderScope.containerOf(context, listen: false),
      label.id,
      items.map(LabelTarget.of).nonNulls.toList(),
      inside: false,
    );
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    setState(() => _chosen = null);
    FladderSnack.show(
      context.localized.labelRemovedFrom(label.title(context)),
      context: context,
      tag: LabelScope,
      actionLabel: remote ? null : context.localized.labelUndo,
      onActionPressed: remote ? null : undo,
    );
  }

  /// A few at a time; one the server refuses does not stop the rest.
  Future<void> _each(List<ItemBaseModel> items, Future<Object?> Function(User user, String id) change) async {
    final user = ref.read(userProvider.notifier);
    final failed = context.localized.somethingWentWrong;
    final went = await items.mapConcurrent(4, (item) async {
      try {
        final answer = await change(user, item.id);
        return answer is! Response || answer.isSuccessful;
      } catch (_) {
        return false;
      }
    });
    if (went.contains(false) && mounted) FladderSnack.show(failed, context: context);
  }

  /// Plays what is shown of it mixed, the titles the server still has among
  /// them.
  Future<void> _shuffle(LabelContents contents, bool? series) {
    List<ItemBaseModel> of(LabelContents contents) => [
      ...series == null ? contents.items : LabelTitles.ofKind(contents.items, series: series),
    ];
    final label = contents.label;
    final rule = label.rule;
    return of(contents).playLibraryItems(
      context,
      ref,
      shuffle: true,
      loadAll: !contents.more || rule == null
          ? null
          : () async {
              await ref.read(labelMatchesProvider(labelQueryOf(label, rule)).notifier).whole();
              final all = mounted ? ref.read(labelContentsProvider(_view)) : null;
              return of(all ?? contents);
            },
    );
  }

  void _retry(MediaLabel label) {
    _pool.retry();
    if (label.rule case final rule?) {
      ref.read(labelMatchesProvider(labelQueryOf(label, rule)).notifier).refresh().ignore();
    }
  }

  void _more(MediaLabel label) {
    if (label.rule case final rule?) {
      ref.read(labelMatchesProvider(labelQueryOf(label, rule)).notifier).more().ignore();
    }
  }

  Future<void> _addTitles(BuildContext context, LabelContents contents) {
    final label = contents.label;
    return showAddTitles(
      context,
      goal: TitleGoal(
        id: label.id,
        name: label.title(context),
        icon: label.lineIcon,
        suggested: context.localized.labelSuggested(label.title(context)),
        set: (container, items, {required inside}) async {
          setAllLabelled(container, label.id, items.map(LabelTarget.of).nonNulls.toList(), inside: inside);
          return null;
        },
      ),
      members: contents.items.take(5).toList().reversed.toList(),
      inside: [...LabelTitles.idsOf(contents.items), ...LabelTitles.idsOf(contents.watched)],
    );
  }

  void _takeOutWatched(BuildContext context, LabelContents contents) {
    final undo = ref
        .read(labelsProvider.notifier)
        .setItems(contents.label.id, LabelTitles.idsOf(contents.watched), inside: false);
    final remote = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    FladderSnack.show(
      context.localized.labelRemovedFrom(contents.label.title(context)),
      context: context,
      tag: LabelScope,
      actionLabel: remote ? null : context.localized.labelUndo,
      onActionPressed: remote ? null : undo,
    );
  }

  Future<void> _sort(BuildContext context, MediaLabel label, {bool home = false}) => showItemActions(context, [
    for (final sort in LabelSort.values)
      ItemActionButton(
        selected: sort == (home ? label.homeSort : label.sort),
        label: Text(sort.label(context)),
        action: () {
          final labels = ref.read(labelsProvider.notifier);
          home ? labels.setHomeSort(label.id, sort) : labels.setSort(label.id, sort);
        },
      ),
  ], title: home ? context.localized.labelSortHome : context.localized.sortBy);

  List<ItemAction> _menu(BuildContext context, LabelContents contents) {
    final label = contents.label;
    return [
      ItemActionButton(
        icon: const Icon(IconsaxPlusLinear.add),
        label: Text(context.localized.labelAddTitles),
        action: () => _addTitles(this.context, contents),
      ),
      if (!label.isWatchLater)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.filter),
          label: Text(context.localized.labelFilters),
          action: () => showLabelFilters(this.context, label),
        ),
      ItemActionButton(
        icon: const Icon(IconsaxPlusLinear.edit_2),
        label: Text(context.localized.labelEdit),
        action: () => showLabelEditor(this.context, label),
      ),
      if (contents.items.isNotEmpty)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.tick_square),
          label: Text(context.localized.labelChoose),
          action: () => setState(() => _chosen = {}),
        ),
      ...labelPlaceActions(this.context, ref, label.id),
      if (!label.isWatchLater)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.copy),
          label: Text(context.localized.labelCopy),
          action: () => copyLabel(this.context, label),
        ),
      if (label.rule != null && ref.read(labelsProvider).takenOut(label.id).isNotEmpty)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.eye_slash),
          label: Text(context.localized.labelTakenOut),
          action: () => showTakenOut(this.context, label),
        ),
      ItemActionButton(
        icon: const Icon(IconsaxPlusLinear.tag),
        label: Text(context.localized.labelsMine),
        action: () => this.context.router.push(const LabelsRoute()),
      ),
      if (label.rule == null && contents.marked > 0)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.broom),
          label: Text(context.localized.labelEmptyOut),
          action: () => emptyLabel(this.context, label),
        ),
      if (!label.isWatchLater)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.trash),
          label: Text(context.localized.labelDelete),
          danger: true,
          action: () => deleteLabel(this.context, label),
        ),
    ];
  }
}

/// The top of the page: the label, one of its titles over its picture, and
/// how the grid under it is laid out.
class _Head extends StatelessWidget {
  const _Head({
    required this.contents,
    required this.actions,
    required this.picks,
    required this.pick,
    required this.shuffle,
    required this.padding,
    required this.kinds,
    required this.series,
    required this.count,
    required this.onSeries,
    required this.onPick,
    required this.onSort,
    required this.onHomeSort,
    required this.onEdit,
  });

  final LabelContents contents;
  final List<Widget> actions;
  final List<ItemBaseModel> picks;
  final ItemBaseModel? pick;
  final Widget shuffle;
  final EdgeInsets padding;
  final bool kinds;
  final bool? series;
  final int count;
  final ValueChanged<bool?> onSeries;
  final ValueChanged<ItemBaseModel> onPick;

  /// Told where the chip is: with a mouse the orders hang off it.
  final ValueChanged<BuildContext> onSort;

  /// Null where the row on Home has no order of its own.
  final ValueChanged<BuildContext>? onHomeSort;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final phone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final pick = this.pick;
    final label = contents.label;
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Under the top row's buttons.
          SizedBox(height: MediaQuery.paddingOf(context).top + AdaptiveLayout.of(context).topBarHeight + 72),
          Row(
            spacing: 12,
            children: [
              Icon(label.boldIcon, size: 28),
              Flexible(
                child: DetailTitleLine(
                  child: Text(
                    label.title(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              SubtleIconButton(icon: IconsaxPlusLinear.edit_2, tooltip: context.localized.labelEdit, onTap: onEdit),
            ],
          ),
          if (label.rule case final rule?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _RuleChips(label: label, rule: rule),
            ),
          if (actions.isNotEmpty) ...[const SizedBox(height: 12), Wrap(spacing: 8, runSpacing: 8, children: actions)],
          if (pick != null)
            _Pick(
              gap: DetailArtworkGap(share: phone ? 0.35 : 0.12),
              items: picks,
              item: pick,
              shuffle: shuffle,
              onPick: onPick,
            ),
          const SizedBox(height: 20),
          if (contents.marked > 0)
            ScrollWhenShort(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: Row(
                spacing: 8,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 4),
                    child: Text(context.localized.labelTitleCount(count), style: theme.textTheme.titleSmall),
                  ),
                  if (kinds)
                    for (final shows in const [false, true])
                      LookChip(
                        selected: series == shows,
                        label: Text(
                          (shows ? FladderItemType.series : FladderItemType.movie).label(context.localized, count: 2),
                        ),
                        onTap: () => onSeries(series == shows ? null : shows),
                      ),
                  Builder(
                    builder: (chip) => LookChip(
                      icon: const Icon(IconsaxPlusLinear.sort),
                      tooltip: context.localized.sortBy,
                      label: Text(label.sort.label(context)),
                      onTap: () => onSort(chip),
                    ),
                  ),
                  if (onHomeSort case final onHomeSort?)
                    Builder(
                      builder: (chip) => LookChip(
                        icon: const Icon(IconsaxPlusLinear.home_2),
                        tooltip: context.localized.labelSortHome,
                        label: Text(context.localized.labelSortHomeIs(label.homeSort.label(context))),
                        onTap: () => onHomeSort(chip),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// How many titles are chosen, and what can be done with them.
class _ChosenBar extends StatelessWidget {
  const _ChosenBar({required this.count, required this.actions});

  final int count;
  final List<ItemAction> actions;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(12, 12, 12, 12 + MediaQuery.paddingOf(context).bottom),
    child: LookPanel(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 12, end: 8),
              child: Text(
                context.localized.selectedCount(count),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
          ),
          for (final action in actions.whereType<ItemActionButton>())
            LookIconButton(
              icon: action.icon!,
              tooltip: (action.label as Text).data,
              onTap: action.action == null ? null : () => action.action!(),
            ),
        ],
      ),
    ),
  );
}

/// The filters of a label that fills itself, each opening its own choices.
class _RuleChips extends ConsumerWidget {
  const _RuleChips({required this.label, required this.rule});

  final MediaLabel label;
  final LabelRule rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final MapEntry(key: part, value: asked)
          in rule.parts(context.localized, ref.watch(labelsProvider).names(context.localized)).entries)
        LookChip(
          key: ValueKey(part),
          selected: true,
          tooltip: part.label(context.localized),
          label: Text(asked.length > 3 ? '${asked.take(2).join(', ')} +${asked.length - 2}' : asked.join(', ')),
          onTap: () => showLabelFilters(context, label, part: part),
        ),
      LookChip(
        icon: const Icon(IconsaxPlusLinear.filter_add),
        label: Text(context.localized.labelFilters),
        onTap: () => showLabelFilters(context, label),
      ),
    ],
  );
}

/// The label's titles going by over their pictures, one at a time: what it
/// is, to play it, and the whole label mixed.
class _Pick extends ConsumerStatefulWidget {
  const _Pick({
    required this.gap,
    required this.items,
    required this.item,
    required this.shuffle,
    required this.onPick,
  });

  /// Where the picture is clear.
  final Widget gap;
  final List<ItemBaseModel> items;
  final ItemBaseModel item;
  final Widget shuffle;
  final ValueChanged<ItemBaseModel> onPick;

  @override
  ConsumerState<_Pick> createState() => _PickState();
}

class _PickState extends ConsumerState<_Pick> {
  /// The selection is on a button that is about the title shown: it stays.
  bool _chosen = false;

  int get _at => widget.items.indexWhere((item) => item.id == widget.item.id);

  void _step(int by) => widget.onPick(widget.items[(_at + by) % widget.items.length]);

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final theme = Theme.of(context);
    final phone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final turns = widget.items.length > 1;
    final overview = item.overview;
    final name = theme.textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.bold);
    final line = MediaQuery.textScalerOf(context).scale(name?.fontSize ?? 32) * (name?.height ?? 1.25);
    return TurnsByItself(
      current: item.id,
      interval: kDetailedBannerInterval,
      held: _chosen,
      onTurn: turns ? () => _step(1) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // A swipe across the picture is the next one, or the one before.
        onHorizontalDragEnd: !turns
            ? null
            : (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (velocity.abs() < 200) return;
                _step((velocity < 0) == (Directionality.of(context) == TextDirection.ltr) ? 1 : -1);
              },
        child: Column(
          crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          spacing: 8,
          children: [
            widget.gap,
            // As high for a short name as for a long one: the grid under it
            // stays where it is as they go by.
            SizedBox(
              width: double.infinity,
              height: line * 2 + 8 + 32,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
                child: Column(
                  key: ValueKey(item.id),
                  mainAxisAlignment: MainAxisAlignment.end,
                  crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Flexible(
                      child: Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: phone ? TextAlign.center : TextAlign.start,
                        style: name,
                      ),
                    ),
                    MetadataLabels(
                      productionYear: overview.productionYear?.toString(),
                      runTime: item.type == FladderItemType.series ? null : overview.runTime,
                      communityRating: overview.communityRating,
                      alignment: phone ? WrapAlignment.center : WrapAlignment.start,
                    ),
                  ],
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: phone ? WrapAlignment.center : WrapAlignment.start,
              children: [
                _about(
                  MediaPlayButton(
                    item: item,
                    showRestartOption: false,
                    // On a remote the page opens on what goes for all of them.
                    autoFocus: turns ? false : null,
                    onPressed: (_) => item.play(context, ref),
                    onLongPressed: (_) => item.play(context, ref, showPlaybackOption: true),
                  ),
                ),
                widget.shuffle,
                _about(
                  SubtleIconButton(
                    icon: IconsaxPlusLinear.info_circle,
                    tooltip: context.localized.showDetails,
                    onTap: () => item.navigateTo(context),
                  ),
                ),
              ],
            ),
            if (turns)
              // A remote turns them with left and right, and OK for the next.
              _about(
                FocusButton(
                  borderRadius: BorderRadius.circular(12),
                  onTap: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad ? () => _step(1) : null,
                  onKeyEvent: _onDotsKey,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: PageDots(
                      count: widget.items.length,
                      current: _at,
                      color: theme.colorScheme.onSurface,
                      onTap: (index) => widget.onPick(widget.items[index]),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  KeyEventResult _onDotsKey(FocusNode node, KeyEvent event) {
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    // Off the first one to the left is the way to the side bar.
    if (by == 0 || (by < 0 && _at == 0)) return KeyEventResult.ignored;
    if (event is! KeyUpEvent) _step(by);
    return KeyEventResult.handled;
  }

  Widget _about(Widget button) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (focused) => setState(() => _chosen = focused),
    child: button,
  );
}

/// What is said under the grid, or in its place: still coming, not come, or
/// nothing in it - and then how to put something in.
class _Foot extends ConsumerWidget {
  const _Foot({required this.contents, required this.padding, required this.actions, required this.onRetry});

  final LabelContents contents;
  final EdgeInsets padding;

  /// How to put something in, when nothing is.
  final List<Widget> actions;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    final icon = contents.label.lineIcon;
    if (contents.loading) {
      return ContentStateSwitch(state: ContentState.loading, content: (_) => const SizedBox.shrink());
    }
    if (contents.failed) {
      return EmptyState(
        icon: IconsaxPlusLinear.cloud_cross,
        title: l10n.labelLoadFailed,
        dense: contents.items.isNotEmpty,
        actions: [EmptyStateAction(label: l10n.retry, onTap: onRetry, primary: true)],
      );
    }
    if (contents.items.isNotEmpty) return const SizedBox.shrink();
    if (contents.watched.isNotEmpty) return EmptyState(icon: icon, title: l10n.labelAllWatched);
    if (contents.marked > 0 && ref.watch(settledOfflineProvider)) {
      return EmptyState(icon: icon, title: l10n.labelNoneOffline);
    }
    return EmptyState(
      icon: icon,
      title: contents.label.rule == null ? l10n.labelEmpty(contents.label.title(context)) : l10n.labelNoneMatch,
      footer: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: actions),
      hint: switch (AdaptiveLayout.inputDeviceOf(context)) {
        InputDevice.touch => l10n.labelEmptyTouch,
        InputDevice.pointer => l10n.labelEmptyMouse,
        InputDevice.dPad => l10n.labelEmptyRemote,
      },
    );
  }
}

/// The end of what is here of a label the server has more of: asks for that
/// as it comes into view.
class _More extends StatelessWidget {
  const _More({required this.contents, required this.onMore});

  final LabelContents contents;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) onMore();
    });
    return const Padding(
      padding: EdgeInsets.all(24),
      child: Center(child: LookSpinner()),
    );
  }
}

/// How many are out of view because they have been watched, and what to do
/// about them.
class _WatchedLine extends StatelessWidget {
  const _WatchedLine({
    required this.count,
    required this.shown,
    required this.padding,
    required this.onShow,
    required this.onTakeOut,
  });

  final int count;
  final bool shown;
  final EdgeInsets padding;
  final VoidCallback onShow;
  final VoidCallback onTakeOut;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding.copyWith(top: 24, bottom: 8),
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(context.localized.labelWatchedHidden(count), style: Theme.of(context).textTheme.titleSmall),
        LookChip(
          selected: shown,
          icon: Icon(shown ? IconsaxPlusLinear.eye_slash : IconsaxPlusLinear.eye),
          label: Text(context.localized.labelWatchedShow),
          onTap: onShow,
        ),
        LookChip(
          icon: const Icon(IconsaxPlusLinear.tag_cross),
          label: Text(context.localized.labelWatchedTakeOut),
          onTap: onTakeOut,
        ),
      ],
    ),
  );
}

class _Fill extends StatelessWidget {
  const _Fill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * 0.8,
    child: Center(child: child),
  );
}
