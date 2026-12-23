// How many requests opening a film or a show costs: the page joins what
// opening it already asked for, and the next-up episode fetched for this open
// counts as filled in - but not one kept from earlier, nor across a refresh.

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/items/item_prefetch_provider.dart';
import 'package:chudder/providers/items/movies_details_provider.dart';
import 'package:chudder/providers/items/series_details_provider.dart';
import 'package:chudder/providers/items/series_next_up_provider.dart';
import 'package:chudder/providers/items/shown_details_provider.dart';
import 'package:chudder/providers/related_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';

const _latency = Duration(milliseconds: 30);

Response<T> _ok<T>(T body) => Response<T>(http.Response('', 200), body);

class _Server extends JellyService {
  _Server(Ref ref) : super(ref, FakeJellyfinOpenApi());

  final List<String> requests = [];

  @override
  Future<Response<ItemBaseModel>> usersUserIdItemsItemIdGet({String? itemId}) async {
    requests.add('item $itemId');
    await Future<void>.delayed(_latency);
    final dto = switch (itemId) {
      'movie' => const BaseItemDto(id: 'movie', name: 'A film', type: BaseItemKind.movie),
      'show' => const BaseItemDto(id: 'show', name: 'A show', type: BaseItemKind.series),
      _ => BaseItemDto(id: itemId, name: 'An episode', type: BaseItemKind.episode, seriesId: 'show'),
    };
    return _ok(ItemBaseModel.fromBaseDto(dto, ref));
  }

  @override
  Future<Response<List<BaseItemDto>>> itemsItemIdSpecialFeaturesGet({required String itemId}) async {
    requests.add('special $itemId');
    await Future<void>.delayed(_latency);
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
    requests.add('nextup $seriesId ${fields?.contains(ItemFields.people)}');
    await Future<void>.delayed(_latency);
    return _ok(const BaseItemDtoQueryResult(items: [
      BaseItemDto(
        id: 'e2',
        name: 'Two',
        type: BaseItemKind.episode,
        seriesId: 'show',
        parentIndexNumber: 1,
        indexNumber: 2,
        people: [BaseItemPerson(name: 'A guest', id: 'p1', type: PersonKind.gueststar)],
      ),
    ]));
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
    requests.add('episodes $seriesId');
    await Future<void>.delayed(_latency);
    return _ok(BaseItemDtoQueryResult(items: [
      for (final index in [1, 2, 3])
        BaseItemDto(
          id: 'e$index',
          name: 'Episode $index',
          type: BaseItemKind.episode,
          seriesId: 'show',
          parentIndexNumber: 1,
          indexNumber: index,
        ),
    ]));
  }

  @override
  Future<Response<BaseItemDtoQueryResult>> showsSeriesIdSeasonsGet({
    required String? seriesId,
    bool? enableUserData,
    bool? isMissing,
    List<ItemFields>? fields,
  }) async {
    requests.add('seasons $seriesId');
    await Future<void>.delayed(_latency);
    return _ok(const BaseItemDtoQueryResult(items: [
      BaseItemDto(id: 's1', name: 'Season 1', type: BaseItemKind.season, seriesId: 'show', indexNumber: 1),
    ]));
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
  Future<Response<List<ItemBaseModel>>> relatedContent(String itemId) async {
    await Future<void>.delayed(_latency);
    return _ok(const <ItemBaseModel>[]);
  }
}

class _NoUpdates extends StateNotifier<UserDataUpdate?> implements UserDataUpdatesNotifier {
  _NoUpdates(this.ref) : super(null);
  @override
  final Ref ref;
  @override
  void note(String id, UserData data) {}
  void say(String id, UserData data) => state = UserDataUpdate({id: data});
}

MovieModel _moviePoster() => MovieModel(
      name: 'A film',
      id: 'movie',
      originalTitle: '',
      premiereDate: DateTime(2000),
      sortName: '',
      status: '',
      overview: const OverviewModel(),
      parentId: null,
      playlistId: null,
      images: null,
      childCount: null,
      primaryRatio: null,
      userData: const UserData(),
      parentImages: null,
      mediaStreams: MediaStreamsModel(versionStreams: const []),
      canDownload: false,
      canDelete: false,
    );

void main() {
  late _Server server;
  late ProviderContainer container;
  late _NoUpdates updates;

  setUp(() {
    container = ProviderContainer(overrides: [
      jellyApiProvider.overrideWith(() => _Api((ref) => server = _Server(ref))),
      relatedUtilityProvider.overrideWith(_Related.new),
      offlineStateProvider.overrideWithValue(false),
      userDataUpdatesProvider.overrideWith((ref) => updates = _NoUpdates(ref)),
    ]);
    // Held open, as the page would: the api provider is autoDispose.
    container.listen(jellyApiProvider, (_, _) {});
  });

  tearDown(() => container.dispose());

  test('a film opened from its card asks for itself once', () async {
    final poster = _moviePoster();
    final subscription = container.listen(movieDetailsProvider('movie'), (_, _) {});
    container.read(itemPrefetchProvider).prefetch(poster);

    await container.read(movieDetailsProvider('movie').notifier).fetchDetails(poster);

    expect(server.requests.where((request) => request == 'item movie'), hasLength(1));
    expect(container.read(movieDetailsProvider('movie'))?.name, 'A film');
    subscription.close();
  });

  test('a show opened from its card asks for itself once, and not again for its next-up episode', () async {
    final subscription = container.listen(seriesDetailsProvider('show'), (_, _) {});
    container.read(seriesNextUpProvider).prefetch('show');

    final notifier = container.read(seriesDetailsProvider('show').notifier);
    await notifier.fetchDetails('show');

    expect(server.requests.where((request) => request == 'item show'), hasLength(1));
    expect(server.requests, contains('nextup show true'));

    final show = container.read(seriesDetailsProvider('show'));
    expect(show?.availableEpisodes, hasLength(3));
    final nextUp = show!.availableEpisodes!.firstWhere((episode) => episode.id == 'e2');
    expect(nextUp.overview.people.map((person) => person.name), ['A guest']);

    // What the page does for the episode its header is on.
    expect(notifier.episodeStillFilling('e2'), isFalse);
    await notifier.ensureEpisodeDetails('e2');
    expect(server.requests.where((request) => request == 'item e2'), isEmpty);

    // Any other episode is still asked for.
    expect(notifier.episodeStillFilling('e3'), isTrue);
    await notifier.ensureEpisodeDetails('e3');
    expect(server.requests.where((request) => request == 'item e3'), hasLength(1));
    subscription.close();
  });

  // Default audio and subtitle tracks are remembered per user on the server,
  // and subtitles can be added: a next-up answer from earlier in the session
  // names the episode, but the page still asks for the episode itself.
  test('a next-up answer from a while before the page opened does not stand in for the episode', () async {
    final cache = container.read(seriesNextUpProvider);
    await cache.prefetch('show');
    expect(cache.of('show')?.id, 'e2');
    final later = DateTime.now().add(SeriesNextUpCache.freshFor + const Duration(seconds: 1));
    cache.now = () => later;

    final subscription = container.listen(seriesDetailsProvider('show'), (_, _) {});
    final notifier = container.read(seriesDetailsProvider('show').notifier);
    await notifier.fetchDetails('show');

    expect(notifier.episodeStillFilling('e2'), isTrue);
    await notifier.ensureEpisodeDetails('e2');
    expect(server.requests.where((request) => request == 'item e2'), hasLength(1));
    subscription.close();
  });

  test('a next-up answer from a moment before the page opened, a hover say, stands in for the episode', () async {
    await container.read(seriesNextUpProvider).prefetch('show');

    final subscription = container.listen(seriesDetailsProvider('show'), (_, _) {});
    final notifier = container.read(seriesDetailsProvider('show').notifier);
    // What the page's first build does before the fetch has got anywhere.
    final fetch = notifier.fetchDetails('show');
    await notifier.ensureEpisodeDetails('e2');
    await fetch;

    expect(notifier.episodeStillFilling('e2'), isFalse);
    expect(server.requests.where((request) => request == 'item e2'), isEmpty);
    subscription.close();
  });

  test('a refresh asks for the next-up episode again', () async {
    final subscription = container.listen(seriesDetailsProvider('show'), (_, _) {});
    container.read(seriesNextUpProvider).prefetch('show');
    final notifier = container.read(seriesDetailsProvider('show').notifier);
    await notifier.fetchDetails('show');
    await notifier.ensureEpisodeDetails('e2');
    expect(server.requests.where((request) => request == 'item e2'), isEmpty);

    // A pull, F5, or the player closing.
    await notifier.fetchDetails('show');
    expect(notifier.episodeStillFilling('e2'), isTrue);
    await notifier.ensureEpisodeDetails('e2');
    expect(server.requests.where((request) => request == 'item e2'), hasLength(1));
    // Filled in from that answer - whose episode has no guest cast in this
    // fake - not from the next-up copy the first fetch carried.
    final show = container.read(seriesDetailsProvider('show'));
    expect(notifier.episodeStillFilling('e2'), isFalse);
    expect(show!.availableEpisodes!.firstWhere((episode) => episode.id == 'e2').overview.people, isEmpty);
    subscription.close();
  });

  test('a show opened again has what its page showed last, less what was filled in for one episode', () async {
    final first = container.listen(seriesDetailsProvider('show'), (_, _) {});
    await container.read(seriesDetailsProvider('show').notifier).fetchDetails('show');
    first.close();
    await container.pump();

    updates.say('e1', const UserData(played: true));
    final shown = container.read(shownDetailsProvider).show('show');
    expect(shown?.availableEpisodes?.map((episode) => episode.id), ['e1', 'e2', 'e3']);
    expect(shown?.availableEpisodes?.map((episode) => episode.userData.played), [true, false, false]);
    expect(shown?.availableEpisodes?.expand((episode) => episode.overview.people), isEmpty);
    expect(shown?.selectedEpisode, isNull);

    // And the page asks again all the same.
    server.requests.clear();
    final second = container.listen(seriesDetailsProvider('show'), (_, _) {});
    await container.read(seriesDetailsProvider('show').notifier).fetchDetails('show', seed: shown);
    expect(server.requests, containsAll(['item show', 'episodes show', 'seasons show']));
    second.close();
  });

  test('a film opened again has it without the tracks picked on its page', () async {
    final subscription = container.listen(movieDetailsProvider('movie'), (_, _) {});
    final notifier = container.read(movieDetailsProvider('movie').notifier);
    await notifier.fetchDetails(_moviePoster());
    notifier.setMediaStreamHelper(MediaStreamsModel(defaultSubStreamIndex: 7, versionStreams: const []));
    await notifier.fetchDetails(_moviePoster());
    subscription.close();
    await container.pump();

    final shown = container.read(shownDetailsProvider).film('movie');
    expect(shown?.name, 'A film');
    expect(shown?.mediaStreams.pickedByHand, isFalse);
    expect(shown?.mediaStreams.defaultSubStreamIndex, isNot(7));
  });

  test('an album and an artist kept take in what was marked since, and only that', () {
    final kept = container.read(shownDetailsProvider);
    T model<T>(String id, BaseItemKind type) => ItemBaseModel.fromBaseDto(BaseItemDto(id: id, type: type), null) as T;
    final album = model<AlbumModel>('album', BaseItemKind.musicalbum);
    kept.keepAlbum(
      album.copyWith(tracks: [
        for (final id in ['t1', 't2']) model<AudioModel>(id, BaseItemKind.audio),
      ]),
    );
    kept.keepArtist(model<ArtistModel>('artist', BaseItemKind.musicartist).copyWith(albums: [album]));

    updates.say('t2', const UserData(isFavourite: true));
    updates.say('album', const UserData(isFavourite: true));
    expect(kept.album('album')?.tracks.map((track) => track.userData.isFavourite), [false, true]);
    expect(kept.album('album')?.userData.isFavourite, isTrue);
    expect(kept.artist('artist')?.albums.single.userData.isFavourite, isTrue);
    expect(kept.artist('artist')?.userData.isFavourite, isFalse);
  });
}
