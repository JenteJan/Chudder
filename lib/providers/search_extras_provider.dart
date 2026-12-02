import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/util/studio_navigation.dart';

/// The people and studios a search matches: things the server keeps out of
/// the libraries, so the grid of what the libraries hold never shows them.
typedef SearchExtras = ({List<Person> people, List<ItemBaseModel> studios});

const SearchExtras _none = (people: [], studios: []);

/// What [SearchExtras] a search turns up. Empty for an empty search, and
/// either half empty when its request fails: the grid above is the answer
/// either way.
final searchExtrasProvider = FutureProvider.autoDispose.family<SearchExtras, String>((ref, query) async {
  final trimmed = query.trim();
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

  final (found, made) = await (people(), studios()).wait;
  return (people: found, studios: made);
});
