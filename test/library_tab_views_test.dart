// The Library tab: the list of libraries the app fetched at start opens the
// tab, and picking another library asks for that library's rows only. A pull
// on the library already shown still asks for everything again.

import 'dart:async';
import 'dart:math' as math;

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/models/views_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/library_screen_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/views_provider.dart';

class _FakeJellyService implements JellyService {
  final calls = <(String, Map<Symbol, dynamic>)>[];

  int called(String name) => calls.where((call) => call.$1 == name).length;

  /// Favourites per library, held open until completed where given.
  final favourites = <String, Completer<List<ItemBaseModel>>>{};

  /// The genres of every library, and how many of them were asked for, and
  /// how many at the same time.
  List<String> genres = const [];
  Set<String> emptyGenres = const {};
  bool genresFail = false;
  int genresAsked = 0;
  int genresOut = 0;
  int mostGenresOut = 0;

  Future<Response<ServerQueryResult>> _genreItems(String genre) async {
    genresAsked++;
    mostGenresOut = math.max(mostGenresOut, ++genresOut);
    await Future<void>.delayed(Duration.zero);
    genresOut--;
    if (genresFail) throw StateError('out of reach');
    return _ok(ServerQueryResult(items: [if (!emptyGenres.contains(genre)) _item('In $genre')]));
  }

  /// What the server recommends, held open by a test that puts its own here.
  var recommendations = Completer<List<RecommendationDto>>()..complete(const []);

  /// The newest of every library.
  List<BaseItemDto> latest = const [];

  /// Resume per library, held open until completed where given.
  final resume = <String, Completer<void>>{};

  Response<T> _ok<T>(T body) => Response<T>(http.Response('', 200), body);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString().replaceAll('Symbol("', '').replaceAll('")', '');
    calls.add((name, invocation.namedArguments));
    const empty = BaseItemDtoQueryResult(items: []);
    switch (name) {
      case 'usersUserIdViewsGet':
        return Future.value(_ok(const BaseItemDtoQueryResult(items: [
          BaseItemDto(id: 'movies', name: 'Movies', serverId: 's', collectionType: CollectionType.movies),
          BaseItemDto(id: 'shows', name: 'Shows', serverId: 's', collectionType: CollectionType.tvshows),
        ])));
      case 'usersUserIdItemsLatestGet':
        return Future.value(_ok(const <BaseItemDto>[]));
      case 'usersUserIdItemsResumeGet':
        final held = resume[invocation.namedArguments[#parentId]];
        if (held != null) return held.future.then((_) => _ok(empty));
        return Future.value(_ok(empty));
      case 'showsNextUpGet':
        return Future.value(_ok(empty));
      case 'usersUserIdItemsGet':
        return Future.value(_ok(BaseItemDtoQueryResult(items: latest)));
      case 'genresGet':
        return Future.value(
          _ok(BaseItemDtoQueryResult(items: [for (final genre in genres) BaseItemDto(id: genre, name: genre)])),
        );
      case 'moviesRecommendationsGet':
        return recommendations.future.then((items) => _ok(items));
      case 'itemsGet':
        if (invocation.namedArguments[#genreIds] case [final String genre]) return _genreItems(genre);
        final held = invocation.namedArguments[#isFavorite] == true
            ? favourites[invocation.namedArguments[#parentId]]
            : null;
        if (held != null) return held.future.then((items) => _ok(ServerQueryResult(items: items)));
        return Future.value(_ok(ServerQueryResult(items: const <ItemBaseModel>[])));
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

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

class _KnownViews extends ViewsNotifier {
  _KnownViews(super.ref, List<ViewModel> views) {
    state = ViewsModel(views: views);
  }
}

ViewModel _view(String id, CollectionType type) => ViewModel(
      name: id,
      id: id,
      serverId: 's',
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

ItemBaseModel _item(String name) => ItemBaseModel(
      name: name,
      id: name,
      overview: const OverviewModel(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: const UserData(),
      canDownload: null,
      canDelete: null,
      jellyType: BaseItemKind.movie,
    );

void main() {
  final movies = _view('movies', CollectionType.movies);
  final shows = _view('shows', CollectionType.tvshows);

  (ProviderContainer, _FakeJellyService) setUp(List<ViewModel> known) {
    final api = _FakeJellyService();
    final container = ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => _FakeJellyApi(api)),
      connectivityStatusProvider.overrideWith(() => _Online()),
      viewsProvider.overrideWith((ref) => _KnownViews(ref, known)),
    ]);
    addTearDown(container.dispose);
    return (container, api);
  }

  test('the first open uses the libraries the app already has', () async {
    final (container, api) = setUp([movies, shows]);
    await container.read(libraryScreenProvider.notifier).fetchAllLibraries(reuseKnownViews: true);

    expect(api.called('usersUserIdViewsGet'), 0);
    expect(api.called('usersUserIdItemsLatestGet'), 0);
    expect(api.called('usersUserIdItemsResumeGet'), 1);
    final state = container.read(libraryScreenProvider);
    expect(state.views.map((view) => view.id), ['movies', 'shows']);
    expect(state.selectedViewModel?.id, 'movies');
  });

  test('with nothing fetched yet the first open asks the server', () async {
    final (container, api) = setUp(const []);
    await container.read(libraryScreenProvider.notifier).fetchAllLibraries(reuseKnownViews: true);

    expect(api.called('usersUserIdViewsGet'), 1);
    expect(container.read(libraryScreenProvider).views.map((view) => view.id), ['movies', 'shows']);
  });

  test('picking another library asks for its rows, not for the libraries again', () async {
    final (container, api) = setUp([movies, shows]);
    final notifier = container.read(libraryScreenProvider.notifier);
    await notifier.fetchAllLibraries(reuseKnownViews: true);
    api.calls.clear();

    await notifier.selectLibrary(shows);
    await notifier.fetchAllLibraries();

    expect(api.called('usersUserIdViewsGet'), 0);
    expect(api.called('usersUserIdItemsLatestGet'), 0);
    expect(api.calls.firstWhere((call) => call.$1 == 'usersUserIdItemsResumeGet').$2[#parentId], 'shows');
  });

  test("a library's rows that land after another library was picked do not show under it", () async {
    final (container, api) = setUp([movies, shows]);
    final notifier = container.read(libraryScreenProvider.notifier);
    api.favourites['movies'] = Completer();
    final firstOpen = notifier.fetchAllLibraries(reuseKnownViews: true);
    await pumpEventQueue();

    await notifier.selectLibrary(shows);
    await notifier.fetchAllLibraries();
    api.favourites['movies']!.complete([_item('A film')]);
    await firstOpen;

    final state = container.read(libraryScreenProvider);
    expect(state.selectedViewModel?.id, 'shows');
    expect(state.favourites, isEmpty);
  });

  test('rows are shown from the top down: favourites back first wait for the rows above them', () async {
    final (container, api) = setUp([movies, shows]);
    final notifier = container.read(libraryScreenProvider.notifier);
    api.resume['movies'] = Completer();
    api.favourites['movies'] = Completer()..complete([_item('A film')]);
    final load = notifier.fetchAllLibraries(reuseKnownViews: true);
    await pumpEventQueue();
    expect(container.read(libraryScreenProvider).favourites, isEmpty, reason: 'not over an empty space above');

    api.resume['movies']!.complete();
    await load;
    expect(container.read(libraryScreenProvider).favourites.map((item) => item.name), ['A film']);
  });

  test('the newest films do not wait for what the server recommends, which goes under them', () async {
    final (container, api) = setUp([movies, shows]);
    const film = BaseItemDto(id: 'new', name: 'new', type: BaseItemKind.movie);
    api.latest = const [film];
    api.recommendations = Completer();
    api.favourites['movies'] = Completer()..complete([_item('A film')]);
    final load = container.read(libraryScreenProvider.notifier).fetchAllLibraries(reuseKnownViews: true);
    await pumpEventQueue();
    LibraryScreenModel shown() => container.read(libraryScreenProvider);
    expect(shown().recommendations.map((row) => row.name.runtimeType), [Latest]);
    expect(shown().favourites, isEmpty, reason: 'they go under the recommendations');

    api.recommendations.complete(const [
      RecommendationDto(
        items: [film],
        baselineItemName: 'x',
        recommendationType: RecommendationType.similartorecentlyplayed,
      ),
    ]);
    await load;
    expect(shown().recommendations, hasLength(2));
    expect(shown().recommendations.first.name, isA<Latest>());
    expect(shown().favourites, hasLength(1));
  });

  test('a library picked again comes back with its rows at once, and its genres are not asked for again', () async {
    final (container, api) = setUp([movies, shows]);
    final notifier = container.read(libraryScreenProvider.notifier);
    api.favourites['movies'] = Completer()..complete([_item('A film')]);
    await notifier.fetchAllLibraries(reuseKnownViews: true);
    await pumpEventQueue();
    expect(notifier.remembers(shows), isFalse);

    await notifier.selectLibrary(shows);
    await notifier.fetchAllLibraries();
    await pumpEventQueue();
    expect(container.read(libraryScreenProvider).favourites, isEmpty, reason: 'the films are not shown under Shows');

    // Held: whatever is on screen now is from memory.
    api.favourites['movies'] = Completer();
    expect(notifier.remembers(movies), isTrue);
    await notifier.selectLibrary(movies);
    expect(container.read(libraryScreenProvider).favourites.map((item) => item.name), ['A film']);
  });

  test('a pull on the library shown asks for everything again', () async {
    final (container, api) = setUp([movies, shows]);
    final notifier = container.read(libraryScreenProvider.notifier);
    await notifier.fetchAllLibraries(reuseKnownViews: true);
    api.calls.clear();

    await notifier.fetchAllLibraries();

    expect(api.called('usersUserIdViewsGet'), 1);
    expect(api.called('usersUserIdItemsResumeGet'), 1);
  });

  test('the genres of a library come six at a time, the next as the page nears its end', () async {
    final (container, api) = setUp([movies]);
    api.genres = [for (var i = 0; i < 20; i++) 'Genre $i'];
    final notifier = container.read(libraryScreenProvider.notifier);
    List<String> shown() => [
          for (final row in container.read(libraryScreenProvider).genres) (row.name as Other).customLabel,
        ];
    await notifier.fetchAllLibraries(reuseKnownViews: true);
    await pumpEventQueue(times: 200);
    expect(api.genresAsked, 6);
    expect(shown(), api.genres.take(6));

    // Asked by every row near the end at once: one more hand.
    notifier.moreGenres().ignore();
    notifier.moreGenres().ignore();
    await pumpEventQueue(times: 200);
    expect(api.genresAsked, 12);
    expect(shown(), api.genres.take(12));

    // A refresh keeps the rows, and where they had got to.
    await notifier.fetchAllLibraries();
    await pumpEventQueue(times: 200);
    expect(api.genresAsked, 12);

    // Out of reach: still to come once the server is back.
    api.genresFail = true;
    await notifier.moreGenres();
    expect(shown(), api.genres.take(12));
    api.genresFail = false;
    await notifier.moreGenres();
    await notifier.moreGenres();
    await notifier.moreGenres();
    expect(shown(), api.genres);
    expect(api.mostGenresOut, 6);
    final asked = api.genresAsked;
    await notifier.moreGenres();
    expect(api.genresAsked, asked, reason: 'there are no more');
  });

  test('genres with nothing in them do not end the page', () async {
    final (container, api) = setUp([movies]);
    api.genres = [for (var i = 0; i < 20; i++) 'Genre $i'];
    api.emptyGenres = {...api.genres.take(13)};
    await container.read(libraryScreenProvider.notifier).fetchAllLibraries(reuseKnownViews: true);
    await pumpEventQueue(times: 200);
    expect(container.read(libraryScreenProvider).genres, hasLength(5));
  });

  test('more genres that land after another library was picked are still to come when it is back', () async {
    final (container, api) = setUp([movies, shows]);
    api.genres = [for (var i = 0; i < 20; i++) 'Genre $i'];
    final notifier = container.read(libraryScreenProvider.notifier);
    await notifier.fetchAllLibraries(reuseKnownViews: true);
    await pumpEventQueue(times: 200);

    final more = notifier.moreGenres();
    await notifier.selectLibrary(shows);
    await notifier.fetchAllLibraries();
    await pumpEventQueue(times: 200);
    await more;
    expect(container.read(libraryScreenProvider).genres, hasLength(6), reason: 'the films under Shows');

    await notifier.selectLibrary(movies);
    expect(container.read(libraryScreenProvider).genres, hasLength(6));
    await notifier.moreGenres();
    expect(container.read(libraryScreenProvider).genres, hasLength(12));
  });
}
