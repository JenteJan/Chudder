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
class ArrangePreview extends ConsumerWidget {
  const ArrangePreview({required this.bar, this.library, this.rows, this.entries, this.moving, super.key});

  /// Whether it is the bar that is arranged, which then has its names.
  final bool bar;

  /// The library whose page is arranged, rather than Home.
  final LibraryKey? library;

  /// The rows and entries shown; as they are kept, for those not arranged.
  final List<String>? rows;
  final List<String>? entries;
  final String? moving;

  /// Enough to run off the edge, as a row on Home does.
  static const _most = 14;

  List<ItemBaseModel> _titles(WidgetRef ref, String key) {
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

  List<ItemBaseModel> _titlesIn(WidgetRef ref, LibraryKey library, LibraryScreenModel rows, String key) {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    List<String> keys(List<Placed> places) => [
      for (final place in places)
        if (place.shown) place.key,
    ];
    final rows = this.rows ?? keys(ref.watch(homeArrangementProvider(ref.watch(televisionProvider))));
    final entries = this.entries ?? keys(ref.watch(barArrangementProvider(barKindOf(context))));
    List<ItemBaseModel> Function(String key) titlesOf = (key) => _titles(ref, key);
    if (library case final library?) {
      ref.watch(libraryScreenProvider);
      final known = ref.read(libraryScreenProvider.notifier).peek(library.id);
      titlesOf = (key) => _titlesIn(ref, library, known, key);
    }
    final drawn = [
      for (final key in rows)
        if (titlesOf(key) case final titles when titles.isNotEmpty) (key, titles),
    ];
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
                        child: _Cut(
                          children: [
                            for (final (key, titles) in drawn)
                              Padding(
                                key: ValueKey(key),
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 5,
                                  children: [
                                    Text(
                                      placedLook(context, ref.watch, key)?.name ?? '',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        color: mark(key),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    SizedBox(
                                      height: 60,
                                      child: _Cut(
                                        axis: Axis.horizontal,
                                        children: [
                                          for (final title in titles.take(_most))
                                            Container(
                                              width: 40,
                                              margin: const EdgeInsetsDirectional.only(end: 6),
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
                              ),
                          ],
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
