import 'dart:async';

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/search_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/models/title_goal.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
/// Puts titles in [goal] from its own page: some the server finds alike to
/// what is in it, a search across the films and shows, and a way into the
/// library with every filter, to pick from there.
///
/// [members] are those in it now, and [inside] their ids where not all of
/// them are at hand. True when something was added or taken out.
Future<bool> showAddTitles(
  BuildContext context, {
  required TitleGoal goal,
  required List<ItemBaseModel> members,
  Iterable<String>? inside,
}) async {
  var changed = false;
  var browse = false;
  await showDialogAdaptive(
    context: context,
    builder: (context) => _AddTitles(
      goal: goal,
      members: members,
      inside: {...?inside, for (final item in members) item.id},
      onChanged: () => changed = true,
      onBrowse: () => browse = true,
    ),
  );
  if (browse && context.mounted) {
    // Waited for, so the page fetches again once the picking is done.
    await context.router.push(LibrarySearchRoute(
      types: const {FladderItemType.movie: true, FladderItemType.series: true},
      recursive: true,
      pickFor: goal,
    ));
    return true;
  }
  return changed;
}

class _AddTitles extends ConsumerStatefulWidget {
  const _AddTitles({
    required this.goal,
    required this.members,
    required this.inside,
    required this.onChanged,
    required this.onBrowse,
  });

  final TitleGoal goal;
  final List<ItemBaseModel> members;
  final Set<String> inside;
  final VoidCallback onChanged;
  final VoidCallback onBrowse;

  @override
  ConsumerState<_AddTitles> createState() => _AddTitlesState();
}

class _AddTitlesState extends ConsumerState<_AddTitles> {
  final _query = TextEditingController();
  Timer? _debounce;

  /// What is in it now, as changed from here.
  late final Set<String> _inside = {...widget.inside};

  /// Titles being added or taken out right now, so a second press waits.
  final Set<String> _busy = {};

  List<ItemBaseModel>? _suggestions;

  /// Nothing alike was found: [_suggestions] are the newest there are.
  bool _newest = false;
  List<ItemBaseModel>? _results;
  bool _searching = false;
  int _search = 0;

  static const _kinds = [BaseItemKind.movie, BaseItemKind.series];

  @override
  void initState() {
    super.initState();
    _loadSuggestions();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  /// What the server finds alike to a collection and to its newest
  /// entries, the titles that turn up most often first. A franchise's next
  /// film tends to be alike to every film in it.
  Future<void> _loadSuggestions() async {
    final related = ref.read(relatedUtilityProvider);
    final seeds = [
      ?widget.goal.alike,
      ...widget.members.reversed.take(5).map((e) => e.id),
    ];
    final lists = await Future.wait(seeds.map((id) => related
        .relatedContent(id)
        .then((response) => response.body ?? <ItemBaseModel>[])
        .catchError((_) => <ItemBaseModel>[])));
    if (!mounted) return;
    final counts = <String, int>{};
    final byId = <String, ItemBaseModel>{};
    for (final list in lists) {
      for (final item in list) {
        if (item.type != FladderItemType.movie && item.type != FladderItemType.series) continue;
        if (item.id == widget.goal.id) continue;
        counts[item.id] = (counts[item.id] ?? 0) + 1;
        byId[item.id] = item;
      }
    }
    final ranked = byId.values.toList()..sort((a, b) => counts[b.id]!.compareTo(counts[a.id]!));
    var found = ranked.where((item) => !_inside.contains(item.id)).take(24).toList();
    final newest = found.isEmpty && widget.goal.alike == null;
    if (newest) {
      try {
        final response = await ref.read(jellyApiProvider).itemsGet(
          includeItemTypes: _kinds,
          recursive: true,
          sortBy: [ItemSortBy.datecreated],
          sortOrder: [SortOrder.descending],
          limit: 24,
          fields: [ItemFields.primaryimageaspectratio],
        );
        found = (response.body?.items ?? const []).where((item) => !_inside.contains(item.id)).toList();
      } catch (_) {}
      if (!mounted) return;
    }
    setState(() {
      _newest = newest;
      _suggestions = found;
    });
  }

  void _onQuery(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() {
        _results = null;
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 350), () => _runSearch(value.trim()));
  }

  Future<void> _runSearch(String query) async {
    final search = ++_search;
    var found = const <ItemBaseModel>[];
    try {
      final response = await ref.read(jellyApiProvider).itemsGet(
        searchTerm: query,
        includeItemTypes: _kinds,
        recursive: true,
        limit: 40,
        fields: [ItemFields.primaryimageaspectratio],
      );
      found = response.body?.items ?? const [];
    } catch (_) {}
    if (!mounted || search != _search) return;
    setState(() {
      _searching = false;
      _results = found;
    });
  }

  Future<void> _toggle(ItemBaseModel item) async {
    if (_busy.contains(item.id)) return;
    final adding = !_inside.contains(item.id);
    setState(() => _busy.add(item.id));
    final container = ProviderScope.containerOf(context, listen: false);
    final wrong = await widget.goal.set(container, [item], inside: adding);
    if (!mounted) return;
    setState(() {
      _busy.remove(item.id);
      if (wrong == null) {
        adding ? _inside.add(item.id) : _inside.remove(item.id);
      }
    });
    if (wrong == null) {
      widget.onChanged();
    } else {
      FladderSnack.show(wrong, context: context);
    }
  }

  void _browseLibrary() {
    widget.onBrowse();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final typed = _query.text.trim().isNotEmpty;
    final list = typed ? _results : _suggestions;
    final loading = typed ? _searching || _results == null : _suggestions == null;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 560,
        maxHeight: AdaptiveLayout.viewSizeOf(context) >= ViewSize.tablet
            ? MediaQuery.sizeOf(context).height * 0.85
            : double.infinity,
      ),
      child: ActionContent(
        title: SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(context.localized.collectionAddTitles, style: LookPanel.titleStyle(context)),
              Text(
                widget.goal.name,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            SearchField(
              label: context.localized.collectionSearchTitles,
              controller: _query,
              autoFocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer,
              onChanged: _onQuery,
              onCleared: () => _onQuery(''),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                typed
                    ? context.localized.collectionSearchResults
                    : _newest
                        ? context.localized.labelNewest
                        : widget.goal.suggested,
                style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
            Flexible(
              child: loading
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: LookSpinner()),
                    )
                  : list!.isEmpty
                      ? typed
                          ? noResultsState(context, query: _query.text, dense: true)
                          : EmptyState(
                              dense: true,
                              icon: IconsaxPlusLinear.box_add,
                              title: context.localized.collectionNoSuggestions,
                            )
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: list.length,
                          itemBuilder: (context, index) {
                            final item = list[index];
                            return _TitleRow(
                              item: item,
                              inside: _inside.contains(item.id),
                              busy: _busy.contains(item.id),
                              onToggle: () => _toggle(item),
                            );
                          },
                        ),
            ),
          ],
        ),
        actions: [
          // Under each other where a narrow phone has no room for both.
          Expanded(
            child: OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              overflowSpacing: 8,
              children: [
                // The dialog's own buttons, at its size: browsing is a way on,
                // not a cancel, so the look's secondary one with its icon.
                LookDialogAction.secondary(
                  label: context.localized.collectionBrowseLibrary,
                  onTap: _browseLibrary,
                  icon: const Icon(IconsaxPlusLinear.filter_search),
                ),
                LookDialogAction(
                  label: context.localized.done,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A title with its poster and year, and whether it is in there - a
/// press puts it in or takes it out again. The look's row: its selected fill
/// once the title is in, and the look's colours for its words and marks, so a
/// lit spotlight row is dark on light like every other.
class _TitleRow extends StatelessWidget {
  const _TitleRow({required this.item, required this.inside, required this.busy, required this.onToggle});

  final ItemBaseModel item;
  final bool inside;
  final bool busy;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final year = item.overview.yearAired ?? item.overview.productionYear;
    final subtitle = [
      if (year != null && year > 0) '$year',
      item.type.label(context.localized),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: LookButton(
        role: LookRole.row,
        selected: inside,
        // A title is content, not a control: full strength at rest, where
        // spotlight quiets its controls.
        content: inside ? null : scheme.onSurface,
        height: null,
        padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
        // Pressable while it waits, doing nothing then (the toggle guards):
        // a button with nothing to do gives up the remote's selection.
        onTap: onToggle,
        child: Builder(builder: (context) {
          final ink = DefaultTextStyle.of(context).style.color ?? scheme.onSurface;
          final quiet = lookRowQuiet(context);
          return Row(
            spacing: 12,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  width: 40,
                  height: 60,
                  color: scheme.surfaceContainerHighest,
                  child: FladderImage(
                    image: item.images?.primary,
                    fit: BoxFit.cover,
                    placeHolder: Icon(item.type.icon, size: 18),
                  ),
                ),
              ),
              Expanded(
                child: LookRowText(title: item.name, subtitle: subtitle, subtitleLines: 1),
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                child: busy
                    ? SizedBox.square(
                        key: const ValueKey('busy'),
                        dimension: 20,
                        child: LookSpinner(color: ink),
                      )
                    : Row(
                        key: ValueKey(inside),
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          Icon(
                            inside ? IconsaxPlusBold.tick_circle : IconsaxPlusLinear.add_circle,
                            size: LookRowMetrics.iconSize,
                            color: inside ? ink : quiet,
                          ),
                          Text(
                            inside ? context.localized.collectionInIt : context.localized.add,
                            style: theme.textTheme.labelLarge?.copyWith(color: inside ? ink : quiet),
                          ),
                        ],
                      ),
              ),
            ],
          );
        }),
      ),
    );
  }
}
