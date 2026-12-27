import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/providers/search_extras_provider.dart';
import 'package:chudder/screens/library_search/widgets/search_labels.dart';
import 'package:chudder/screens/seerr/widgets/seerr_poster_card.dart';
import 'package:chudder/screens/shared/media/components/wide_card_art.dart';
import 'package:chudder/screens/shared/media/people_row.dart';
import 'package:chudder/screens/shared/media/poster_grid.dart';
import 'package:chudder/screens/shared/media/poster_widget.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/grid_focus_traveler.dart';

/// The page's results for a search for one kind of thing (see [SearchKind]):
/// a grid of faces for people, of named tiles for studios, of Discover's
/// posters for Discover - in place of the grid of titles, which is not asked
/// for then. A sliver.
///
/// The cards are as wide as a poster in the grid of titles, and a remote
/// walks them as it does that grid ([GridFocusTraveler]). The answer on
/// screen stays until the next search's is in, as the titles' does.
class SliverSearchKindGrid extends ConsumerStatefulWidget {
  const SliverSearchKindGrid({required this.search, super.key});

  final SearchKindQuery search;

  @override
  ConsumerState<SliverSearchKindGrid> createState() => _SliverSearchKindGridState();
}

class _SliverSearchKindGridState extends ConsumerState<SliverSearchKindGrid> {
  SearchKindResults? _held;
  SearchKind? _heldKind;

  @override
  Widget build(BuildContext context) {
    if (widget.search.kind == SearchKind.labels) return SliverSearchLabels(query: widget.search.query);
    final now = ref.watch(searchKindResultsProvider(widget.search));
    // Another kind's answer is no stand-in for this one.
    if (_heldKind != widget.search.kind) _held = null;
    if (now.loaded) {
      _held = now;
      _heldKind = widget.search.kind;
    }
    final results = _held;
    if (results == null) return const SliverToBoxAdapter(child: SizedBox.shrink());
    if (results.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 24),
          child: noResultsState(context, query: widget.search.query),
        ),
      );
    }

    // The cell's own context brings the card a remote lands on into view:
    // the traversal only moves the selection.
    Widget cell(Widget Function(BuildContext cell) child) => Builder(
      builder: (cell) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (focused) {
          if (focused) cell.ensureVisible();
        },
        child: child(cell),
      ),
    );

    return switch (widget.search.kind) {
      SearchKind.people => GridFocusTraveler(
        key: const Key('search-kind-people'),
        itemCount: results.people.length,
        itemKey: (index) => ValueKey(results.people[index].id),
        gridDelegate: PosterGridDelegate(
          cellWidth: gridPosterCardWidth(context, ref),
          artRatio: 1,
          textBlockHeight: posterTextBlockHeight(context),
        ),
        itemBuilder: (context, selectedIndex, index) {
          final person = results.people[index];
          return cell(
            (cell) =>
                PersonCard(key: Key(person.id), person: person, aspectRatio: 1, onTap: () => openPerson(cell, person)),
          );
        },
      ),
      SearchKind.studios => GridFocusTraveler(
        key: const Key('search-kind-studios'),
        itemCount: results.studios.length,
        itemKey: (index) => ValueKey(results.studios[index].id),
        gridDelegate: PosterGridDelegate(
          cellWidth: gridPosterCardWidth(context, ref, shape: kWideCardArtRatio),
          artRatio: kWideCardArtRatio,
        ),
        itemBuilder: (context, selectedIndex, index) {
          final studio = results.studios[index];
          return cell((cell) => _StudioTile(key: Key(studio.id), studio: studio));
        },
      ),
      SearchKind.discover => GridFocusTraveler(
        key: const Key('search-kind-discover'),
        itemCount: results.discover.length,
        itemKey: (index) => ValueKey(results.discover[index].id),
        gridDelegate: PosterGridDelegate(
          cellWidth: gridPosterCardWidth(context, ref),
          artRatio: FladderItemType.movie.posterArtRatio,
          textBlockHeight: posterTextBlockHeight(context),
        ),
        itemBuilder: (context, selectedIndex, index) {
          final poster = results.discover[index];
          return Builder(
            builder: (cell) => SeerrPosterCard(
              key: Key(poster.id),
              poster: poster,
              artRatio: FladderItemType.movie.aspectRatio,
              onFocusChanged: (focused) {
                if (focused) cell.ensureVisible();
              },
            ),
          );
        },
      ),
      SearchKind.all || SearchKind.titles || SearchKind.labels => const SliverToBoxAdapter(child: SizedBox.shrink()),
    };
  }
}

/// A studio, by name: one seldom has a picture, and asking the server's
/// metadata providers for every one in a grid would be a request a tile.
/// Opens the studio's page.
class _StudioTile extends StatelessWidget {
  const _StudioTile({required this.studio, super.key});

  final ItemBaseModel studio;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(12);
    return FocusButton(
      ringOnHover: true,
      borderRadius: radius,
      onTap: () => studio.navigateTo(context),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: scheme.surfaceContainerHigh,
          child: Stack(
            children: [
              PositionedDirectional(
                end: 10,
                bottom: 10,
                child: Icon(IconsaxPlusLinear.building, size: 20, color: scheme.onSurface.withValues(alpha: 0.35)),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    studio.name,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
