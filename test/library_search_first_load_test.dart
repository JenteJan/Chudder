// The library page's first load: one first page, not two, and no round trips
// ahead of it for things the page already knows or does not need yet.
//
// The notifier against a fake JellyService that records every call, with the
// screen's refresh listener stood in by the same `shouldRefresh` check.

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:chopper/chopper.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/collection_types.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_search/library_search_model.dart';
import 'package:chudder/models/library_search/library_search_options.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/models/views_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/widgets/shared/empty_state.dart';

class _Call {
  _Call(this.name, this.args);
  final String name;
  final Map<Symbol, dynamic> args;
  bool get countsTotal => args[#enableTotalRecordCount] == true;
}

class _FakeJellyService implements JellyService {
  _FakeJellyService(this.serverViews);

  final List<BaseItemDto> serverViews;
  final calls = <_Call>[];

  /// Held open until completed, for the filter lists.
  final filterLists = Completer<void>();

  /// Held open until completed, for the server's list of libraries.
  final libraries = Completer<void>();

  /// Pages of items fail, the way a dropped connection does.
  bool failPages = false;

  /// The genres the filter lists hold.
  List<String> genres = const [];

  /// What each library holds, in the server's order; empty pages otherwise.
  final Map<String, List<ItemBaseModel>> contents = {};

  int called(String name) => calls.where((call) => call.name == name).length;

  Response<T> _ok<T>(T body) => Response<T>(http.Response('', 200), body);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString().replaceAll('Symbol("', '').replaceAll('")', '');
    calls.add(_Call(name, invocation.namedArguments));
    switch (name) {
      case 'usersUserIdViewsGet':
        return libraries.future
            .then((_) => _ok(BaseItemDtoQueryResult(items: serverViews, totalRecordCount: serverViews.length)));
      case 'itemsGet':
        if (failPages) return Future<Response<ServerQueryResult>>.error(Exception('connection lost'));
        final ids = invocation.namedArguments[#ids] as List<String>?;
        if (ids != null) {
          final byId = {for (final item in contents.values.expand((items) => items)) item.id: item};
          return Future<Response<ServerQueryResult>>.value(
              _ok(ServerQueryResult(items: ids.map((id) => byId[id]).nonNulls.toList())));
        }
        final all = contents[invocation.namedArguments[#parentId]] ?? const <ItemBaseModel>[];
        final from = invocation.namedArguments[#startIndex] as int? ?? 0;
        final limit = invocation.namedArguments[#limit] as int? ?? all.length;
        return Future<Response<ServerQueryResult>>.value(_ok(ServerQueryResult(
          items: all.skip(from).take(limit).toList(),
          totalRecordCount: all.length,
        )));
      case 'playlistsPlaylistIdItemsGet':
        final all = contents[invocation.namedArguments[#playlistId]] ?? const <ItemBaseModel>[];
        final from = invocation.namedArguments[#startIndex] as int? ?? 0;
        final limit = invocation.namedArguments[#limit] as int? ?? all.length;
        return Future<Response<ServerQueryResult>>.value(_ok(ServerQueryResult(
          items: all.skip(from).take(limit).toList(),
          totalRecordCount: all.length,
        )));
      case 'collectionsCollectionIdItemsDelete':
      case 'playlistsPlaylistIdItemsDelete':
        return Future<Response<dynamic>>.value(Response<dynamic>(http.Response('', 204), null));
      case 'itemSummariesGet':
        final all = contents[invocation.namedArguments[#parentId]] ?? const <ItemBaseModel>[];
        return Future<List<ItemSummary>>.value(all.map(ItemSummary.fromModel).toList());
      case 'itemsFilters2Get':
        return filterLists.future.then((_) => _ok(const QueryFilters()));
      case 'genresGet':
        return filterLists.future.then(
            (_) => _ok(BaseItemDtoQueryResult(items: [for (final genre in genres) BaseItemDto(id: genre, name: genre)])));
      case 'studiosGet':
      case 'yearsGet':
        return filterLists.future.then((_) => _ok(const BaseItemDtoQueryResult(items: [])));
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

/// Library changes sent by the test, not the server.
class _Changes extends StateNotifier<LibraryChange?> implements LibraryChangesNotifier {
  _Changes() : super(null);
  void send(LibraryChange change) => state = change;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _KnownViews extends ViewsNotifier {
  _KnownViews(super.ref, List<ViewModel> views) {
    state = ViewsModel(views: views);
  }
}

ViewModel _view(String id, CollectionType type) => ViewModel(
      name: id,
      id: id,
      serverId: 'server',
      dateCreated: DateTime(2020),
      canDelete: false,
      canDownload: false,
      parentId: '',
      collectionType: type,
      playAccess: PlayAccess.full,
      recentlyAdded: const [],
      imageData: null,
      childCount: 0,
      path: null,
    );

/// Counts what is marked, and how much of it at the same time.
class _Marker extends User {
  _Marker({required this.fails});

  final String fails;
  final asked = <String>[];
  int _out = 0;
  int mostOut = 0;

  @override
  AccountModel? build() => null;

  @override
  Future<Response<UserData>?> markAsPlayed(bool enable, String itemId) async {
    asked.add(itemId);
    if (++_out > mostOut) mostOut = _out;
    await Future<void>.delayed(Duration.zero);
    _out--;
    if (itemId == fails) throw StateError('server error');
    return Response(http.Response('', 200), UserData(played: enable));
  }
}

ItemBaseModel _item(String library, String name, {String? entry}) => ItemBaseModel(
      name: name,
      id: '$library/$name',
      overview: const OverviewModel(),
      parentId: library,
      playlistId: entry,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: const UserData(),
      canDownload: null,
      canDelete: null,
      jellyType: null,
    );

BaseItemDto _dto(String id, CollectionType type) =>
    BaseItemDto(id: id, name: id, serverId: 'server', collectionType: type);

typedef _Page = ({
  ProviderContainer container,
  _FakeJellyService api,
  LibrarySearchNotifier notifier,
  List<String> refreshes,
  _Changes changes,
});

void main() {
  final movies = _view('movies', CollectionType.movies);
  final shows = _view('shows', CollectionType.tvshows);

  _Page setUp(
      {List<ViewModel> known = const [], List<BaseItemDto>? server, User Function()? user}) {
    final api =
        _FakeJellyService(server ?? [_dto('movies', CollectionType.movies), _dto('shows', CollectionType.tvshows)]);
    final changes = _Changes();
    final container = ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => _FakeJellyApi(api)),
      libraryChangesProvider.overrideWith((ref) => changes),
      if (user != null) userProvider.overrideWith(user),
      offlineStateProvider.overrideWithValue(false),
      userDataUpdatesProvider.overrideWith((ref) => _NoUserDataUpdates()),
      viewsProvider.overrideWith((ref) => _KnownViews(ref, known)),
    ]);
    addTearDown(container.dispose);
    const key = Key('movies');
    final refreshes = <String>[];
    // What the screen does with every change: refresh when this says so.
    container.listen<LibrarySearchModel>(librarySearchProvider(key), (previous, next) {
      if (previous?.shouldRefresh(next) == true) refreshes.add('refresh');
    }, fireImmediately: false);
    final notifier = container.read(librarySearchProvider(key).notifier);
    return (container: container, api: api, notifier: notifier, refreshes: refreshes, changes: changes);
  }

  test('the first load asks for its first page once, and nothing asks for it again', () async {
    final t = setUp();
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;

    expect(t.api.calls.where((call) => call.name == 'itemsGet' && call.countsTotal), hasLength(1));
    expect(t.refreshes, isEmpty, reason: 'setting up its own libraries and filters is not a change to refresh for');
  });

  test('the genre, year and studio lists are pending until they are in, and that is no refresh', () async {
    final t = setUp(known: [movies, shows]);
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    await pumpEventQueue();
    final key = librarySearchProvider(const Key('movies'));
    expect(t.container.read(key).pendingFilterLists, {FilterList.genres, FilterList.studios, FilterList.years});
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;
    expect(t.container.read(key).pendingFilterLists, isEmpty);
    expect(t.refreshes, isEmpty);
  });

  test('a library opened again has its filter lists already, until something in the libraries changes', () async {
    final t = setUp(known: [movies, shows]);
    t.api.genres = ['Drama'];
    t.api.filterLists.complete();
    t.api.libraries.complete();
    Future<void> open(String page) async {
      final provider = librarySearchProvider(Key(page));
      final open = t.container.listen(provider, (_, _) {});
      await t.container
          .read(provider.notifier)
          .initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
      expect(t.container.read(provider).filters.genres, {'Drama': false});
      open.close();
    }

    const lists = ['genresGet', 'studiosGet', 'yearsGet', 'itemsFilters2Get'];
    await open('one');
    expect([for (final list in lists) t.api.called(list)], [1, 1, 1, 1]);
    await open('two');
    expect([for (final list in lists) t.api.called(list)], [1, 1, 1, 1]);

    t.changes.send(const LibraryChange(added: {'new'}));
    await open('three');
    expect([for (final list in lists) t.api.called(list)], [2, 2, 2, 2]);
  });

  test('the page is loading, not empty, until its first page is in', () async {
    final t = setUp(known: [movies, shows]);
    final key = librarySearchProvider(const Key('movies'));
    ContentState now() {
      final state = t.container.read(key);
      return contentStateOf(isEmpty: state.posters.isEmpty, loading: state.loading || !state.initialized);
    }

    expect(now(), ContentState.loading, reason: 'before the first refresh has even started');
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    expect(now(), ContentState.loading, reason: 'the first page asked for');
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;
    expect(now(), ContentState.empty, reason: 'an empty library, once it has said so');
  });

  test('a filter changed once the page is up still refreshes it', () async {
    final t = setUp();
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;

    t.notifier.setNameStartsWith('B');
    expect(t.refreshes, hasLength(1));
  });

  test('libraries the app already holds open the page without asking the server first', () async {
    final t = setUp(known: [movies, shows]);
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    // The first page is asked for while the server's list is still out.
    await pumpEventQueue();
    expect(t.api.called('itemsGet'), 1);
    t.api.filterLists.complete();
    t.api.libraries.complete();
    await run;

    final state = t.container.read(librarySearchProvider(const Key('movies')));
    expect(state.views.included.map((view) => view.id), ['movies']);
    expect(state.views.keys.map((view) => view.id), ['movies', 'shows']);
    expect(t.refreshes, isEmpty);
  });

  test('a library only the server lists is added once its list arrives', () async {
    final t = setUp(
      known: [movies],
      server: [_dto('movies', CollectionType.movies), _dto('trailers', CollectionType.trailers)],
    );
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;

    final state = t.container.read(librarySearchProvider(const Key('movies')));
    expect(state.views.keys.map((view) => view.id), ['movies', 'trailers']);
    expect(state.views.included.map((view) => view.id), ['movies']);
    expect(t.refreshes, isEmpty, reason: 'an unticked library changes nothing the page shows');
  });

  test('on the Search tab, a library only the server lists is searched too', () async {
    final t = setUp(known: [movies]);
    final run = t.notifier.initRefresh(parentIds: const [], filters: const LibraryFilterModel(recursive: true));
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;

    final state = t.container.read(librarySearchProvider(const Key('movies')));
    expect(state.views.included.map((view) => view.id), ['movies', 'shows']);
    expect(t.refreshes, hasLength(1), reason: 'the results are missing a library until they are fetched again');
  });

  test("the server's list is matched even when the first page fails", () async {
    final t = setUp(known: [movies, shows], server: [_dto('movies', CollectionType.movies)]);
    t.api.failPages = true;
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    t.api.filterLists.complete();
    t.api.libraries.complete();
    await expectLater(run, throwsException);

    final state = t.container.read(librarySearchProvider(const Key('movies')));
    expect(state.views.keys.map((view) => view.id), ['movies']);
  });

  test('a page that fails leaves the list able to load the next one', () async {
    final t = setUp(known: [movies, shows]);
    t.api.failPages = true;
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    t.api.filterLists.complete();
    t.api.libraries.complete();
    await expectLater(run, throwsException);
    expect(t.notifier.loading, isFalse, reason: 'a flag left up refused every later page');

    t.api.failPages = false;
    final before = t.api.called('itemsGet');
    await t.notifier.loadMore();
    expect(t.api.called('itemsGet'), before + 1);
    expect(t.notifier.loading, isFalse);
  });

  test('a library the app remembers but the server no longer lists is dropped', () async {
    final t = setUp(known: [movies, shows], server: [_dto('movies', CollectionType.movies)]);
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    t.api.filterLists.complete();
    t.api.libraries.complete();
    await run;

    final state = t.container.read(librarySearchProvider(const Key('movies')));
    expect(state.views.keys.map((view) => view.id), ['movies']);
  });

  test('a page the app knows nothing about asks the server for its libraries first', () async {
    final t = setUp();
    final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
    await pumpEventQueue();
    expect(t.api.called('itemsGet'), 0);
    t.api.filterLists.complete();
    t.api.libraries.complete();
    await run;
    expect(t.api.calls.first.name, 'usersUserIdViewsGet');
    expect(t.api.called('itemsGet'), 1);
  });

  test('a genre link does not wait for the filter lists before its posters', () async {
    final t = setUp(known: [movies, shows]);
    final run = t.notifier.initRefresh(
      parentIds: ['movies'],
      filters: const LibraryFilterModel(recursive: true, genres: {'Drama': true}),
    );
    await pumpEventQueue();
    expect(t.api.called('itemsGet'), 1, reason: 'the first page is not held back by the filter lists');
    final page = t.api.calls.firstWhere((call) => call.name == 'itemsGet');
    expect(page.args[#genres], ['Drama']);

    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;
    expect(t.refreshes, isEmpty);
  });

  test('a studio link still waits for the studio list that holds its pick', () async {
    final t = setUp(known: [movies, shows]);
    final run = t.notifier.initRefresh(
      parentIds: ['movies'],
      filters: LibraryFilterModel(recursive: true, studios: {Studio(id: 's', name: 'Studio'): true}),
    );
    await pumpEventQueue();
    expect(t.api.called('itemsGet'), 0);
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;
    expect(t.api.called('itemsGet'), 1);
  });

  test('several libraries page by page: one order by name, as the server sorts names', () async {
    final t = setUp(known: [movies, shows]);
    String letters(int i) => String.fromCharCode(97 + i ~/ 26) + String.fromCharCode(97 + i % 26);
    // Movies run through the whole alphabet; shows sit near its start, with
    // a leading "The" the server sorts past.
    t.api.contents['movies'] = [for (var i = 0; i < 400; i += 2) _item('movies', 'm${letters(i)}')]
        .map((item) => item.copyWith(name: item.name.substring(1)))
        .toList();
    t.api.contents['shows'] = [
      for (var i = 1; i < 40; i += 2) _item('shows', i.isEven ? letters(i) : 'The ${letters(i)}'),
    ];
    final run = t.notifier.initRefresh(parentIds: const [], filters: const LibraryFilterModel(recursive: true));
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;
    for (var i = 0; i < 10 && !t.container.read(librarySearchProvider(const Key('movies'))).allDoneFetching; i++) {
      await t.notifier.loadMore();
    }

    final names = t.container.read(librarySearchProvider(const Key('movies'))).posters.map((item) => item.name);
    String key(String name) => name.startsWith('The ') ? name.substring(4) : name;
    expect(names, hasLength(220));
    expect(names.map(key).toList(), [...names.map(key)]..sort(), reason: 'pages from the libraries crossed');
  });

  test('titles nearly all in one of several libraries: a page takes two rounds of requests, not one per share', () async {
    final names = ['movies', for (var i = 0; i < 7; i++) 'other$i'];
    final t = setUp(known: [for (final name in names) _view(name, CollectionType.movies)]);
    String number(int i) => i.toString().padLeft(4, '0');
    t.api.contents['movies'] = [for (var i = 0; i < 400; i++) _item('movies', 'm${number(i)}')];
    final run = t.notifier.initRefresh(parentIds: const [], filters: const LibraryFilterModel(recursive: true));
    t.api.filterLists.complete();
    // The server lists the same libraries.
    t.api.serverViews
      ..clear()
      ..addAll([for (final name in names) _dto(name, CollectionType.movies)]);
    t.api.libraries.complete();
    await run;

    int askedOf(String library) =>
        t.api.calls.where((call) => call.name == 'itemsGet' && call.args[#parentId] == library).length;
    List<String> shown() =>
        t.container.read(librarySearchProvider(const Key('movies'))).posters.map((item) => item.name).toList();
    expect(shown(), [for (var i = 0; i < 100; i++) 'm${number(i)}']);
    expect(askedOf('movies'), 2, reason: 'its share, and then the rest of the page at once');
    expect(askedOf('other0'), 1);

    await t.notifier.loadMore();
    expect(shown(), [for (var i = 0; i < 200; i++) 'm${number(i)}']);
    expect(askedOf('movies'), 3);
  });

  test('a Random order is dealt from summaries of every library, then fetched a page at a time', () async {
    final t = setUp(known: [movies, shows]);
    t.api.contents['movies'] = [for (var i = 0; i < 150; i++) _item('movies', 'm$i')];
    t.api.contents['shows'] = [for (var i = 0; i < 60; i++) _item('shows', 's$i')];
    final run = t.notifier.initRefresh(
      parentIds: const [],
      filters: const LibraryFilterModel(recursive: true, sortingOption: SortingOptions.random),
    );
    t.api.filterLists.complete();
    if (!t.api.libraries.isCompleted) t.api.libraries.complete();
    await run;
    for (var i = 0; i < 10 && !t.container.read(librarySearchProvider(const Key('movies'))).allDoneFetching; i++) {
      await t.notifier.loadMore();
    }

    final posters = t.container.read(librarySearchProvider(const Key('movies'))).posters;
    expect(posters.map((item) => item.id).toSet(), {
      for (final item in t.api.contents.values.expand((items) => items)) item.id,
    });
    expect(posters, hasLength(210), reason: 'each title once');
    expect(t.api.called('itemSummariesGet'), 2, reason: 'one whole-library load per library, for the deal');
    expect(t.api.calls.where((call) => call.name == 'itemsGet').every((call) => call.args[#ids] != null), isTrue,
        reason: 'the posters themselves are only fetched by id, a page at a time');
  });

  test('a Random page of 500 asks for no more ids at once than an address holds', () async {
    final t = setUp(known: [movies, shows]);
    t.container.read(clientSettingsProvider.notifier).update((value) => value.copyWith(libraryPageSize: 500));
    t.api.contents['movies'] = [for (var i = 0; i < 700; i++) _item('movies', 'm$i')];
    final run = t.notifier.initRefresh(
      parentIds: const ['movies'],
      filters: const LibraryFilterModel(recursive: true, sortingOption: SortingOptions.random),
    );
    t.api.filterLists.complete();
    t.api.libraries.complete();
    await run;

    expect(t.container.read(librarySearchProvider(const Key('movies'))).posters, hasLength(500));
    final asked = t.api.calls.map((call) => call.args[#ids] as List<String>?).nonNulls;
    expect(asked.map((ids) => ids.length), everyElement(lessThanOrEqualTo(idsPerRequest)));
    expect(asked.expand((ids) => ids).toSet(), hasLength(500));
  });

  group('live library updates', () {
    /// What the grid's page does with each batch - see the library search
    /// screen's `liveUpdates` - against the real notifier and a fake socket.
    void scan(
      LibrarySearchNotifier grid,
      void Function(StreamController<Map<String, dynamic>> socket, FakeAsync async) send,
    ) {
      fakeAsync((async) {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final changes = LibraryChangesNotifier(socket.stream, inUse: ValueNotifier(true));
        changes.addListener((batch) {
          if (batch == null) return;
          grid.removeFromPosters(batch.removed);
          if (grid.libraryChangeAffects(batch)) grid.refreshInPlace();
        }, fireImmediately: false);
        send(socket, async);
        async.elapse(const Duration(seconds: 30));
        changes.dispose();
        socket.close();
      });
    }

    Map<String, dynamic> message({
      List<String> added = const [],
      List<String> removed = const [],
      String library = 'movies',
    }) => {
      'MessageType': 'LibraryChanged',
      'Data': {
        'ItemsAdded': added,
        'ItemsRemoved': removed,
        'ItemsUpdated': const <String>[],
        'FoldersAddedTo': [if (added.isNotEmpty) library],
        'FoldersRemovedFrom': [if (removed.isNotEmpty) library],
        'CollectionFolders': [library],
      },
    };

    Future<_Page> openMovies() async {
      final t = setUp(known: [movies, shows]);
      t.api.contents['movies'] = [for (var i = 0; i < 30; i++) _item('movies', 'm$i')];
      final run = t.notifier.initRefresh(parentIds: ['movies'], filters: CollectionType.movies.defaultFilters);
      t.api.filterLists.complete();
      if (!t.api.libraries.isCompleted) t.api.libraries.complete();
      await run;
      return t;
    }

    test('a scan adding 500 films over a minute asks for the open grid a handful of times', () async {
      final t = await openMovies();
      final pages = t.api.called('itemsGet');
      final filterLists = t.api.called('itemsFilters2Get');

      scan(t.notifier, (socket, async) {
        for (var n = 0; n < 500; n++) {
          final film = _item('movies', 'new$n');
          t.api.contents['movies'] = [film, ...t.api.contents['movies']!];
          socket.add(message(added: [film.id]));
          async.elapse(const Duration(milliseconds: 120));
        }
      });

      final asked = t.api.called('itemsGet') - pages;
      // ignore: avoid_print
      print('live updates cost (library grid): 500 LibraryChanged messages over 60 s -> $asked page requests');
      expect(asked, inInclusiveRange(3, 4));
      expect(t.api.called('itemsFilters2Get'), filterLists, reason: 'the filter lists are not asked for again');
      final posters = t.container.read(librarySearchProvider(const Key('movies'))).posters;
      expect(posters.first.name, 'new499', reason: 'the newest film is in the grid');
    });

    test('a removed film leaves the grid without a request', () async {
      final t = await openMovies();
      final pages = t.api.called('itemsGet');
      scan(t.notifier, (socket, async) => socket.add(message(removed: ['movies/m3'])));
      final posters = t.container.read(librarySearchProvider(const Key('movies'))).posters;
      expect(posters.map((item) => item.id), isNot(contains('movies/m3')));
      expect(posters, hasLength(29));
      expect(t.api.called('itemsGet'), pages);
    });

    test('a film added to another library asks nothing of this grid', () async {
      final t = await openMovies();
      final pages = t.api.called('itemsGet');
      scan(t.notifier, (socket, async) => socket.add(message(added: ['shows/new'], library: 'shows')));
      expect(t.api.called('itemsGet'), pages);
    });

    test('a grid paged past its first page is not shrunk back under the reader', () async {
      final t = await openMovies();
      t.container.read(librarySearchProvider(const Key('movies')).notifier).state = t.container
          .read(librarySearchProvider(const Key('movies')))
          .copyWith(posters: [for (var i = 0; i < t.notifier.pageSize + 1; i++) _item('movies', 'p$i')]);
      final pages = t.api.called('itemsGet');
      scan(t.notifier, (socket, async) => socket.add(message(added: ['movies/new'])));
      expect(t.api.called('itemsGet'), pages);
    });
  });

  group('a folder', () {
    /// The page of a folder holding [items], loaded.
    Future<({ProviderContainer container, _FakeJellyService api, LibrarySearchNotifier notifier})> open(
      List<ItemBaseModel> items, {
      User Function()? user,
    }) async {
      final t = setUp(known: [movies], user: user);
      t.api.filterLists.complete();
      t.api.libraries.complete();
      t.api.contents['root'] = [_item('movies', 'box')];
      t.api.contents['movies/box'] = items;
      await t.notifier.initRefresh(parentIds: ['movies/box'], filters: const LibraryFilterModel());
      t.api.calls.clear();
      return (container: t.container, api: t.api, notifier: t.notifier);
    }

    List<String> shown(ProviderContainer container) =>
        container.read(librarySearchProvider(const Key('movies'))).posters.map((item) => item.name).toList();

    test('is asked for one item to open one at random', () async {
      final t = await open([for (var i = 0; i < 40; i++) _item('box', '$i')]);
      final item = await t.notifier.loadRandomItem();

      expect(item, isNotNull);
      final call = t.api.calls.single;
      expect(call.args[#limit], 1);
      expect(call.args[#sortBy], [ItemSortBy.random]);
    });

    test('that is a playlist, which is not shuffled, is asked for one by its place', () async {
      final t = await open(const []);
      t.api.contents['list'] = [for (var i = 0; i < 40; i++) _item('list', '$i')];
      t.notifier.setFolderOverwrite({
        PlaylistModel.fromBaseDto(const BaseItemDto(id: 'list', name: 'list', type: BaseItemKind.playlist), null): true,
      });
      final opened = <String>{};
      for (var i = 0; i < 20; i++) {
        t.api.calls.clear();
        opened.add((await t.notifier.loadRandomItem())!.name);
        expect(t.api.calls.length, lessThanOrEqualTo(2));
        expect(t.api.calls.map((call) => call.args[#limit]), everyElement(1));
      }
      expect(opened.length, greaterThan(1));
    });

    test('that is a collection loses what was selected and taken out of it', () async {
      final t = await open([for (final name in ['a', 'b', 'c']) _item('box', name)]);
      expect(shown(t.container), ['a', 'b', 'c']);
      t.notifier.toggleSelection(_item('box', 'a'));
      t.notifier.toggleSelection(_item('box', 'c'));
      await t.notifier.removeSelectedFromCollection();

      expect(shown(t.container), ['b']);
      expect(t.api.calls.single.args[#ids], ['box/a', 'box/c']);
      expect(t.container.read(librarySearchProvider(const Key('movies'))).selectedPosters, isEmpty);
    });

    test('that is a playlist loses them by their entries', () async {
      final t = await open([for (final name in ['a', 'b', 'c']) _item('box', name, entry: 'entry $name')]);
      t.notifier.toggleSelection(_item('box', 'b', entry: 'entry b'));
      await t.notifier.removeSelectedFromPlaylist();

      expect(shown(t.container), ['a', 'c']);
      expect(t.api.calls.single.args[#entryIds], ['entry b']);
    });

    test('has only what the page shows selected by "Select all"', () async {
      final t = await open([_item('box', 'a').copyWith(childCount: 2), _item('box', 'empty').copyWith(childCount: 0)]);
      final page = librarySearchProvider(const Key('movies'));
      List<String> selected() => t.container.read(page).selectedPosters.map((item) => item.name).toList();
      expect(t.container.read(page).filters.hideEmptyShows, isTrue);
      t.notifier.selectAll(true);
      expect(selected(), ['a']);
      expect(t.container.read(page).hasMoreToLoad, isFalse);

      t.notifier.state = t.container.read(page).copyWith(libraryItemCounts: {'movies/box': 90});
      expect(t.container.read(page).hasMoreToLoad, isTrue);
      // All of it loaded, one of them in two folders and so shown once.
      t.notifier.state = t.container.read(page).copyWith(lastIndices: {'movies/box': 90});
      expect(t.container.read(page).hasMoreToLoad, isFalse);
      t.notifier.toggleEmptyShows();
      t.notifier.selectAll(true);
      expect(selected(), ['a', 'empty']);
    });

    test('has a selection marked four at a time, and one that fails does not stop the rest', () async {
      final marker = _Marker(fails: 'box/3');
      final t = await open([for (var i = 0; i < 20; i++) _item('box', '$i')], user: () => marker);
      t.notifier.selectAll(true);
      await expectLater(t.notifier.setSelectedAsWatched(true), throwsStateError);

      expect(marker.asked, hasLength(20));
      expect(marker.mostOut, 4);
      final posters = t.container.read(librarySearchProvider(const Key('movies'))).posters;
      expect(posters.where((item) => !item.userData.played).map((item) => item.name), ['3']);
    });
  });
}
