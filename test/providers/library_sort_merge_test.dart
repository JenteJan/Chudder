// Library sorting: the order the page shows is the order the server would
// give, for every sort option, both ways round - one library paged, several
// merged page by page, and the client's own comparison against the server's.
//
// The server's orders are recorded from a real Jellyfin 12 library
// (fixtures/library_sort_orders.json); the notifier runs against a fake
// JellyService that pages through them the way the server does.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/library_search/library_sort.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/models/views_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/util/sorted_pages_merge.dart';

/// The recorded library: every item, and the server's order of them by key
/// `scope|option|order`, scope one of Movies, Shows, Collections or All.
class _Recorded {
  _Recorded(Map<String, dynamic> json)
    : items = {
        for (final raw in (json['items'] as List).cast<Map<String, dynamic>>())
          raw['Id'] as String: ItemBaseModel.fromBaseDto(BaseItemDto.fromJson(raw), null),
      },
      orders = (json['orders'] as Map<String, dynamic>).map((key, ids) => MapEntry(key, (ids as List).cast<String>()));

  final Map<String, ItemBaseModel> items;
  final Map<String, List<String>> orders;

  static _Recorded load() =>
      _Recorded(jsonDecode(File('test/providers/fixtures/library_sort_orders.json').readAsStringSync()));

  static String key(String scope, SortingOptions option, SortingOrder order) =>
      '$scope|${option.name}|${order == SortingOrder.ascending ? 'Ascending' : 'Descending'}';

  List<ItemBaseModel> order(String scope, SortingOptions option, SortingOrder order) =>
      orders[key(scope, option, order)]!.map((id) => items[id]!).toList();
}

const _libraries = ['Movies', 'Shows', 'Collections'];

/// A server holding [libraries], each answering in the order [orderOf] gives
/// for the sort asked for, paged by startIndex and limit.
class _FakeJellyService implements JellyService {
  _FakeJellyService(this.orderOf);

  final List<ItemBaseModel> Function(String library, SortingOptions option, SortingOrder order) orderOf;
  final pages = <(String, int, int)>[];

  Response<T> _ok<T>(T body) => Response<T>(http.Response('', 200), body);

  static SortingOptions _option(List<ItemSortBy> sortBy) =>
      SortingOptions.values.firstWhere((option) => _sameList(option.toSortBy, sortBy));

  static bool _sameList(List<ItemSortBy> a, List<ItemSortBy> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((same) => same);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString().replaceAll('Symbol("', '').replaceAll('")', '');
    final args = invocation.namedArguments;
    switch (name) {
      case 'itemsGet':
        final library = args[#parentId] as String;
        final order = (args[#sortOrder] as List<SortOrder>).single == SortOrder.ascending
            ? SortingOrder.ascending
            : SortingOrder.descending;
        final all = orderOf(library, _option(args[#sortBy] as List<ItemSortBy>), order);
        final from = args[#startIndex] as int? ?? 0;
        final limit = args[#limit] as int? ?? all.length;
        pages.add((library, from, limit));
        return Future<Response<ServerQueryResult>>.value(
          _ok(ServerQueryResult(items: all.skip(from).take(limit).toList(), totalRecordCount: all.length)),
        );
      case 'itemsFilters2Get':
        return Future.value(_ok(const QueryFilters()));
      case 'studiosGet':
      case 'genresGet':
      case 'yearsGet':
        return Future.value(_ok(const BaseItemDtoQueryResult(items: [])));
    }
    return super.noSuchMethod(invocation);
  }
}

class _FakeJellyApi extends JellyApi {
  _FakeJellyApi(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _NoUserDataUpdates extends StateNotifier<UserDataUpdate?> implements UserDataUpdatesNotifier {
  _NoUserDataUpdates() : super(null);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Settings with nothing behind them, at the page size a test asks for.
class _Settings extends StateNotifier<ClientSettingsModel> implements ClientSettingsNotifier {
  _Settings(int pageSize) : super(ClientSettingsModel.defaultModel().copyWith(libraryPageSize: pageSize));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _KnownViews extends ViewsNotifier {
  _KnownViews(super.ref, List<ViewModel> views) {
    state = ViewsModel(views: views);
  }
}

ViewModel _view(String id) => ViewModel(
  name: id,
  id: id,
  serverId: 'server',
  dateCreated: DateTime(2020),
  canDelete: false,
  canDownload: false,
  parentId: '',
  collectionType: switch (id) {
    'Shows' => CollectionType.tvshows,
    'Collections' => CollectionType.boxsets,
    _ => CollectionType.movies,
  },
  playAccess: PlayAccess.full,
  recentlyAdded: const [],
  imageData: null,
  childCount: 0,
  path: null,
);

/// Opens [libraries] sorted by [option] and [order] at [pageSize], scrolls to
/// the end, and returns what the page shows.
Future<({List<ItemBaseModel> posters, LibrarySearchNotifier notifier, LibrarySearchModel Function() read})> _browse(
  _FakeJellyService api, {
  required List<String> libraries,
  required SortingOptions option,
  required SortingOrder order,
  required int pageSize,
}) async {
  final container = ProviderContainer(
    overrides: [
      jellyApiProvider.overrideWith(() => _FakeJellyApi(api)),
      offlineStateProvider.overrideWithValue(false),
      userDataUpdatesProvider.overrideWith((ref) => _NoUserDataUpdates()),
      viewsProvider.overrideWith((ref) => _KnownViews(ref, _libraries.map(_view).toList())),
      clientSettingsProvider.overrideWith((ref) => _Settings(pageSize)),
    ],
  );
  addTearDown(container.dispose);
  final key = Key(libraries.join(','));
  final provider = librarySearchProvider(key);
  container.listen<LibrarySearchModel>(provider, (_, _) {});
  final notifier = container.read(provider.notifier);
  await notifier.initRefresh(
    parentIds: libraries,
    filters: LibraryFilterModel(
      types: const {FladderItemType.boxset: true, FladderItemType.movie: true, FladderItemType.series: true},
      sortingOption: option,
      sortOrder: order,
      recursive: true,
    ),
  );
  for (var guard = 0; !container.read(provider).allDoneFetching; guard++) {
    expect(guard, lessThan(500), reason: 'paging never ended');
    await notifier.loadMore();
  }
  return (posters: container.read(provider).posters, notifier: notifier, read: () => container.read(provider));
}

List<String> _names(List<ItemBaseModel> items) => items.map((item) => item.name).toList();

/// Every option the server sorts by - Random has no order to keep.
final _sorted = SortingOptions.values.where((option) => option != SortingOptions.random).toList();

void main() {
  final recorded = _Recorded.load();

  group('the comparison matches the server', () {
    for (final option in _sorted) {
      for (final order in SortingOrder.values) {
        test('${option.name} ${order.name}', () {
          for (final scope in [..._libraries, 'All']) {
            final server = recorded.order(scope, option, order);
            final sorter = LibrarySorter(option, order);
            final mine = [...server.reversed]..sort(sorter.compare);
            expect(_names(mine), _names(server), reason: scope);
          }
        });
      }
    }
  });

  group('one library is shown in the server\'s order, page after page', () {
    for (final option in _sorted) {
      for (final order in SortingOrder.values) {
        test('${option.name} ${order.name}', () async {
          final api = _FakeJellyService((library, option, order) => recorded.order(library, option, order));
          final result = await _browse(api, libraries: ['Movies'], option: option, order: order, pageSize: 7);
          expect(_names(result.posters), _names(recorded.order('Movies', option, order)));
          expect(api.pages.length, greaterThan(3), reason: 'paged, not one load');
        });
      }
    }
  });

  group('several libraries merge into the order the server gives them as one', () {
    for (final option in _sorted) {
      for (final order in SortingOrder.values) {
        for (final pageSize in [3, 7, 100, 0]) {
          test('${option.name} ${order.name}, pages of $pageSize', () async {
            final api = _FakeJellyService((library, option, order) => recorded.order(library, option, order));
            final result = await _browse(api, libraries: _libraries, option: option, order: order, pageSize: pageSize);
            expect(_names(result.posters), _names(recorded.order('All', option, order)));
          });
        }
      }
    }
  });

  // The QA case: a Movies and a Shows library opened together, films and
  // series sorted as one list by release date and by name. The server's
  // order of the two is its order of everything with the collections left
  // out: a sort keeps its order on any part of what it sorted.
  group('Movies and Shows together interleave films and series as the server would', () {
    for (final option in [SortingOptions.releaseDate, SortingOptions.sortName]) {
      for (final order in SortingOrder.values) {
        test('${option.name} ${order.name}', () async {
          final api = _FakeJellyService((library, option, order) => recorded.order(library, option, order));
          final result = await _browse(
            api,
            libraries: ['Movies', 'Shows'],
            option: option,
            order: order,
            pageSize: 5,
          );
          final inBoth = {
            for (final library in ['Movies', 'Shows']) ...recorded.order(library, option, order).map((item) => item.id),
          };
          final server = recorded.order('All', option, order).where((item) => inBoth.contains(item.id)).toList();
          expect(_names(result.posters), _names(server));

          // Really one list: the series are among the films, not after them.
          final kinds = result.posters.map((item) => item.type).toList();
          expect(kinds.toSet(), containsAll([FladderItemType.movie, FladderItemType.series]));
          final firstSeries = kinds.indexOf(FladderItemType.series);
          final lastMovie = kinds.lastIndexOf(FladderItemType.movie);
          expect(firstSeries, lessThan(lastMovie), reason: 'films and series interleave');
        });
      }
    }
  });

  test('a new sort replaces the list rather than adding to it', () async {
    final api = _FakeJellyService((library, option, order) => recorded.order(library, option, order));
    final first = await _browse(
      api,
      libraries: _libraries,
      option: SortingOptions.sortName,
      order: SortingOrder.ascending,
      pageSize: 7,
    );
    first.notifier.setSortBy(SortingOptions.releaseDate);
    first.notifier.setSortOrder(SortingOrder.descending);
    await first.notifier.initRefresh(parentIds: _libraries);
    while (!first.read().allDoneFetching) {
      await first.notifier.loadMore();
    }
    expect(
      _names(first.read().posters),
      _names(recorded.order('All', SortingOptions.releaseDate, SortingOrder.descending)),
    );
  });

  // The recorded library has every year and few ties. Made-up ones with
  // gaps, ties and items without a value, in two to five libraries of
  // uneven size, each sorted the server's way and paged at random sizes.
  group('merged pages equal one sort of everything, for made-up libraries', () {
    for (final option in _sorted) {
      for (final order in SortingOrder.values) {
        test('${option.name} ${order.name}', () async {
          final random = Random(option.index * 2 + order.index);
          for (var round = 0; round < 6; round++) {
            final sorter = LibrarySorter(option, order);
            final count = 2 + random.nextInt(4);
            final libraries = {
              for (var l = 0; l < count; l++)
                'L$l': List.generate(random.nextInt(60), (i) => _madeUp(random, 'L$l-$i'))..sort(sorter.compare),
            };
            final everything = libraries.values.expand((items) => items).toList()..sort(sorter.compare);

            final api = _FakeJellyService((library, _, _) => libraries[library]!);
            final views = libraries.keys.toList();
            final pageSize = 1 + random.nextInt(30);
            final result = await _browseMadeUp(api, views, option, order, pageSize);
            expect(
              result.map((item) => item.id),
              everything.map((item) => item.id),
              reason: 'round $round, pages of $pageSize',
            );
          }
        });
      }
    }
  });

  group('SortedPagesMerge', () {
    test('holds back what a source still paging could go ahead of', () {
      final merge = SortedPagesMerge<String, int>(['a', 'b'], (a, b) => a.compareTo(b));
      merge.add('a', [1, 4, 9], last: false);
      expect(merge.take(), isEmpty, reason: 'b has sent nothing yet');
      merge.add('b', [2, 3], last: false);
      expect(merge.take(), [1, 2, 3], reason: 'b ran dry: 4 waits for its next page');
      expect(merge.hungry, ['b']);
      merge.add('b', [5], last: true);
      expect(merge.take(), [4, 5, 9], reason: 'b is done, so a goes on until it runs dry');
      expect(merge.hungry, ['a']);
      merge.add('a', [10], last: true);
      expect(merge.take(), [10]);
      expect(merge.isDone, isTrue);
    });

    test('an item two sources hold comes out once', () {
      final merge = SortedPagesMerge<int, int>([0, 1], (a, b) => a.compareTo(b), distinct: true);
      merge.add(0, [1, 3, 5], last: true);
      merge.add(1, [3, 4], last: true);
      expect(merge.take(), [1, 3, 4, 5]);
    });

    test('takes no more than asked', () {
      final merge = SortedPagesMerge<int, int>([0, 1], (a, b) => a.compareTo(b));
      merge.add(0, [1, 3, 5], last: true);
      merge.add(1, [2, 4, 6], last: true);
      expect(merge.take(4), [1, 2, 3, 4]);
      expect(merge.take(), [5, 6]);
    });
  });
}

Future<List<ItemBaseModel>> _browseMadeUp(
  _FakeJellyService api,
  List<String> libraries,
  SortingOptions option,
  SortingOrder order,
  int pageSize,
) async {
  final container = ProviderContainer(
    overrides: [
      jellyApiProvider.overrideWith(() => _FakeJellyApi(api)),
      offlineStateProvider.overrideWithValue(false),
      userDataUpdatesProvider.overrideWith((ref) => _NoUserDataUpdates()),
      viewsProvider.overrideWith((ref) => _KnownViews(ref, libraries.map(_view).toList())),
      clientSettingsProvider.overrideWith((ref) => _Settings(pageSize)),
    ],
  );
  try {
    final provider = librarySearchProvider(Key(libraries.join(',')));
    container.listen<LibrarySearchModel>(provider, (_, _) {});
    final notifier = container.read(provider.notifier);
    await notifier.initRefresh(
      parentIds: libraries,
      filters: LibraryFilterModel(
        types: const {FladderItemType.movie: true},
        sortingOption: option,
        sortOrder: order,
        recursive: true,
      ),
    );
    for (var guard = 0; !container.read(provider).allDoneFetching; guard++) {
      if (guard > 1000) fail('paging never ended');
      await notifier.loadMore();
    }
    return container.read(provider).posters;
  } finally {
    container.dispose();
  }
}

ItemBaseModel _madeUp(Random random, String id) {
  T? maybe<T>(T Function() value) => random.nextInt(4) == 0 ? null : value();
  DateTime date() => DateTime.utc(2000 + random.nextInt(5), 1 + random.nextInt(3), 1 + random.nextInt(3));
  final year = maybe(() => 1990 + random.nextInt(6));
  final played = random.nextBool();
  return ItemBaseModel(
    // Few names, so the sort name often decides; the id keeps them apart.
    name: 'Title ${random.nextInt(8)} $id',
    id: id,
    overview: OverviewModel(
      productionYear: year,
      premiereDate: year == null ? null : maybe(() => DateTime.utc(year, 1 + random.nextInt(2))),
      communityRating: maybe(() => random.nextInt(4) / 2),
      parentalRating: maybe(() => ['NL-6', 'NL-12', 'PG', 'NR', 'TV-14'][random.nextInt(5)]),
      dateAdded: maybe(date),
      dateLastContentAdded: maybe(date),
      runTime: maybe(() => Duration(minutes: 80 + random.nextInt(4))),
      sortName: 'title ${random.nextInt(8)}',
    ),
    parentId: null,
    playlistId: null,
    images: null,
    childCount: null,
    primaryRatio: null,
    userData: UserData(
      isFavourite: random.nextInt(3) == 0,
      played: played,
      playCount: played ? random.nextInt(3) : 0,
      lastPlayed: played ? maybe(date) : null,
    ),
    canDownload: null,
    canDelete: null,
    jellyType: null,
  );
}
