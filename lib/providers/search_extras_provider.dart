import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/library_index_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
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
      final response = await api.personsGet(searchTerm: trimmed, limit: 20);
      return [
        for (final item in response.body ?? const <ItemBaseModel>[])
          Person(id: item.id, name: item.name, image: item.images?.primary),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<List<ItemBaseModel>> studios() async {
    try {
      final response = await api.studiosGet(
        searchTerm: trimmed,
        limit: 20,
        enableImages: false,
        enableUserData: false,
        enableTotalRecordCount: false,
      );
      return [
        for (final dto in response.body?.items ?? const [])
          if (dto.id != null) Studio(id: dto.id!, name: dto.name ?? '').toItem(),
      ];
    } catch (_) {
      return const [];
    }
  }

  if (!search.studios) return (people: await people(), studios: const <ItemBaseModel>[]);
  final (found, made) = await (people(), studios()).wait;
  return (people: found, studios: made);
});

/// Titles close enough to [query] to be what was meant, for a search the
/// server's substring match found nothing for: either the library has not got
/// it, or it is spelled differently to how it is remembered. Only asked for
/// then - the index is only worth building for it.
final searchCloseMatchesProvider = FutureProvider.autoDispose.family<List<ItemBaseModel>, String>((ref, query) async {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return const [];
  try {
    final index = await ref.read(libraryIndexProvider.future);
    final ids = index.bestMatches(trimmed, limit: 12);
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
