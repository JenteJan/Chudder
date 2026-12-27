import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/library_search/search_kind.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/library_index_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/search_relevance.dart';
import 'package:chudder/util/studio_navigation.dart';

/// The people and studios a search matches: things the server keeps out of
/// the libraries, so the grid of what the libraries hold never shows them.
typedef SearchExtras = ({List<Person> people, List<ItemBaseModel> studios});

const SearchExtras _none = (people: [], studios: []);

/// What a search asks for besides its titles: [query], and whether the
/// studios are asked for too (the Search tab's) or the people alone.
typedef SearchExtrasQuery = ({String query, bool studios});

/// What [SearchExtras] a search turns up. Empty for an empty search, and
/// either half empty when its request fails: the grid is the answer either
/// way.
///
/// Keyed by the page's own search, which follows the typing only once it
/// pauses (see [LibrarySearchNotifier.searchAsTyped]): one request per search,
/// not per letter, and an answer for a search typed past is dropped with its
/// provider.
final searchExtrasProvider = FutureProvider.autoDispose.family<SearchExtras, SearchExtrasQuery>((ref, search) async {
  final trimmed = search.query.trim();
  if (trimmed.isEmpty) return _none;
  final api = ref.read(jellyApiProvider);

  Future<List<Person>> people() async {
    try {
      return await _searchPeople(api, trimmed, limit: 20);
    } catch (_) {
      return const [];
    }
  }

  Future<List<ItemBaseModel>> studios() async {
    try {
      return (await _searchStudios(api, trimmed, limit: 20)).items;
    } catch (_) {
      return const [];
    }
  }

  if (!search.studios) return (people: await people(), studios: const <ItemBaseModel>[]);
  final (found, made) = await (people(), studios()).wait;
  return (people: found, studios: made);
});

/// The people the server credits whose name holds [term], likeliest first
/// (see [rankBySearch]): the server lists them by name.
Future<List<Person>> _searchPeople(JellyService api, String term, {required int limit}) async {
  final response = await api.personsGet(searchTerm: term, limit: limit);
  final found = (response.body ?? const <ItemBaseModel>[]).toList().rankedFor(term);
  return [for (final item in found) Person(id: item.id, name: item.name, image: item.images?.primary)];
}

/// A page of the studios whose name holds [term], from [startIndex], likeliest
/// first within it; [full] when the server had [limit] of them to give.
Future<({List<ItemBaseModel> items, bool full})> _searchStudios(
  JellyService api,
  String term, {
  required int limit,
  int? startIndex,
}) async {
  final response = await api.studiosGet(
    searchTerm: term,
    startIndex: startIndex,
    limit: limit,
    enableImages: false,
    enableUserData: false,
    enableTotalRecordCount: false,
  );
  final dtos = response.body?.items ?? const [];
  final items = [
    for (final dto in dtos)
      if (dto.id != null) Studio(id: dto.id!, name: dto.name ?? '').toItem(),
  ].rankedFor(term);
  return (items: items, full: dtos.length >= limit);
}

/// A search for one kind of thing on its own (see [SearchKind]): the kind
/// and the page's own search, which follows the typing once it pauses - one
/// request per search, as for the grid.
typedef SearchKindQuery = ({SearchKind kind, String query});

/// What a search for one kind turns up, as far as it has been paged.
class SearchKindResults {
  const SearchKindResults({
    this.people = const [],
    this.studios = const [],
    this.discover = const [],
    this.loaded = false,
    this.done = false,
  });

  final List<Person> people;
  final List<ItemBaseModel> studios;
  final List<SeerrDashboardPosterModel> discover;

  /// Whether the first answer is in.
  final bool loaded;

  /// Whether there is nothing more to page to.
  final bool done;

  int get length => people.length + studios.length + discover.length;
  bool get isEmpty => length == 0;
}

/// The page's grid for a search for people, studios or Discover. People come
/// in one request (the server pages them no further); studios and Discover a
/// page at a time as the grid is scrolled ([loadMore]). An answer for a
/// search typed past goes with its provider.
class SearchKindNotifier extends StateNotifier<SearchKindResults> {
  SearchKindNotifier(this.ref, this.search) : super(const SearchKindResults()) {
    _load();
  }

  final Ref ref;
  final SearchKindQuery search;

  /// The most people one request asks for: the server has no paging for them.
  static const int peopleLimit = 100;

  /// Studios per page.
  static const int studiosPage = 100;

  /// The most pages of Discover asked for in a row while they hold nothing
  /// the server has not got.
  static const int discoverPagesAtOnce = 5;

  bool _busy = false;
  int _discoverPage = 0;

  /// The next page, for a grid scrolled near its end.
  Future<void> loadMore() async {
    if (!state.loaded || state.done || _busy) return;
    await _load();
  }

  Future<void> _load() async {
    final term = search.query.trim();
    if (term.isEmpty || !search.kind.ownGrid) {
      state = const SearchKindResults(loaded: true, done: true);
      return;
    }
    _busy = true;
    try {
      final api = ref.read(jellyApiProvider);
      switch (search.kind) {
        case SearchKind.people:
          final people = await _searchPeople(api, term, limit: peopleLimit);
          if (mounted) state = SearchKindResults(people: people, loaded: true, done: true);
        case SearchKind.studios:
          final page = await _searchStudios(api, term, limit: studiosPage, startIndex: state.studios.length);
          if (!mounted) return;
          final seen = {for (final studio in state.studios) studio.id};
          state = SearchKindResults(
            studios: [...state.studios, ...page.items.where((studio) => seen.add(studio.id))],
            loaded: true,
            done: !page.full,
          );
        case SearchKind.discover:
          if (ref.read(userProvider)?.seerrCredentials?.isConfigured != true) {
            state = const SearchKindResults(loaded: true, done: true);
            return;
          }
          final seen = {for (final poster in state.discover) poster.id};
          final fresh = <SeerrDashboardPosterModel>[];
          var done = false;
          // Past the pages of nothing but what the server has already, which
          // is for Titles to show: an empty grid, or one no longer, has
          // nothing to scroll, and never asked for the page after them.
          for (var asked = 0; asked < discoverPagesAtOnce && fresh.isEmpty && !done; asked++) {
            final page = _discoverPage + 1;
            final found = await ref.read(seerrApiProvider).searchPosters(query: term, page: page);
            if (!mounted) return;
            _discoverPage = page;
            done = found.isEmpty;
            fresh.addAll(found.where((poster) => poster.jellyfinItemId == null && seen.add(poster.id)));
          }
          state = SearchKindResults(
            discover: [...state.discover, ...fresh],
            loaded: true,
            done: done,
          );
        // The labels are here already.
        case SearchKind.all || SearchKind.titles || SearchKind.labels:
          break;
      }
    } catch (_) {
      // What came so far stays: a search that half works is still an answer.
      if (mounted) {
        state = SearchKindResults(
          people: state.people,
          studios: state.studios,
          discover: state.discover,
          loaded: true,
          done: true,
        );
      }
    } finally {
      _busy = false;
    }
  }
}

final searchKindResultsProvider =
    StateNotifierProvider.autoDispose.family<SearchKindNotifier, SearchKindResults, SearchKindQuery>(
  (ref, search) => SearchKindNotifier(ref, search),
);

/// Titles close enough to [query] to be what was meant, for a search the
/// server's substring match found nothing for: either the library has not got
/// it, or it is spelled differently to how it is remembered. Only asked for
/// then - the index is only worth building for it.
final searchCloseMatchesProvider = FutureProvider.autoDispose.family<List<ItemBaseModel>, String>((ref, query) async {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return const [];
  try {
    final index = await ref.read(libraryIndexProvider.future);
    final ids = await index.closestTo(trimmed, limit: 12);
    if (ids.isEmpty) return const [];
    // The index holds names; the row needs the whole item.
    final response = await ref
        .read(jellyApiProvider)
        .itemsGet(ids: ids, recursive: true, fields: [ItemFields.primaryimageaspectratio]);
    final byId = {for (final item in response.body?.items ?? const <ItemBaseModel>[]) item.id: item};
    // In the order the scoring put them in: the server returns them however
    // it likes, and here that order is the whole answer.
    return ids.map((id) => byId[id]).nonNulls.toList();
  } catch (_) {
    return const [];
  }
});
