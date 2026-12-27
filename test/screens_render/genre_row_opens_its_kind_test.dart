// The title of a genre row opens a grid of what the row holds: the films'
// row films, the shows' row shows, and neither every episode in the genre.
// On Home and on the Library tab alike.

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';

import 'harness/screen_app.dart';

/// The genre rows built so far, by their keys' [prefix].
Iterable<PosterRow> _rows(ScreenRender r, String prefix) => r.tester
    .widgetList<PosterRow>(find.byType(PosterRow, skipOffstage: false))
    .where((row) => switch (row.key) {
          ValueKey<String>(:final value) => value.startsWith(prefix),
          _ => false,
        });

Future<void> _check(ScreenRender r, String prefix, Set<FladderItemType> expected) async {
  final seen = <FladderItemType>{};
  for (var step = 0; step < 30 && !seen.containsAll(expected); step++) {
    for (final row in _rows(r, prefix).toList()) {
      final kinds = row.posters.map((poster) => poster.type).toSet();
      if (!seen.addNew(kinds)) continue;
      row.onLabelClick!();
      await r.settle();
      final args = r.router.topMatch.args as LibrarySearchRouteArgs;
      expect(args.genres?.keys, [row.label]);
      expect(
        {for (final entry in (args.types ?? const {}).entries) if (entry.value) entry.key},
        kinds,
        reason: '${row.label} opens what it holds',
      );
      await r.router.maybePopTop();
      await r.settle();
    }
    await r.scroll(400);
  }
  expect(seen, expected, reason: 'a row of each was tried');
}

extension on Set<FladderItemType> {
  /// Adds [kinds], and says whether any of them was new.
  bool addNew(Set<FladderItemType> kinds) {
    final before = length;
    addAll(kinds);
    return length > before;
  }
}

void main() {
  test('an episode or a season in a row stands for its show', () {
    ItemBaseModel item(FladderItemType type) => _Item(type);
    final row = RecommendedModel(
      name: const Other('Comedy'),
      posters: [item(FladderItemType.episode), item(FladderItemType.season), item(FladderItemType.movie)],
    );
    expect(row.kinds, {FladderItemType.series: true, FladderItemType.movie: true});
  });

  renderScreen('home_genre_row_kind', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/dashboard');
    await _check(r, 'row-genre-', {FladderItemType.movie, FladderItemType.series});
  });

  renderScreen('library_genre_row_kind', sizes: const [ScreenSize.desktop], (r) async {
    await r.open('/libraries');
    await _check(r, 'lib-genre-', {FladderItemType.movie});
  });
}

class _Item extends Fake implements ItemBaseModel {
  _Item(this.type);
  @override
  final FladderItemType type;
}
