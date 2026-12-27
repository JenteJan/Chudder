import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:clock/clock.dart';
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
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_editor.dart';
import 'package:chudder/screens/labels/label_rule_editor.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/add_titles/add_titles_dialog.dart';
import 'package:chudder/models/title_goal.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/poster_grid.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/scroll_when_short.dart';
import 'package:chudder/widgets/shared/subtle_icon_button.dart';

/// Everything in one label, with something from it to watch today on top.
@RoutePage()
class LabelScreen extends ConsumerStatefulWidget {
  const LabelScreen({@PathParam('labelId') required this.labelId, super.key});

  final String labelId;

  @override
  ConsumerState<LabelScreen> createState() => _LabelScreenState();
}

class _LabelScreenState extends ConsumerState<LabelScreen> {
  late final LabelItems _pool = ref.read(labelItemsProvider.notifier);

  /// The title on top once another one was asked for.
  String? _pick;

  /// Films or shows alone; null for both.
  bool? _series;

  bool _showWatched = false;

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
    final picks = contents.picks(clock.now());
    final pick = picks.where((item) => item.id == _pick).firstOrNull ?? picks.firstOrNull;
    final both = contents.mixed;
    final series = both ? _series : null;
    final shown = series == null ? contents.items : LabelTitles.ofKind(contents.items, series: series);
    final empty = !contents.loading && !contents.failed && contents.items.isEmpty && contents.watched.isEmpty;
    final actions = [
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

    return LabelScope(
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
          pick: pick,
          padding: padding,
          series: series,
          kinds: both,
          count: contents.loading || (contents.more && series == null)
              ? contents.marked - contents.watched.length
              : shown.length,
          onSeries: (value) => setState(() => _series = value),
          onOther: picks.length < 2
              ? null
              : () => setState(() {
                  final at = picks.indexWhere((item) => item.id == pick?.id);
                  _pick = picks[(at + 1) % picks.length].id;
                }),
          onSort: (chip) => _sort(chip, label),
          onHomeSort: label.rule == null || !ref.watch(homeRowsProvider).shows('${HomeRowKeys.label}${label.id}')
              ? null
              : (chip) => _sort(chip, label, home: true),
          onEdit: () => showLabelEditor(context, label),
        ),
        slivers: (context, padding) => [
          if (shown.isNotEmpty)
            SliverPadding(
              padding: padding,
              sliver: SliverPosterGrid(posters: shown, type: FladderItemType.movie),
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
                sliver: SliverPosterGrid(posters: contents.watched, type: FladderItemType.movie),
              ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 48)),
        ],
      ),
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

/// The top of the page: the label, the title for today over its picture, and
/// how the grid under it is laid out.
class _Head extends StatelessWidget {
  const _Head({
    required this.contents,
    required this.actions,
    required this.pick,
    required this.padding,
    required this.kinds,
    required this.series,
    required this.count,
    required this.onSeries,
    required this.onOther,
    required this.onSort,
    required this.onHomeSort,
    required this.onEdit,
  });

  final LabelContents contents;
  final List<Widget> actions;
  final ItemBaseModel? pick;
  final EdgeInsets padding;
  final bool kinds;
  final bool? series;
  final int count;
  final ValueChanged<bool?> onSeries;
  final VoidCallback? onOther;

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
          if (pick != null) ...[DetailArtworkGap(share: phone ? 0.35 : 0.12), _Pick(item: pick, onOther: onOther)],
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

/// The filters of a label that fills itself, each opening its own choices.
class _RuleChips extends StatelessWidget {
  const _RuleChips({required this.label, required this.rule});

  final MediaLabel label;
  final LabelRule rule;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final MapEntry(key: part, value: asked) in rule.parts(context.localized).entries)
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

/// The title for today: what it is, to play it, and to be offered another.
class _Pick extends ConsumerWidget {
  const _Pick({required this.item, required this.onOther});

  final ItemBaseModel item;
  final VoidCallback? onOther;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final phone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final overview = item.overview;
    return Column(
      crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(context.localized.labelForToday, style: theme.textTheme.titleSmall),
        Text(
          item.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: phone ? TextAlign.center : TextAlign.start,
          style: theme.textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        MetadataLabels(
          productionYear: overview.productionYear?.toString(),
          runTime: item.type == FladderItemType.series ? null : overview.runTime,
          communityRating: overview.communityRating,
          alignment: phone ? WrapAlignment.center : WrapAlignment.start,
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: phone ? WrapAlignment.center : WrapAlignment.start,
          children: [
            MediaPlayButton(
              item: item,
              showRestartOption: false,
              onPressed: (_) => item.play(context, ref),
              onLongPressed: (_) => item.play(context, ref, showPlaybackOption: true),
            ),
            if (onOther != null)
              LookButton(
                role: LookRole.secondary,
                height: lookActionHeight,
                // On a phone the three only fit beside each other without it.
                icon: phone ? null : const Icon(IconsaxPlusLinear.shuffle),
                onTap: onOther,
                child: Text(context.localized.labelSomethingElse),
              ),
            SubtleIconButton(
              icon: IconsaxPlusLinear.info_circle,
              tooltip: context.localized.showDetails,
              onTap: () => item.navigateTo(context),
            ),
          ],
        ),
      ],
    );
  }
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
