import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/labels/label_rule.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/util/map_bool_helper.dart';

/// A library's filters as a label can keep them.
extension LabelRuleFilters on LibraryFilterModel {
  /// These filters over the libraries [shown], of all the [libraries] with
  /// films and shows. Asks nothing ([LabelRule.isEmpty]) when no filter is on.
  ///
  /// [byHand] are the labels that are filled by hand: only those can be asked
  /// about.
  LabelRule toLabelRule({
    required Iterable<String> shown,
    required List<ViewModel> libraries,
    Set<String> byHand = const {},
  }) {
    final ids = shown.toSet();
    final mine = libraries.where((library) => ids.contains(library.id)).toList();
    final films = types[FladderItemType.movie] == true, shows = types[FladderItemType.series] == true;

    // All the film libraries is films, wherever those come to be.
    bool only(CollectionType type) =>
        mine.isNotEmpty &&
        mine.every((library) => library.collectionType == type) &&
        libraries.where((library) => library.collectionType == type).length == mine.length;
    final onlyFilms = only(CollectionType.movies), onlyShows = only(CollectionType.tvshows);
    final series = films != shows ? shows : (onlyFilms ? false : (onlyShows ? true : null));

    final watched = itemFilters.included;
    return LabelRule()
        .withSeries(series)
        .withLibraries(
          mine.isEmpty || mine.length == libraries.length || onlyFilms || onlyShows
              ? const []
              : mine.map((library) => library.id),
        )
        .withGenres(genres.included)
        .withTags(tags.included)
        .withStudios(studios.included.map((studio) => studio.name))
        .withAges(officialRatings.included)
        .withYears(_runs(years.included))
        .withLabels(labels.included.where(byHand.contains))
        .withScore(minCommunityRating)
        .withCritics(minCriticRating)
        .withWatched(
          watched.contains(ItemFilter.isresumable)
              ? LabelRuleWatched.started
              : watched.contains(ItemFilter.isunplayed)
              ? LabelRuleWatched.unwatched
              : watched.contains(ItemFilter.isplayed)
              ? LabelRuleWatched.watched
              : null,
        )
        .withFavourite(favourites == true)
        .withText(searchQuery);
  }

  /// Years that follow each other as one span.
  static List<(int?, int?)> _runs(Iterable<int> years) {
    final runs = <(int, int)>[];
    for (final year in years.toList()..sort()) {
      if (runs.isNotEmpty && year <= runs.last.$2 + 1) {
        runs.last = (runs.last.$1, year);
      } else {
        runs.add((year, year));
      }
    }
    return runs;
  }

  /// Whether something narrows here that a label cannot keep.
  bool hasMoreThanLabelRule({Set<String> byHand = const {}}) =>
      hasLanguageFilters || !labels.included.every(byHand.contains) || nameStartsWith != null || favourites == false;

  /// The order a label takes over from these.
  LabelSort get labelSort => switch (sortingOption) {
    SortingOptions.communityRating => LabelSort.rating,
    SortingOptions.releaseDate => LabelSort.newest,
    SortingOptions.runTime => LabelSort.shortest,
    SortingOptions.dateAdded || SortingOptions.dateLastContentAdded => LabelSort.added,
    SortingOptions.random => LabelSort.daily,
    _ => LabelSort.name,
  };
}
