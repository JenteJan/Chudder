// Library filters saved under a name follow the account: saved, changed and
// removed on one device, they are on the others. Those saved before they
// travelled, kept with the login, are taken over once.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/providers/library_filters_provider.dart';
import 'package:chudder/providers/saved_library_filters_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/saved_library_filter.dart';
import 'package:chudder/util/settings_sync/sync_model.dart';

import 'dpad/dpad_fakes.dart';

LibraryFiltersModel _filter(String id, String name, {List<String> ids = const ['films']}) => LibraryFiltersModel(
  id: id,
  name: name,
  isFavourite: false,
  ids: ids,
  filter: LibraryFilterModel(
    genres: const {'Horror': true, 'Comedy': false},
    studios: {
      Studio(id: 's', name: 'Studio'): true,
      Studio(id: 't', name: 'Other'): false,
    },
    years: const {1999: true, 2000: false},
  ),
);

class _OldUser extends AdminUser {
  @override
  AccountModel? build() => super.build()!.copyWith(libraryFilters: [_filter('1', 'Old one'), _filter('2', 'Older')]);
}

Future<ProviderContainer> _container(User Function() user, {Map<String, Object> stored = const {}}) async {
  SharedPreferences.setMockInitialValues(stored);
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
      userProvider.overrideWith(user),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('the page of a filter opened from the side bar knows which one it is', () {
    final filters = [_filter('a', 'First'), _filter('b', 'Dutch')];
    // As the route is made: the libraries and the filter's own key.
    expect(filters.openedBy(['films', filters.last.navKey.toString()])?.name, 'Dutch');
    expect(filters.openedBy(['films']), isNull);
  });

  test('saved, changed and removed, per library', () async {
    final container = await _container(AdminUser.new);
    final films = libraryFiltersProvider(['films']);
    container.listen(films, (_, _) {});
    container.read(films.notifier).saveFilter(_filter('b', 'Scary'));
    container.read(films.notifier).saveFilter(_filter('a', 'First'));
    container.read(films.notifier).saveFilter(_filter('c', 'Shows', ids: ['shows']));
    expect(container.read(films).map((filter) => filter.name), ['First', 'Scary']);

    container.read(films.notifier).saveFilter(container.read(films).first.copyWith(name: 'Renamed'));
    expect(container.read(films).map((filter) => filter.name), ['Renamed', 'Scary'], reason: 'it keeps its place');

    container.read(films.notifier).removeFilter(container.read(films).last);
    expect(container.read(films).map((filter) => filter.name), ['Renamed']);
    expect(container.read(userLibraryFilters).map((filter) => filter.name), ['Renamed', 'Shows']);

    container.read(films.notifier).deleteAllFilters();
    expect(container.read(userLibraryFilters), isEmpty);
    expect(container.read(savedLibraryFiltersProvider), hasLength(3), reason: 'removed is kept, to travel');
  });

  test('only what is on is kept, and it reads back as the same filter', () {
    final saved = SavedLibraryFilter.saved(_filter('a', 'Scary'), userId: 'u', at: DateTime.utc(2026));
    final map = saved.toMap();
    final filter = (map['filter'] as Map)['filter'] as Map;
    expect(filter['genres'], {'Horror': true});
    expect(filter['years'], {'1999': true});
    final back = SavedLibraryFilter.fromMap(jsonDecode(jsonEncode(map)))!;
    expect(back.filter!.filter, _filter('a', 'Scary').filter);
    expect(canonicalJson(back.toMap()), canonicalJson(map), reason: 'or every sync would find a difference');
  });

  test('loaded, a saved filter turns the options off that it does not have', () {
    const now = LibraryFilterModel(
      genres: {'Horror': false, 'Comedy': true},
      tags: {'cult': true},
      years: {2000: true},
    );
    final loaded = now.allOff.loadModel(_filter('a', 'Scary').filter.onlyIncluded);
    expect(loaded.genres, {'Horror': true, 'Comedy': false});
    expect(loaded.tags, {'cult': false});
    expect(loaded.years, {2000: false, 1999: true});
  });

  test('the filters kept with the login are taken over, and one removed elsewhere is not brought back', () async {
    final container = await _container(
      _OldUser.new,
      stored: {
        savedLibraryFiltersKey: jsonEncode([
          {'userId': 'user', 'id': '2', 'savedAt': '2026-01-01T00:00:00.000Z', 'filter': null},
        ]),
      },
    );
    expect(container.read(userProvider)!.id, 'user');
    expect(container.read(userLibraryFilters).map((filter) => filter.name), ['Old one']);
    final stored = jsonDecode(container.read(sharedPreferencesProvider).getString(savedLibraryFiltersKey)!) as List;
    expect(stored.map((entry) => entry['id']), unorderedEquals(['1', '2']), reason: 'stored, for the sync to send');
  });

  test('between two devices the latest wins, and removed stays removed', () {
    Map<String, Object?> entry(String name, int day, {bool removed = false}) =>
        (removed
                ? SavedLibraryFilter(userId: 'u', id: 'a', at: DateTime.utc(2026, 1, day))
                : SavedLibraryFilter.saved(_filter('a', name), userId: 'u', at: DateTime.utc(2026, 1, day)))
            .toMap();
    SyncMemories memories(Map<String, Object?> entry) => SyncMemories(
      lists: {
        MemoryList.savedFilters: [entry],
      },
    );
    String? name(SyncMemories memories) =>
        ((memories.list(MemoryList.savedFilters).single['filter'] as Map?)?['name']) as String?;

    final renamed = SyncMemories.merge(memories(entry('Old', 1)), memories(entry('New', 2)));
    expect(name(renamed), 'New');
    final gone = SyncMemories.merge(memories(entry('', 3, removed: true)), renamed);
    expect(name(gone), isNull);
    // As the account keeps it, and as an older version's record without any.
    expect(SyncMemories.fromJson(jsonDecode(jsonEncode(gone.toJson()))).sameAs(gone), isTrue);
    expect(SyncMemories.fromJson(const {'hidden': []}).list(MemoryList.savedFilters), isEmpty);
  });
}
