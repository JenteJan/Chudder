// What a show's page asks for after something of it was played or marked: which
// episode is next and what became of the ones played, not the whole show - and
// the counts and ticks it shows are right all the same. The whole show is
// still asked for when the page may have missed something: the socket down, an
// old fetch, a cast.

import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/series_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/cast_lately_provider.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/items/movies_details_provider.dart';
import 'package:chudder/providers/items/series_details_provider.dart';
import 'package:chudder/providers/items/shown_details_provider.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';

Response<T> _ok<T>(T body) => Response<T>(http.Response('', 200), body);

const _watched = UserItemDataDto(key: '', played: true);

/// Two seasons of two episodes and one special, and what the server knows.
class _Server extends JellyService {
  _Server(Ref ref, _Client client) : super(ref, client) {
    client.server = this;
  }

  final List<String> requests = [];
  final Map<String, UserItemDataDto> data = {};
  List<String> episodes = ['s0e1', 's1e1', 's1e2', 's2e1', 's2e2'];
  String next = 's1e1';

  /// Holds back the answers with the show's episodes.
  Completer<void>? holdEpisodes;

  BaseItemDto _episode(String id) => BaseItemDto(
    id: id,
    name: id,
    type: BaseItemKind.episode,
    seriesId: 'show',
    parentIndexNumber: int.parse(id[1]),
    indexNumber: int.parse(id[3]),
    locationType: LocationType.filesystem,
    userData: data[id] ?? const UserItemDataDto(key: '', played: false),
  );

  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    requests.add('item $itemId');
    return _ok(
      ItemBaseModel.fromBaseDto(switch (itemId) {
        'show' => const BaseItemDto(
          id: 'show',
          name: 'A show',
          type: BaseItemKind.series,
          userData: UserItemDataDto(key: '', unplayedItemCount: 5),
        ),
        'film' => BaseItemDto(id: 'film', name: 'A film', type: BaseItemKind.movie, userData: data['film']),
        _ => _episode(itemId!),
      }, ref),
    );
  }

  @override
  Future<Response<List<BaseItemDto>>> itemsItemIdSpecialFeaturesGet({required String itemId}) async {
    requests.add('special');
    return _ok(const <BaseItemDto>[]);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> showsNextUpGet({
    int? startIndex,
    int? limit,
    String? parentId,
    String? seriesId,
    DateTime? nextUpDateCutoff,
    List<ItemFields>? fields,
    bool? enableUserData,
    List<ImageType>? enableImageTypes,
    int? imageTypeLimit,
    bool enableResumable = false,
  }) async {
    requests.add('nextup');
    return _ok(BaseItemDtoQueryResult(items: [_episode(next)]));
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> showsSeriesIdEpisodesGet({
    required String? seriesId,
    List<ItemFields>? fields,
    int? season,
    String? seasonId,
    bool? isMissing,
    String? adjacentTo,
    String? startItemId,
    int? startIndex,
    int? limit,
    bool? enableImages,
    int? imageTypeLimit,
    List<ImageType>? enableImageTypes,
    bool? enableUserData,
    ShowsSeriesIdEpisodesGetSortBy? sortBy,
  }) async {
    requests.add('episodes');
    final answer = BaseItemDtoQueryResult(items: [for (final id in episodes) _episode(id)]);
    await holdEpisodes?.future;
    return _ok(answer);
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> showsSeriesIdSeasonsGet({
    required String? seriesId,
    bool? enableUserData,
    bool? isMissing,
    List<ItemFields>? fields,
  }) async {
    requests.add('seasons');
    return _ok(
      BaseItemDtoQueryResult(
        items: [
          for (final number in [0, 1, 2])
            BaseItemDto(
              id: 's$number',
              name: 'Season $number',
              type: BaseItemKind.season,
              seriesId: 'show',
              indexNumber: number,
            ),
        ],
      ),
    );
  }
}

/// The generic items query has some eighty parameters, so it is answered a
/// level lower, where a [noSuchMethod] will do.
class _Client implements JellyfinOpenApi {
  late _Server server;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #usersUserIdItemsGet) return super.noSuchMethod(invocation);
    final ids = invocation.namedArguments[#ids] as List<String>;
    server.requests.add('watched ${ids.join(',')}');
    return Future.value(_ok(BaseItemDtoQueryResult(items: [for (final id in ids) server._episode(id)])));
  }
}

class _Api extends JellyApi {
  _Api(this.server);
  final _Server Function(Ref ref) server;
  @override
  JellyService build() => server(ref);
}

class _Related extends RelatedNotifier {
  _Related(Ref ref) : super(ref: ref);

  @override
  Future<Response<List<ItemBaseModel>>> relatedContent(String itemId) async => _ok(const <ItemBaseModel>[]);
}

class _NoUser extends User {
  @override
  AccountModel? build() => null;
}

class _Socket extends JellyfinWebSocketController {
  final states = StreamController<WebSocketConnectionState>.broadcast(sync: true);
  WebSocketConnectionState now = WebSocketConnectionState.connected;

  void turn(WebSocketConnectionState next) => states.add(now = next);

  @override
  WebSocketConnectionState build() => now;

  @override
  WebSocketConnectionState get currentState => now;

  @override
  Stream<WebSocketConnectionState> get connectionState => states.stream;

  @override
  Stream<Map<String, dynamic>> get messages => const Stream.empty();
}

class _Cast extends CastNotifier {
  _Cast(super.ref);
  void turn(CastConnectionStatus status) => state = CastState(status: status);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;
  late _Socket socket;
  late _Cast cast;
  late ProviderContainer container;
  late DateTime now;

  SeriesModel show() => container.read(seriesDetailsProvider('show'))!;
  SeriesDetailViewNotifier page() => container.read(seriesDetailsProvider('show').notifier);
  EpisodeModel episode(String id) => show().availableEpisodes!.firstWhere((episode) => episode.id == id);
  Map<int, int?> seasonCounts() => {
    for (final season in show().seasons!) season.season: season.userData.unPlayedItemCount,
  };
  Future<void> settled() => pumpEventQueue();

  /// [id] stops as the player has it: noted at once, reported a moment later.
  Completer<void> stop(String id, {double progress = 0}) {
    final reported = Completer<void>();
    final played = progress == 0;
    container
        .read(userDataUpdatesProvider.notifier)
        .note(id, UserData(played: played, progress: progress, lastPlayed: now.toUtc()));
    container.read(playbackStoppedProvider.notifier).state = PlaybackStopped(episode(id), reported.future);
    return reported;
  }

  /// The server has the stop report, and made this of it.
  Future<void> report(Completer<void> reported, String id, UserItemDataDto data) {
    server.data[id] = data.copyWith(lastPlayedDate: now.toUtc());
    reported.complete();
    return settled();
  }

  void inClock(String description, Future<void> Function() body) =>
      test(description, () => withClock(Clock(() => now), body));

  setUp(() async {
    now = DateTime(2026, 12, 24, 20);
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        jellyApiProvider.overrideWith(() => _Api((ref) => server = _Server(ref, _Client()))),
        relatedUtilityProvider.overrideWith(_Related.new),
        offlineStateProvider.overrideWithValue(false),
        userProvider.overrideWith(_NoUser.new),
        jellyfinWebSocketControllerProvider.overrideWith(() => socket = _Socket()),
        castProvider.overrideWith((ref) => cast = _Cast(ref)),
      ],
    );
    container.listen(jellyApiProvider, (_, _) {});
  });

  tearDown(() => container.dispose());

  /// The page, opened, with nothing asked for since.
  Future<ProviderSubscription<SeriesModel?>> open() async {
    final subscription = container.listen(seriesDetailsProvider('show'), (_, _) {});
    await page().fetchDetails('show');
    await settled();
    server.requests.clear();
    return subscription;
  }

  inClock('one played: asks what became of it and what is next, and no more', () async {
    await open();
    expect(show().userData.unPlayedItemCount, 5);
    final reported = stop('s1e1');
    // Right before the server knows of it.
    expect(episode('s1e1').userData.played, isTrue);
    expect(seasonCounts(), {0: 1, 1: 1, 2: 2});
    expect(show().userData.unPlayedItemCount, 4);
    expect(show().nextUp?.id, 's1e2');
    await settled();
    expect(server.requests, isEmpty);

    server.next = 's1e2';
    await report(reported, 's1e1', _watched);
    expect(server.requests, unorderedEquals(['nextup', 'watched s1e1']));
    expect(show().nextUp?.id, 's1e2');
    // The answer came with all of the next episode.
    expect(page().episodeStillFilling('s1e2'), isFalse);

    // The page's own refresh, a moment later, has nothing left to ask.
    expect(page().current, isTrue);
    await page().refreshAfterPlaying();
    expect(server.requests, hasLength(2));
  });

  inClock('the server has the last word on what was watched', () async {
    await open();
    // Barely started: the player says 2%, the server keeps no place.
    final reported = stop('s1e1', progress: 2);
    expect(episode('s1e1').userData.progress, 2);
    await report(reported, 's1e1', const UserItemDataDto(key: '', played: false));
    expect(episode('s1e1').userData.progress, 0);
    expect(seasonCounts()[1], 2);
    expect(container.read(shownDetailsProvider).show('show')?.availableEpisodes?[1].userData.progress, 0);
  });

  inClock('several played on behind the player, into the next season', () async {
    final subscription = await open();
    // The page is covered: Riverpod pauses it, and everything it watches.
    subscription.pause();
    for (final id in ['s1e1', 's1e2', 's2e1']) {
      now = now.add(const Duration(minutes: 20));
      await report(stop(id), id, _watched);
    }
    subscription.resume();
    await settled();

    expect([for (final episode in show().availableEpisodes!) episode.userData.played], [
      false,
      true,
      true,
      true,
      false,
    ]);
    expect(seasonCounts(), {0: 1, 1: 0, 2: 1});
    expect(show().seasons![1].userData.played, isTrue);
    expect(show().seasons![1].episodes.every((episode) => episode.userData.played), isTrue);
    expect(show().nextUp?.id, 's2e2');
    expect(server.requests, isNot(contains('episodes')));
    expect(server.requests, isNot(contains('item show')));

    // And as it is opened again.
    final kept = container.read(shownDetailsProvider).show('show')!;
    expect(kept.seasons![1].userData.played, isTrue);
    expect(kept.userData.unPlayedItemCount, 2);
  });

  inClock('the last of a show played: the show is watched', () async {
    for (final id in ['s0e1', 's1e1', 's1e2', 's2e1']) {
      container.read(jellyApiProvider);
      server.data[id] = _watched;
    }
    await open();
    await report(stop('s2e2'), 's2e2', _watched);
    expect(show().userData.played, isTrue);
    expect(show().userData.unPlayedItemCount, 0);
    expect(seasonCounts(), {0: 0, 1: 0, 2: 0});
  });

  inClock('marked and unmarked: counts at once, and only what is next is asked', () async {
    await open();
    final updates = container.read(userDataUpdatesProvider.notifier);
    server.data['s1e1'] = _watched;
    updates.note('s1e1', UserData(played: true, lastPlayed: now.toUtc()));
    await page().refreshNextUp();
    expect(seasonCounts()[1], 1);
    expect(show().nextUp?.id, 's1e2');
    expect(server.requests, ['nextup']);

    server.data.clear();
    updates.note('s1e1', const UserData());
    await page().refreshNextUp();
    expect(seasonCounts()[1], 2);
    expect(show().userData.unPlayedItemCount, 5);
    expect(show().nextUp?.id, 's1e1');
    expect(server.requests, ['nextup', 'nextup']);
  });

  inClock('a favourite leaves the counts alone', () async {
    await open();
    final updates = container.read(userDataUpdatesProvider.notifier);
    // As the app reads an answer without a count.
    updates.note('show', UserData.fromDto(const UserItemDataDto(key: '', isFavorite: true, played: false)));
    updates.note('s1e2', const UserData(isFavourite: true));
    expect(show().userData.isFavourite, isTrue);
    expect(show().userData.unPlayedItemCount, 5);
    expect(episode('s1e2').userData.isFavourite, isTrue);
    expect(server.requests, isEmpty);
  });

  inClock('a mark made while the page still loads is not undone by the older answer', () async {
    container.listen(seriesDetailsProvider('show'), (_, _) {});
    container.read(jellyApiProvider);
    server.holdEpisodes = Completer();
    final fetch = page().fetchDetails('show');
    await settled();
    container.read(userDataUpdatesProvider.notifier).note('s1e1', const UserData(played: true));
    server.holdEpisodes!.complete();
    await fetch;
    expect(episode('s1e1').userData.played, isTrue);
    expect(seasonCounts()[1], 1);
  });

  inClock('next up is an episode the page does not have: all of it is asked for', () async {
    await open();
    server
      ..episodes = [...server.episodes, 's2e3']
      ..next = 's2e3';
    await report(stop('s2e2'), 's2e2', _watched);
    expect(server.requests, contains('episodes'));
    expect(show().availableEpisodes, hasLength(6));
  });

  inClock('the socket down, or down since, and an old page are not current', () async {
    await open();
    expect(page().current, isTrue);
    now = now.add(const Duration(minutes: 31));
    expect(page().current, isFalse, reason: 'old');
    await page().fetchDetails('show');
    expect(page().current, isTrue);

    socket.turn(WebSocketConnectionState.disconnected);
    expect(page().current, isFalse, reason: 'socket down');
    await page().fetchDetails('show');
    expect(page().current, isFalse, reason: 'fetched without a socket');
    socket.turn(WebSocketConnectionState.connected);
    expect(page().current, isFalse, reason: 'what came meanwhile was missed');
    await page().fetchDetails('show');
    expect(page().current, isTrue);
  });

  group('casting', () {
    inClock('a page is not current while something is cast, nor for hours after it', () async {
      container.read(castProvider);
      await open();
      expect(page().current, isTrue);
      cast.turn(CastConnectionStatus.connecting);
      expect(page().current, isFalse);
      cast.turn(CastConnectionStatus.connected);
      await page().fetchDetails('show');
      expect(page().current, isFalse, reason: 'fetched, but the television plays on');
      cast.turn(CastConnectionStatus.idle);
      expect(page().current, isFalse, reason: 'cast since the fetch');
      await page().fetchDetails('show');
      expect(page().current, isFalse, reason: 'the television may have been left playing');
      now = now.add(kCastMayPlayOn + const Duration(minutes: 1));
      await page().fetchDetails('show');
      expect(page().current, isTrue);
    });

    inClock('nor when casting was first set up after the fetch', () async {
      await open();
      expect(page().current, isTrue);
      container.read(castProvider);
      expect(page().current, isFalse);
      await page().fetchDetails('show');
      expect(page().current, isTrue);
    });

    inClock('nothing is asked for by itself while casting', () async {
      container.read(castProvider);
      await open();
      final reported = stop('s1e1');
      cast.turn(CastConnectionStatus.connected);
      await report(reported, 's1e1', _watched);
      expect(server.requests, isEmpty);
    });

    inClock('a page does not set casting up', () async {
      await open();
      expect(page().current, isTrue);
      // ignore: deprecated_member_use
      expect(container.exists(castProvider), isFalse);
    });
  });

  inClock('a film marked while covered says so, and asks nothing', () async {
    final subscription = container.listen(movieDetailsProvider('film'), (_, _) {});
    final film = container.read(movieDetailsProvider('film').notifier);
    await film.fetchDetails(
      ItemBaseModel.fromBaseDto(const BaseItemDto(id: 'film', name: 'A film', type: BaseItemKind.movie), null),
    );
    server.requests.clear();
    subscription.pause();
    final updates = container.read(userDataUpdatesProvider.notifier);
    updates.note('film', const UserData(played: true));
    updates.note('another', const UserData(played: true));
    subscription.resume();
    expect(container.read(movieDetailsProvider('film'))?.userData.played, isTrue);
    expect(film.current, isTrue);
    expect(server.requests, isEmpty);
  });
}
