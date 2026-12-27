import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/util/localization_helper.dart';

/// What a search looks for: everything at once - the titles in a grid, the
/// people, studios and Discover in rows under it - or one kind of thing on its
/// own, as the page's whole grid.
///
/// Picked on the search's filter bar for the one search: it holds while the
/// search is typed on, goes back to [all] when the search is cleared or the
/// page is left, and is never stored.
enum SearchKind {
  all,
  titles,
  people,
  studios,
  labels,
  discover;

  /// Whether the libraries' titles are asked for: with another kind picked
  /// the page asks the server for that kind alone.
  bool get showsTitles => this == all || this == titles;

  /// Whether the page's grid is this kind's own rather than the titles'.
  bool get ownGrid => !showsTitles;

  /// Whether there is something to show before anything is typed.
  bool get showsWithoutQuery => this == labels;

  String label(BuildContext context) => switch (this) {
    all => context.localized.searchForAll,
    titles => context.localized.searchForTitles,
    people => context.localized.searchPeople,
    studios => context.localized.studio(2),
    labels => context.localized.labelsTitle,
    discover => context.localized.discover,
  };

  IconData get icon => switch (this) {
    all => IconsaxPlusLinear.search_normal_1,
    titles => IconsaxPlusLinear.video_horizontal,
    people => IconsaxPlusLinear.people,
    studios => IconsaxPlusLinear.building,
    labels => IconsaxPlusLinear.tag,
    discover => IconsaxPlusLinear.discover,
  };
}

/// Where a search happens, as far as what it can look for goes: whether the
/// page has a People row (the Search tab, or a library with no kinds ticked),
/// a Studios row and the account's labels (the Search tab) and Discover
/// (Seerr set up).
typedef SearchKindScope = ({bool people, bool studios, bool labels, bool discover});

/// The kinds a search in [scope] can be for, [SearchKind.all] first: only
/// those whose row the page has.
List<SearchKind> searchKindsFor(SearchKindScope scope) => [
  SearchKind.all,
  SearchKind.titles,
  if (scope.people) SearchKind.people,
  if (scope.studios) SearchKind.studios,
  if (scope.labels) SearchKind.labels,
  if (scope.discover) SearchKind.discover,
];
