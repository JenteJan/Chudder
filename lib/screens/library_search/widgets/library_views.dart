import 'dart:ui';

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_sticky_header/flutter_sticky_header.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';
import 'package:sliver_tools/sliver_tools.dart';

import 'package:chudder/models/boxset_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/photos_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/media/poster_list_item.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/util/theme_extensions.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/grid_focus_traveler.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

final libraryViewTypeProvider = StateProvider<LibraryViewTypes>((ref) {
  return LibraryViewTypes.grid;
});

enum LibraryViewTypes {
  grid(icon: IconsaxPlusLinear.grid_2),
  list(icon: IconsaxPlusLinear.grid_6),
  masonry(icon: IconsaxPlusLinear.grid_3);

  const LibraryViewTypes({required this.icon});

  String label(BuildContext context) => switch (this) {
        LibraryViewTypes.grid => context.localized.grid,
        LibraryViewTypes.list => context.localized.list,
        LibraryViewTypes.masonry => context.localized.masonry,
      };

  final IconData icon;
}

/// The widest the list view's rows get.
const double _listMaxWidth = 960;

class LibraryViews extends ConsumerStatefulWidget {
  final List<ItemBaseModel> items;
  final GroupBy groupByType;
  final Function(ItemBaseModel)? onPressed;
  final Set<ItemActions> excludeActions = const {ItemActions.openParent};
  const LibraryViews({required this.items, required this.groupByType, this.onPressed, super.key});

  @override
  ConsumerState<LibraryViews> createState() => _LibraryViewsState();
}

/// A card as it was last handed to the grid, and what it was made from.
class _Cell {
  const _Cell(this.item, this.selected, this.slot, this.widget);

  final ItemBaseModel item;
  final bool selected;

  /// The grid's own context for the slot, where the card's callbacks need
  /// it. A slot scrolled away and back is a new one, and gets a new card.
  final BuildContext? slot;
  final Widget widget;
}

class _LibraryViewsState extends ConsumerState<LibraryViews> {
  List<ItemBaseModel> get items => widget.items;
  GroupBy get groupByType => widget.groupByType;
  Set<ItemActions> get excludeActions => widget.excludeActions;
  Key? get key => widget.key;

  /// The cards already made, by item.
  ///
  /// The page above rebuilds this whole view whenever anything about the
  /// library changes, and while scrolling that is every page that loads - the
  /// loading flag going on, the new items, the flag going off again: three
  /// times per page. Each time every card in the grid, a few screens' worth,
  /// was made again and rebuilt all the way down to its picture, all in one
  /// frame, in the middle of a fling. A card whose
  /// item and selection have not changed is now handed back as the very same
  /// widget, which Flutter recognises and does not rebuild at all.
  final Map<String, _Cell> _cells = {};

  /// What every card depends on beyond its own item. Any change and they are
  /// all made again.
  Object? _cellsMadeFor;

  Widget _cell(ItemBaseModel item, bool selected, Widget Function() make, {BuildContext? slot}) {
    final cached = _cells[item.id];
    if (cached != null && identical(cached.item, item) && cached.selected == selected && identical(cached.slot, slot)) {
      return cached.widget;
    }
    final made = make();
    _cells[item.id] = _Cell(item, selected, slot, made);
    return made;
  }

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      sliver: SliverAnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: _getWidget(context, ref),
      ),
    );
  }

  Widget _getWidget(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(librarySearchProvider(key!).select((value) => value.selectedPosters));
    // By id, once per build of the grid. Each cell asked the list whether it
    // held the cell's item, which after "select all" was every item compared
    // against every other item on every rebuild.
    final selectedIds = {for (final item in selected) item.id};
    final posterSizeMultiplier = ref.watch(clientSettingsProvider.select((value) => value.posterSize));
    final libraryProvider = ref.read(librarySearchProvider(key!).notifier);
    final posterSize = MediaQuery.sizeOf(context).width / (AdaptiveLayout.poster(context).gridRatio * posterSizeMultiplier);
    final decimal = posterSize - posterSize.toInt();

    final sortingOptions = ref.watch(librarySearchProvider(key!).select((value) => value.filters.sortingOption));

    // Asked once here rather than from inside every cell's builder. The
    // check used to compare the folder's *type* against a model class, which
    // is never true, so neither action ever appeared; it is the folder itself
    // that is a collection or a playlist.
    final folder = ref.watch(librarySearchProvider(key!).select((value) => value.folderOverwrite.included.firstOrNull));
    final inCollection = folder is BoxSetModel;
    final inPlaylist = folder is PlaylistModel;
    final viewType = ref.watch(libraryViewTypeProvider);

    final madeFor = (
      viewType,
      sortingOptions,
      inCollection,
      inPlaylist,
      libraryProvider,
      Localizations.localeOf(context),
    );
    // Kept to roughly what is on the page: a library that has been filtered a
    // few times over should not keep the cards of every item it ever showed.
    if (_cellsMadeFor != madeFor || _cells.length > items.length * 2 + 200) {
      _cells.clear();
      _cellsMadeFor = madeFor;
    }

    List<ItemAction> otherActions(ItemBaseModel item) {
      if (!inCollection && !inPlaylist) return const [];
      return [
        if (inCollection) ...{
          ItemActionButton(
            label: Text(context.localized.removeFromCollection),
            icon: const Icon(IconsaxPlusLinear.archive_slash),
            danger: true,
            action: () async {
              await libraryProvider.removeFromCollection(items: [item]);
              if (context.mounted) {
                context.refreshData();
              }
            },
          )
        },
        if (inPlaylist) ...{
          ItemActionButton(
            label: Text(context.localized.removeFromPlaylist),
            icon: const Icon(IconsaxPlusLinear.archive_minus),
            danger: true,
            action: () async {
              await libraryProvider.removeFromPlaylist(items: [item]);
              if (context.mounted) {
                context.refreshData();
              }
            },
          )
        }
      ];
    }

    switch (viewType) {
      case LibraryViewTypes.grid:
        Widget createGrid(List<ItemBaseModel> items) => SliverLayoutBuilder(builder: (context, constraints) {
          // The grid's own width, not the window's: the side bar and the
          // letter strip's gutter come off it, and a cell sized for the whole
          // window left too little room under the picture for its title.
          final width = constraints.crossAxisExtent;
          final cellWidth = (MediaQuery.sizeOf(context).width / posterSize).floorToDouble();
          final crossAxisCount = ((MediaQuery.sizeOf(context).width / cellWidth).floor()).clamp(2, 10);
          final itemWidth = (width - 8 * (crossAxisCount - 1)) / crossAxisCount;
          final slotArtRatio = items.getMostCommonType.posterArtRatio;
          return GridFocusTraveler(
            itemCount: items.length,
            crossAxisCount: crossAxisCount,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              // The picture whole at this column width, and two lines under it.
              childAspectRatio: posterCardRatioForWidth(
                context,
                artRatio: slotArtRatio,
                width: itemWidth,
                maxLines: 2,
              ),
            ),
            itemBuilder: (other, selectedIndex, index) {
              final item = items[index];
              final isSelected = selectedIds.contains(item.id);
              return _cell(
                item,
                isSelected,
                slot: other,
                () => PosterWidget(
                  key: Key(item.id),
                  poster: item,
                  maxLines: 2,
                  // A square cover among posters sits on a plate of the
                  // poster's shape, so the rows stay even.
                  slotArtRatio: slotArtRatio,
                  subTitle: item.subTitle(sortingOptions),
                  excludeActions: excludeActions,
                  otherActions: otherActions(item),
                  selected: isSelected,
                  onUserDataChanged: (id, newData) => libraryProvider.updateUserData(id, newData),
                  onItemRemoved: (oldItem) => libraryProvider.removeFromPosters([oldItem.id]),
                  onItemUpdated: (newItem) => libraryProvider.updateItem(newItem),
                  onPressed: (action, item) async => onItemPressed(action, key, item, ref, context),
                  onFocusChanged: (focus) {
                    if (focus) {
                      other.ensureVisible();
                    }
                  },
                ),
              );
            },
          );
        });

        if (groupByType != GroupBy.none) {
          final groupedItems = groupItemsBy(context, items, groupByType);
          return MultiSliver(
              children: groupedItems.entries.map(
            (element) {
              final name = element.key;
              final group = element.value;
              return stickyHeaderBuilder(
                context,
                header: name,
                sliver: createGrid(group),
              );
            },
          ).toList());
        } else {
          return SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: createGrid(items),
          );
        }
      case LibraryViewTypes.list:
        Widget listBuilder(List<ItemBaseModel> items) {
          // A row is a picture, a title and a few marks: across a whole wide
          // window its favourite sat a thousand pixels from its name.
          return SliverConstrainedCrossAxis(
            maxExtent: _listMaxWidth,
            sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) {
              final poster = items[index];
              final isSelected = selectedIds.contains(poster.id);
              return FocusProvider(
                // The remote starts on the first row; a pointer has no use
                // for a focus mark on a row it never chose.
                autoFocus: index == 0 && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                child: _cell(
                  poster,
                  isSelected,
                  () => PosterListItem(
                    poster: poster,
                    selected: isSelected,
                    excludeActions: excludeActions,
                    otherActions: otherActions(poster),
                    subTitle: poster.subTitle(sortingOptions),
                    onUserDataChanged: (id, newData) => libraryProvider.updateUserData(id, newData),
                    onItemRemoved: (oldItem) => libraryProvider.removeFromPosters([oldItem.id]),
                    onItemUpdated: (newItem) => libraryProvider.updateItem(newItem),
                    onPressed: (action, item) async => onItemPressed(action, key, item, ref, context),
                  ),
                ),
              );
            },
          ),
          );
        }
        if (groupByType != GroupBy.none) {
          final groupedItems = groupItemsBy(context, items, groupByType);
          return MultiSliver(
              children: groupedItems.entries.map(
            (element) {
              final name = element.key;
              final group = element.value;
              return stickyHeaderBuilder(
                context,
                header: name,
                sliver: listBuilder(group),
              );
            },
          ).toList());
        }
        return listBuilder(items);
      case LibraryViewTypes.masonry:
        if (groupByType != GroupBy.none) {
          final groupedItems = groupItemsBy(context, items, groupByType);
          return MultiSliver(
              children: groupedItems.entries.map(
            (element) {
              final name = element.key;
              final group = element.value;
              return stickyHeaderBuilder(
                context,
                header: name,
                //MasonryGridView because SliverMasonryGrid breaks scrolling
                sliver: SliverToBoxAdapter(
                  child: MasonryGridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: (8 * decimal) + 8,
                    crossAxisSpacing: (8 * decimal) + 8,
                    gridDelegate: SliverSimpleGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent:
                          (MediaQuery.sizeOf(context).width ~/ (lerpDouble(250, 75, posterSizeMultiplier) ?? 1.0))
                                  .toDouble() *
                              12,
                    ),
                    itemCount: group.length,
                    itemBuilder: (context, index) {
                      final item = group[index];
                      final isSelected = selectedIds.contains(item.id);
                      return _cell(
                        item,
                        isSelected,
                        () => PosterWidget(
                          key: Key(item.id),
                          poster: item,
                          aspectRatio: item.primaryRatio,
                          selected: isSelected,
                          inlineTitle: true,
                          subTitle: item.subTitle(sortingOptions),
                          excludeActions: excludeActions,
                          otherActions: otherActions(item),
                          onUserDataChanged: (id, newData) => libraryProvider.updateUserData(id, newData),
                          onItemRemoved: (oldItem) => libraryProvider.removeFromPosters([oldItem.id]),
                          onItemUpdated: (newItem) => libraryProvider.updateItem(newItem),
                          onPressed: (action, item) async => onItemPressed(action, key, item, ref, this.context),
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ).toList());
        } else {
          return SliverMasonryGrid.count(
            mainAxisSpacing: (8 * decimal) + 8,
            crossAxisSpacing: (8 * decimal) + 8,
            crossAxisCount: posterSize.clamp(2, double.maxFinite).toInt(),
            childCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final isSelected = selectedIds.contains(item.id);
              return _cell(
                item,
                isSelected,
                () => PosterWidget(
                  poster: item,
                  key: Key(item.id),
                  aspectRatio: item.primaryRatio,
                  selected: isSelected,
                  inlineTitle: true,
                  excludeActions: excludeActions,
                  otherActions: otherActions(item),
                  subTitle: item.subTitle(sortingOptions),
                  onUserDataChanged: (id, newData) => libraryProvider.updateUserData(id, newData),
                  onItemRemoved: (oldItem) => libraryProvider.removeFromPosters([oldItem.id]),
                  onItemUpdated: (newItem) => libraryProvider.updateItem(newItem),
                  onPressed: (action, item) async => onItemPressed(action, key, item, ref, this.context),
                ),
              );
            },
          );
        }
    }
  }

  SliverStickyHeader stickyHeaderBuilder(
    BuildContext context, {
    required String header,
    Widget? sliver,
  }) {
    return SliverStickyHeader(
      header: Container(
        height: 50,
        alignment: Alignment.centerLeft,
        child: Transform.translate(
          offset: const Offset(-20, 0),
          child: Container(
            decoration: BoxDecoration(
              color: context.colors.surface.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                header,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ),
      ),
      sliver: sliver,
    );
  }

  Map<String, List<ItemBaseModel>> groupItemsBy(BuildContext context, List<ItemBaseModel> list, GroupBy groupOption) {
    switch (groupOption) {
      case GroupBy.dateAdded:
        final format = DateFormat.yMMMMd(context.localized.localeName);
        return groupBy(list, (poster) {
          final added = poster.overview.dateAdded;
          if (added == null) return context.localized.unknown;
          return format.format(DateTime(added.year, added.month, added.day));
        });
      case GroupBy.releaseDate:
        return groupBy(list, (poster) => poster.overview.yearAired?.toString() ?? context.localized.unknown);
      case GroupBy.rating:
        return groupBy(list, (poster) => poster.overview.parentalRating ?? context.localized.noRating);
      case GroupBy.tags:
        return groupByList(context, list, true);
      case GroupBy.genres:
        return groupByList(context, list, false);
      case GroupBy.name:
        return groupBy(list, (poster) => poster.name[0].capitalize());
      case GroupBy.type:
        return groupBy(list, (poster) => poster.type.label(context.localized));
      case GroupBy.none:
        return {};
    }
  }

  Future<void> onItemPressed(
    Function() action,
    Key? key,
    ItemBaseModel item,
    WidgetRef ref,
    BuildContext context,
  ) async {
    final selectMode = ref.read(librarySearchProvider(key!).select((value) => value.selecteMode));
    if (selectMode) {
      ref.read(librarySearchProvider(key).notifier).toggleSelection(item);
      return;
    }
    switch (item) {
      case PhotoModel _:
        final photoList = items.whereType<PhotoModel>().toList();
        if (context.mounted) {
          await context.router.push(PhotoViewerRoute(
            items: photoList,
            photoQueueSource: ref.read(librarySearchProvider(key).notifier).createPhotoQueueSource(shuffle: false),
            selected: item.id,
          ));
        }
        if (context.mounted) context.refreshData();
        break;
      default:
        action.call();
        break;
    }
  }
}

Map<String, List<ItemBaseModel>> groupByList(BuildContext context, List<ItemBaseModel> items, bool tags) {
  Map<String, int> tagsCount = {};
  for (var item in items) {
    for (var tag in (tags ? item.overview.tags : item.overview.genres)) {
      tagsCount[tag] = (tagsCount[tag] ?? 0) + 1;
    }
  }

  final sortedTags = tagsCount.keys.toList()..sort((a, b) => tagsCount[a]!.compareTo(tagsCount[b]!));
  // Rank by a lookup, not by scanning the sorted list from inside the
  // comparator: that was a walk of every tag for every comparison of every
  // item. And on a copy - it used to sort the item's own tag list in place.
  final rank = {for (var i = 0; i < sortedTags.length; i++) sortedTags[i]: i};

  final Map<String, List<ItemBaseModel>> groupedItems = {};

  for (final item in items) {
    final itemTags = (tags ? item.overview.tags : item.overview.genres).toList()
      ..sort((a, b) => (rank[a] ?? 0).compareTo(rank[b] ?? 0));
    var key = itemTags.take(2).join(', ');
    key = key.isNotEmpty ? key : context.localized.none;
    // Appended, not rebuilt: spreading the group into a new list for every
    // item made one big group cost the square of its size.
    groupedItems.putIfAbsent(key, () => []).add(item);
  }

  return groupedItems;
}
