import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/library_screen_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/util/fladder_image.dart';

/// Home and the bar in small, as they are being arranged.
class ArrangePreview extends ConsumerStatefulWidget {
  const ArrangePreview({required this.bar, this.library, this.rows, this.entries, this.moving, super.key});

  /// Whether it is the bar that is arranged, which then has its names.
  final bool bar;

  /// The library whose page is arranged, rather than Home.
  final LibraryKey? library;

  /// The rows and entries shown; as they are kept, for those not arranged.
  final List<String>? rows;
  final List<String>? entries;
  final String? moving;

  @override
  ConsumerState<ArrangePreview> createState() => _ArrangePreviewState();
}

class _ArrangePreviewState extends ConsumerState<ArrangePreview> {
  /// The rows as they were drawn last. The same one again is not built again:
  /// a step of a row being moved changes where they stand, not what is in
  /// them.
  Map<String, _SmallRow> _before = {};
  Map<String, _SmallRow> _drawn = {};

  _SmallRow _small(String key, String name, List<ItemBaseModel> titles, int most) {
    final row = _SmallRow(name: name, titles: titles.take(most).toList(), marked: key == widget.moving);
    final before = _before[key];
    return _drawn[key] = before != null && before.same(row) ? before : row;
  }

  List<ItemBaseModel> _titles(String key) {
    if (key.startsWith(HomeRowKeys.label)) {
      return ref.watch(labelContentsProvider((id: key.substring(2), row: true)))?.items ?? const [];
    }
    if (key.startsWith(HomeRowKeys.library)) {
      final id = key.substring(2);
      return ref.watch(
            viewsProvider.select(
              (value) => value.dashboardViews.where((view) => view.id == id).firstOrNull?.recentlyAdded,
            ),
          ) ??
          const [];
    }
    final data = ref.watch(dashboardProvider);
    return switch (key) {
      HomeRowKeys.carryOn => [...data.continueWatching, ...data.resumeVideo, ...data.nextUp],
      HomeRowKeys.liveTv => data.activePrograms,
      HomeRowKeys.suggestions => data.suggestions.firstOrNull?.posters ?? const [],
      HomeRowKeys.genres => data.genres.firstOrNull?.posters ?? const [],
      _ => const [],
    };
  }

  List<ItemBaseModel> _titlesIn(LibraryKey library, LibraryScreenModel rows, String key) {
    if (key.startsWith(LibraryRowKeys.label)) {
      final id = key.substring(LibraryRowKeys.label.length);
      return ref.watch(libraryLabelProvider((id: id, library: library)))?.items ?? const [];
    }
    if (key == LibraryRowKeys.favourites) return rows.favourites;
    final row = switch (key) {
      LibraryRowKeys.genres => rows.genres.firstOrNull,
      _ => [
        ...rows.recommendations,
        ...rows.storeRows,
      ].where((row) => libraryRowKeyOf(row) == key && row.posters.isNotEmpty).firstOrNull,
    };
    return row?.posters ?? const [];
  }

  @override
  Widget build(BuildContext context) {
    _before = {..._before, ..._drawn};
    _drawn = {};
    final ArrangePreview(:bar, :library, :moving) = widget;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    List<String> keys(List<Placed> places) => [
      for (final place in places)
        if (place.shown) place.key,
    ];
    final rows = widget.rows ?? keys(ref.watch(homeArrangementProvider(ref.watch(televisionProvider))));
    final entries = widget.entries ?? keys(ref.watch(barArrangementProvider(barKindOf(context))));
    List<ItemBaseModel> Function(String key) titlesOf = _titles;
    if (library != null) {
      ref.watch(libraryScreenProvider);
      final known = ref.read(libraryScreenProvider.notifier).peek(library.id);
      titlesOf = (key) => _titlesIn(library, known, key);
    }
    final drawn = [
      for (final key in rows)
        if (titlesOf(key) case final titles when titles.isNotEmpty) (key, titles),
    ];
    final names = {for (final (key, _) in drawn) key: placedLook(context, ref.watch, key)?.name ?? ''};
    Color? mark(String key) => key == moving ? colors.primary : null;

    return ExcludeSemantics(
      child: ExcludeFocus(
        child: IgnorePointer(
          child: AspectRatio(
            aspectRatio: 1.15,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: bar ? 132 : 40,
                      color: colors.surfaceContainer,
                      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
                      child: _Cut(
                        children: [
                          for (final key in entries)
                            if (placedLook(context, ref.watch, key, home: false) case final look?)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    Icon(look.icon, size: 16, color: mark(key) ?? colors.onSurfaceVariant),
                                    if (bar)
                                      Expanded(
                                        child: Text(
                                          look.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall?.copyWith(color: mark(key)),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 14, top: 14),
                        child: LayoutBuilder(
                          builder: (context, room) => _Cut(
                            children: [
                              for (final (key, titles) in drawn.take((room.maxHeight / _SmallRow.least).ceil()))
                                KeyedSubtree(
                                  key: ValueKey(key),
                                  child: _small(key, names[key]!, titles, (room.maxWidth / _SmallRow.step).ceil()),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A row of Home in small.
class _SmallRow extends StatelessWidget {
  const _SmallRow({required this.name, required this.titles, required this.marked});

  final String name;
  final List<ItemBaseModel> titles;

  /// Being moved.
  final bool marked;

  static const _height = 60.0, _width = 40.0, _gap = 6.0, _under = 12.0;

  /// From one poster to the next, and the least from one row to the next: its
  /// name comes on top of that.
  static const step = _width + _gap, least = _height + _under;

  bool same(_SmallRow other) => name == other.name && marked == other.marked && listEquals(titles, other.titles);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: _under),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 5,
        children: [
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: marked ? colors.primary : null,
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(
            height: _height,
            child: _Cut(
              axis: Axis.horizontal,
              children: [
                for (final title in titles)
                  Container(
                    width: _width,
                    margin: const EdgeInsetsDirectional.only(end: _gap),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: FladderImage(image: title.getPosters?.primary, fit: BoxFit.cover),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What does not fit is cut off, as at the edge of a screen.
class _Cut extends StatelessWidget {
  const _Cut({required this.children, this.axis = Axis.vertical});

  final List<Widget> children;
  final Axis axis;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: axis,
    physics: const NeverScrollableScrollPhysics(),
    child: Flex(
      direction: axis,
      crossAxisAlignment: axis == Axis.vertical ? CrossAxisAlignment.start : CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}
