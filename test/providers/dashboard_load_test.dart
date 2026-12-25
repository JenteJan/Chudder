import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:chopper/chopper.dart';
import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/jellyfin/row_item_fields.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/hidden_series_provider.dart';
import 'package:chudder/providers/items/item_prefetch_provider.dart';
import 'package:chudder/providers/library_changes_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settled_offline_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/views_provider.dart';

final _refProvider = Provider<Ref>((ref) => ref);

/// Counts how often what is in it is looked at.
class _Counted extends ListBase<ItemBaseModel> {
  _Counted(this._items);
  final List<ItemBaseModel> _items;
  int reads = 0;

  @override
  int get length => _items.length;
  @override
  set length(int value) => _items.length = value;
  @override
  ItemBaseModel operator [](int index) {
    reads++;
    return _items[index];
  }

  @override
  void operator []=(int index, ItemBaseModel value) => _items[index] = value;
}

/// Every request the home dashboard sends, in the order it went out, each held
/// until the test answers it.
class _FakeService extends JellyService {
  _FakeService(Ref ref)
    : super(
        ref,
        JellyfinOpenApi.create(
          baseUrl: Uri.parse('http://server.invalid'),
          httpClient: MockClient((_) => playDates?.future ?? Future.value(http.Response('', 503))),
        ),
      );

  /// What is not answered by name below: when the episodes were played.
  /// Refused, unless a test holds it here.
  static Completer<http.Response>? playDates;

  final sent = <String>[];
  final _pending = <String, List<Completer<Object?>>>{};

  Future<T> _hold<T>(String name) {
    sent.add(name);
    final completer = Completer<Object?>();
    _pending.putIfAbsent(name, () => []).add(completer);
    return completer.future.then((value) => value as T);
  }

  /// Answers the oldest unanswered request called [name].
  void answer(String name, Object? value) {
    final waiting = _pending[name];
    if (waiting == null || waiting.isEmpty) throw StateError('nothing waiting for $name (sent: $sent)');
    waiting.removeAt(0).complete(value);
  }

  void answerAll(String name, Object? value) {
    while (_pending[name]?.isNotEmpty == true) {
      answer(name, value);
    }
  }

  /// The oldest unanswered request called [name], to be answered by the test
  /// when it likes.
  Completer<Object?> takeBack(String name) => _pending[name]!.removeAt(0);

  int count(String name) => sent.where((request) => request == name).length;

  static Response<T> ok<T>(T body) => Response<T>(http.Response('', 200), body);

  @override
  Future<Response<UserDto>> usersMeGet() => _hold('me');

  @override
  Future<Response<bool>> quickConnectEnabled() async => ok(false);

  @override
  Future<Response<ServerConfiguration>> systemConfigurationGet() async => ok(const ServerConfiguration());

  @override
  Future<Response<UserSettings>> getCustomConfig() async => ok(UserSettings());

  @override
  Future<Response<BaseItemDtoQueryResult>> usersUserIdViewsGet({
    bool? includeExternalContent,
    List<CollectionType>? presetViews,
    bool? includeHidden,
  }) =>
      _hold('views');

  @override
  Future<Response<List<BaseItemDto>>> usersUserIdItemsLatestGet({
    String? parentId,
    List<ItemFields>? fields,
    List<BaseItemKind>? includeItemTypes,
    bool? isPlayed,
    bool? enableImages,
    int? imageTypeLimit,
    List<ImageType>? enableImageTypes,
    bool? enableUserData,
    int? limit,
    bool? groupItems,
  }) {
    latestFields.add(fields ?? const []);
    latestOf.add(parentId);
    return _hold('latest');
  }

  final latestFields = <List<ItemFields>>[];
  final latestOf = <String?>[];
  final resumeFields = <List<ItemFields>>[];

  @override
  Future<Response<BaseItemDtoQueryResult>> usersUserIdItemsResumeGet({
    int? startIndex,
    int? limit,
    String? searchTerm,
    String? parentId,
    List<ItemFields>? fields,
    List<MediaType>? mediaTypes,
    bool? enableUserData,
    bool? enableTotalRecordCount,
    List<ImageType>? enableImageTypes,
    List<BaseItemKind>? excludeItemTypes,
    List<BaseItemKind>? includeItemTypes,
  }) {
    resumeFields.add(fields ?? const []);
    return _hold('resume-${mediaTypes!.single.value}');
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
  }) =>
      _hold('nextup');

  @override
  Future<Response<BaseItemDtoQueryResult>> genresGet({
    String? parentId,
    List<ItemSortBy>? sortBy,
    List<SortOrder>? sortOrder,
    List<BaseItemKind>? includeItemTypes,
  }) =>
      _hold('genres');

  @override
  Future<Response<BaseItemDtoQueryResult>> liveTvChannelsGet({int? limit}) => _hold('channels');

  @override
  Future<Response<BaseItemDtoQueryResult>> liveTvChannelPrograms({
    required List<String> channelIds,
    DateTime? minStartDate,
    DateTime? maxStartDate,
    DateTime? minEndDate,
    DateTime? maxEndDate,
  }) => _hold('programmes');

  @override
  Future<Response<List<RecommendationDto>>> moviesRecommendationsGet({
    String? parentId,
    List<ItemFields>? fields,
    int? categoryLimit,
    int? itemLimit,
  }) =>
      _hold('recommendations');
}

class _FakeJellyApi extends JellyApi {
  _FakeJellyApi(this.onBuild);

  final void Function(_FakeService service) onBuild;

  @override
  JellyService build() {
    final service = _FakeService(ref);
    onBuild(service);
    return service;
  }
}

class _SignedIn extends User {
  @override
  AccountModel? build() => AccountModel(
        name: 'someone',
        id: 'user',
        avatar: '',
        lastUsed: DateTime(2026),
        credentials: CredentialsModel(),
      );
}

class _Connectivity extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.mobile;

  void set(ConnectionState next) => state = next;
}

/// What is downloaded: nothing, unless a test puts something here.
List<ItemBaseModel> _downloaded = const [];

class _NoDownloads extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoDownloads() : super(SyncSettingsModel());

  @override
  Future<List<ItemBaseModel>> allDownloadedItems({Set<FladderItemType>? types}) async => _downloaded;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The cards whose page was readied ahead.
class _Readied extends ItemPrefetch {
  _Readied(super.ref);

  static final ids = <String>[];

  @override
  void prefetch(ItemBaseModel? item) => ids.add(item!.id);
}

class _NoUserDataUpdates extends UserDataUpdatesNotifier {
  _NoUserDataUpdates(super.ref);
}

final _emptyItems = _FakeService.ok(const BaseItemDtoQueryResult(items: []));

Response<BaseItemDtoQueryResult> _libraries(List<(String, CollectionType)> libraries) => _FakeService.ok(
      BaseItemDtoQueryResult(
        items: [
          for (final (id, type) in libraries) BaseItemDto(id: id, name: id, collectionType: type),
        ],
      ),
    );

void main() {
  late ProviderContainer container;
  late _FakeService api;
  late SharedPreferences preferences;

  setUp(() async {
    _downloaded = const [];
    _FakeService.playDates = null;
    _Readied.ids.clear();
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      jellyApiProvider.overrideWith(() => _FakeJellyApi((service) => api = service)),
      userProvider.overrideWith(_SignedIn.new),
      connectivityStatusProvider.overrideWith(_Connectivity.new),
      userDataUpdatesProvider.overrideWith(_NoUserDataUpdates.new),
      syncProvider.overrideWith((ref) => _NoDownloads()),
      itemPrefetchProvider.overrideWith(_Readied.new),
    ]);
    container.read(jellyApiProvider);
  });

  tearDown(() => container.dispose());

  /// What the dashboard does when it loads.
  Future<void> refresh() => container.read(dashboardProvider.notifier).refresh();

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('Continue and Next up go out with the library list, not behind the account and every Latest row', () async {
    final done = refresh();
    await settle();

    expect(api.sent, containsAll(['me', 'views', 'nextup', 'resume-Video', 'resume-Audio', 'resume-Book']));
    expect(api.count('latest'), 0);
    expect(api.count('genres') + api.count('recommendations'), 0);

    api.answer('views', _libraries([('films', CollectionType.movies)]));
    await settle();
    // Latest goes out as soon as the libraries are known; the rows under it
    // wait for the account, which carries the order of the libraries.
    expect(api.count('latest'), 1);
    expect(api.count('recommendations'), 0);

    api.answer('me', _FakeService.ok(const UserDto(id: 'user', name: 'someone')));
    await settle();
    expect(api.count('genres'), 1);
    expect(api.count('recommendations'), 1);

    api.answer('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    await done;

    expect(container.read(viewsProvider).dashboardViews.map((view) => view.id), ['films']);
    // One of each and no more.
    expect(api.count('views'), 1);
    expect(api.count('nextup'), 1);
    expect(api.count('resume-Video'), 1);
  });

  test('the home shell and the dashboard asking for the first load get one load between them', () async {
    final fromShell = refresh();
    await settle();
    final fromDashboard = refresh();
    await settle();
    expect(api.count('me'), 1);
    expect(api.count('views'), 1);
    expect(api.count('nextup'), 1);

    api.answer('views', _libraries([('films', CollectionType.movies)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    await Future.wait([fromShell, fromDashboard]);
  });

  test('the rows to carry on with do not wait for the live TV channels', () async {
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('films', CollectionType.movies), ('tv', CollectionType.livetv)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    expect(api.count('channels'), 1);
    expect(container.read(dashboardProvider).continueLoaded, isFalse);

    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    // The channels are still on their way.
    await done;
    expect(container.read(dashboardProvider).continueLoaded, isTrue);

    api.answer('channels', _emptyItems);
    await settle();
    expect(container.read(dashboardProvider).activePrograms, isEmpty);
  });

  test('the row to carry on with does not wait for a slow list of play dates, and takes its order when it comes', () async {
    final dates = _FakeService.playDates = Completer<http.Response>();
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('shows', CollectionType.tvshows), ('films', CollectionType.movies)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    api.answer(
      'resume-Video',
      _FakeService.ok(
        BaseItemDtoQueryResult(
          items: [
            BaseItemDto(
              id: 'film',
              name: 'film',
              type: BaseItemKind.movie,
              userData: UserItemDataDto(
                playbackPositionTicks: 1000,
                playedPercentage: 20,
                lastPlayedDate: DateTime.utc(2026, 12, 10),
              ),
            ),
          ],
        ),
      ),
    );
    api.answerAll('resume-Audio', _emptyItems);
    api.answerAll('resume-Book', _emptyItems);
    BaseItemDto episode(String show) =>
        BaseItemDto(id: '$show-2', name: '$show 2', type: BaseItemKind.episode, seriesId: show, seriesName: show);
    api.answer('nextup', _FakeService.ok(BaseItemDtoQueryResult(items: [episode('old'), episode('new')])));
    await done;

    List<String> row() => container.read(dashboardProvider).continueWatching.map((item) => item.id).toList();
    expect(row(), unorderedEquals(['film', 'old-2', 'new-2']));
    expect(container.read(dashboardProvider).continueLoaded, isTrue);
    // What the first cards open is on its way before anyone goes there.
    expect(_Readied.ids, unorderedEquals(['film', 'old-2', 'new-2']));

    dates.complete(
      http.Response(
        '{"Items": ['
        '{"Id": "new-1", "SeriesId": "new", "UserData": {"LastPlayedDate": "2026-12-20T00:00:00Z"}},'
        '{"Id": "old-1", "SeriesId": "old", "UserData": {"LastPlayedDate": "2026-12-01T00:00:00Z"}}]}',
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(row(), ['new-2', 'film', 'old-2']);
  });

  test('what is on live TV follows the clock without asking, until the programmes run out', () async {
    final start = DateTime.now();
    BaseItemDto programme(String id, int from, int until) => BaseItemDto(
      id: id,
      name: id,
      channelId: 'one',
      type: BaseItemKind.program,
      startDate: start.add(Duration(minutes: from)),
      endDate: start.add(Duration(minutes: until)),
    );
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('tv', CollectionType.livetv)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answerAll(name, _emptyItems);
    }
    await done;
    final news = programme('news', -10, 20);
    api.answer(
      'channels',
      _FakeService.ok(
        BaseItemDtoQueryResult(
          items: [BaseItemDto(id: 'one', name: 'One', type: BaseItemKind.tvchannel, currentProgram: news)],
        ),
      ),
    );
    await settle();
    api.answer(
      'programmes',
      _FakeService.ok(BaseItemDtoQueryResult(items: [news, programme('film', 20, 110), programme('late', 110, 170)])),
    );
    await settle();

    // The guide's own, once a session, among them.
    final channels = api.count('channels');
    final dashboard = container.read(dashboardProvider.notifier);
    String? onAt(int minutes) => withClock(Clock.fixed(start.add(Duration(minutes: minutes))), () {
      dashboard.keepLiveTvCurrent();
      return (container.read(dashboardProvider).activePrograms.single as ChannelModel).currentProgram?.name;
    });
    expect(onAt(1), 'news');
    expect(onAt(21), 'film');
    expect(onAt(111), 'late');
    expect(api.count('channels'), channels);
    expect(api.count('programmes'), 1);

    onAt(121);
    expect(api.count('channels'), channels + 1, reason: 'past what was asked for');
    onAt(122);
    expect(api.count('channels'), channels + 1, reason: 'no sooner again than Home used to ask');
    onAt(123);
    expect(api.count('channels'), channels + 2);
  });

  test('a failed fetch still lets the rows under it show', () async {
    final dashboard = container.read(dashboardProvider.notifier);
    final fetch = dashboard.fetchNextUpAndResume();
    await settle();
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book']) {
      api.answer(name, _emptyItems);
    }
    api._pending['nextup']!.removeAt(0).completeError(StateError('server error'));
    await expectLater(fetch, throwsStateError);
    expect(container.read(dashboardProvider).continueLoaded, isTrue);
  });

  test('rows of MediaStreams are not asked for twice', () async {
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('films', CollectionType.movies)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    await done;

    for (final fields in [...api.latestFields, ...api.resumeFields]) {
      expect(fields, contains(ItemFields.mediasources));
      expect(fields, isNot(contains(ItemFields.mediastreams)));
    }
  });

  test('every list of items asks for streams once, through the shared row fields', () {
    expect(rowItemFields(), contains(ItemFields.mediasources));
    expect(rowItemFields([ItemFields.genres]), isNot(contains(ItemFields.mediastreams)));
    expect(rowItemFields([ItemFields.overview]).where((f) => f == ItemFields.overview), hasLength(1));

    // No request anywhere asks for MediaStreams beside MediaSources, but for
    // downloads (kept whole on disk) and the next-up episode a show page
    // opens on (it reads every field the details page would).
    const allowed = {'sync_provider.dart', 'series_next_up_provider.dart'};
    final both = RegExp(r'\[[^\[\]]*ItemFields\.mediastreams[^\[\]]*\]');
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (!name.endsWith('.dart') || name.contains('swagger') || allowed.contains(name)) continue;
      for (final match in both.allMatches(file.readAsStringSync())) {
        if (match.group(0)!.contains('ItemFields.mediasources')) offenders.add(file.path);
      }
    }
    expect(offenders, isEmpty);
  });

  test('the first probe moving mobile to ethernet does not start a fetch of its own', () async {
    container.read(dashboardProvider.notifier);
    (container.read(connectivityStatusProvider.notifier) as _Connectivity).set(ConnectionState.ethernet);
    await settle();
    (container.read(connectivityStatusProvider.notifier) as _Connectivity).set(ConnectionState.wifi);
    await settle();
    expect(api.sent, isEmpty);
  });

  test('a caller that arrives while a fetch is under way shares it instead of being turned away', () async {
    final dashboard = container.read(dashboardProvider.notifier);
    final first = dashboard.fetchNextUpAndResume();
    final second = dashboard.fetchNextUpAndResume();
    await settle();
    expect(api.count('nextup'), 1);

    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    await Future.wait([first, second]);

    // And once it is done, the next one really fetches.
    unawaited(dashboard.fetchNextUpAndResume());
    await settle();
    expect(api.count('nextup'), 2);
  });

  test('a kind of row the libraries do not have is dropped, not written', () async {
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('shows', CollectionType.tvshows)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    api.answerAll('genres', _emptyItems);
    api.answer('resume-Video', _emptyItems);
    api.answer('nextup', _emptyItems);
    // Audio was asked for before the libraries were known; its failure is not
    // this dashboard's problem any more.
    api._pending['resume-Audio']!.removeAt(0).completeError(StateError('no music here'));
    api.answer('resume-Book', _emptyItems);
    await done;
  });

  test('coming back online before the libraries are known fetches the rows again once they are', () async {
    // One service for the whole test, as in the app: this one goes on over
    // several turns of the event loop, and nothing else holds on to it.
    container.listen(jellyApiProvider, (_, _) {});
    // A cold start offline: no libraries known, and nothing remembered.
    final connectivity = container.read(connectivityStatusProvider.notifier) as _Connectivity;
    connectivity.set(ConnectionState.offline);
    final dashboard = container.read(dashboardProvider.notifier);

    connectivity.set(ConnectionState.wifi);
    await settle();
    expect(api.count('nextup'), 1);
    expect(api.count('views'), 0);

    // The dashboard's own refresh a moment later shares the fetch under way.
    final done = dashboard.refresh();
    await settle();
    expect(api.count('nextup'), 1);

    final film = _FakeService.ok(const BaseItemDtoQueryResult(items: [
      BaseItemDto(id: 'film', name: 'film', type: BaseItemKind.movie),
    ]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book']) {
      api.answer(name, name == 'resume-Video' ? film : _emptyItems);
    }
    api.answer('nextup', _emptyItems);
    await settle();
    // Written for no libraries at all, so without the film.
    expect(container.read(dashboardProvider).continueWatching, isEmpty);

    api.answer('views', _libraries([('films', CollectionType.movies)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    await settle();

    // The libraries call for a Resume row, so the rows go out again.
    expect(api.count('nextup'), 2);
    expect(api.count('resume-Video'), 2);
    api.answer('resume-Video', film);
    api.answer('nextup', _emptyItems);
    await done;
    await settle();

    final home = container.read(dashboardProvider);
    expect(home.resumeVideo.map((item) => item.id), ['film']);
    expect(home.continueWatching.map((item) => item.id), ['film']);
  });

  test('rows are not fetched again when the libraries they were built for are written', () async {
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('films', CollectionType.movies)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    await done;
    await settle();
    expect(api.count('nextup'), 1);
  });

  test('a failure of a row that is shown still fails the fetch, and the next fetch still runs', () async {
    final dashboard = container.read(dashboardProvider.notifier);
    final fetch = dashboard.fetchNextUpAndResume();
    await settle();
    api._pending['nextup']!.removeAt(0).completeError(StateError('server gone'));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book']) {
      api.answer(name, _emptyItems);
    }
    await expectLater(fetch, throwsStateError);

    unawaited(dashboard.fetchNextUpAndResume());
    await settle();
    expect(api.count('nextup'), 2);
  });

  test('a show hidden from Next up stays out of the rows, and leaves rows already up at once', () async {
    container.read(hiddenSeriesProvider.notifier).hide('hidden-show', 'Hidden');
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('shows', CollectionType.tvshows)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book']) {
      api.answer(name, _emptyItems);
    }
    BaseItemDto episode(String show) =>
        BaseItemDto(id: '$show-1', name: '$show 1', type: BaseItemKind.episode, seriesId: show, seriesName: show);
    api.answer(
      'nextup',
      _FakeService.ok(BaseItemDtoQueryResult(items: [episode('hidden-show'), episode('other-show')])),
    );
    await done;
    final dashboard = container.read(dashboardProvider);
    expect(dashboard.nextUp.map((item) => item.id), ['other-show-1']);
    expect(dashboard.continueWatching.map((item) => item.id), ['other-show-1']);

    container.read(hiddenSeriesProvider.notifier).hide('other-show', 'Other');
    await settle();
    expect(container.read(dashboardProvider).nextUp, isEmpty);
    expect(container.read(dashboardProvider).continueWatching, isEmpty);
  });

  group('a row that was up stays up', () {
    final film = _FakeService.ok(
      const BaseItemDtoQueryResult(
        items: [
          BaseItemDto(
            id: 'film',
            name: 'film',
            type: BaseItemKind.movie,
            userData: UserItemDataDto(playbackPositionTicks: 1000, playedPercentage: 20),
          ),
        ],
      ),
    );
    final episode = _FakeService.ok(
      const BaseItemDtoQueryResult(
        items: [BaseItemDto(id: 'episode', name: 'episode', type: BaseItemKind.episode, seriesId: 'show')],
      ),
    );
    Response<T> refused<T>(int status) => Response<T>(http.Response('', status), null);

    List<String> row() => container.read(dashboardProvider).continueWatching.map((item) => item.id).toList();

    /// Answers one round of the rows to carry on with.
    void answerRows({Object? video, Object? nextUp}) {
      api.answer('resume-Video', video ?? film);
      api.answerAll('resume-Audio', _emptyItems);
      api.answerAll('resume-Book', _emptyItems);
      api.answer('nextup', nextUp ?? episode);
    }

    /// The dashboard as it first loads: a film part-way and a next episode.
    Future<void> load() async {
      final done = refresh();
      await settle();
      api.answer('views', _libraries([('films', CollectionType.movies), ('shows', CollectionType.tvshows)]));
      api.answer('me', _FakeService.ok(const UserDto(id: 'user', name: 'someone')));
      await settle();
      api.answerAll('latest', _FakeService.ok(const [BaseItemDto(id: 'new', name: 'new', type: BaseItemKind.movie)]));
      answerRows();
      await done;
      expect(row(), containsAll(['film', 'episode']));
    }

    for (final status in [500, 502, 503, 401]) {
      test('a refresh answered with $status keeps the row', () async {
        container.listen(jellyApiProvider, (_, _) {});
        await load();
        final fetch = container.read(dashboardProvider.notifier).fetchNextUpAndResume();
        await settle();
        answerRows(nextUp: refused<BaseItemDtoQueryResult>(status));
        await expectLater(fetch, throwsA(isA<ChopperHttpException>()));
        expect(row(), containsAll(['film', 'episode']));

        // And the next good answer is written as usual.
        final again = container.read(dashboardProvider.notifier).fetchNextUpAndResume();
        await settle();
        answerRows(nextUp: _emptyItems);
        await again;
        expect(row(), ['film']);
      });
    }

    test('one refused resume list does not empty the row', () async {
      container.listen(jellyApiProvider, (_, _) {});
      await load();
      final fetch = container.read(dashboardProvider.notifier).fetchNextUpAndResume();
      await settle();
      answerRows(video: refused<BaseItemDtoQueryResult>(500));
      await expectLater(fetch, throwsA(isA<ChopperHttpException>()));
      expect(container.read(dashboardProvider).resumeVideo.map((item) => item.id), ['film']);
      expect(row(), containsAll(['film', 'episode']));
    });

    test('an empty answer from the server does empty it', () async {
      container.listen(jellyApiProvider, (_, _) {});
      await load();
      final fetch = container.read(dashboardProvider.notifier).fetchNextUpAndResume();
      await settle();
      answerRows(video: _emptyItems, nextUp: _emptyItems);
      await fetch;
      expect(row(), isEmpty);
    });

    test('an older answer landing after a newer one is dropped', () async {
      container.listen(jellyApiProvider, (_, _) {});
      await load();
      final dashboard = container.read(dashboardProvider.notifier);
      final older = dashboard.fetchNextUpAndResume();
      await settle();
      // Something changed what the server will answer: asked again.
      final newer = dashboard.refetchContinue();
      await settle();
      expect(api.count('nextup'), 3);

      // The newer one comes back first and says the film is done...
      final pendingNextUp = api._pending['nextup']!;
      final pendingVideo = api._pending['resume-Video']!;
      pendingVideo.removeAt(1).complete(_emptyItems);
      pendingNextUp.removeAt(1).complete(episode);
      api.answerAll('resume-Audio', _emptyItems);
      api.answerAll('resume-Book', _emptyItems);
      await newer;
      expect(row(), ['episode']);

      // ...and the older one, still saying it is not, is not written over it.
      pendingVideo.removeAt(0).complete(film);
      pendingNextUp.removeAt(0).complete(episode);
      await older;
      expect(row(), ['episode']);
    });

    test('idle refreshes every two minutes keep the row through a refused one', () {
      fakeAsync((clock) {
        container.listen(jellyApiProvider, (_, _) {});
        load();
        clock.elapse(const Duration(milliseconds: 10));
        expect(row(), containsAll(['film', 'episode']));

        // The dashboard's own tick, as on a Home nobody is touching.
        final dashboard = container.read(dashboardProvider.notifier);
        final failures = <Object>[];
        final tick = Timer.periodic(const Duration(seconds: 120), (_) {
          dashboard.fetchNextUpAndResume().catchError(failures.add);
        });
        final answers = [
          episode,
          refused<BaseItemDtoQueryResult>(500),
          episode,
          refused<BaseItemDtoQueryResult>(503),
          episode,
        ];
        for (final answer in answers) {
          clock.elapse(const Duration(seconds: 120));
          answerRows(nextUp: answer);
          clock.elapse(const Duration(milliseconds: 10));
          expect(row(), containsAll(['film', 'episode']), reason: 'after a tick answered with ${answer.statusCode}');
        }
        tick.cancel();
        expect(failures, hasLength(2));
      });
    });

    test('two seconds offline change nothing on screen, and ask once on the way back', () {
      fakeAsync((clock) {
        container.listen(jellyApiProvider, (_, _) {});
        container.listen(settledOfflineProvider, (_, _) {});
        load();
        clock.elapse(const Duration(milliseconds: 10));
        expect(row(), containsAll(['film', 'episode']));
        final latest = container.read(viewsProvider).dashboardViews.expand((view) => view.recentlyAdded).length;

        final connectivity = container.read(connectivityStatusProvider.notifier) as _Connectivity;
        connectivity.set(ConnectionState.offline);
        clock.elapse(const Duration(seconds: 1));
        // An idle refresh in the middle of it: nothing to ask, nothing lost.
        container.read(dashboardProvider.notifier).refresh();
        clock.elapse(const Duration(seconds: 1));
        expect(container.read(settledOfflineProvider), isFalse);
        expect(row(), containsAll(['film', 'episode']));
        expect(container.read(viewsProvider).dashboardViews.expand((view) => view.recentlyAdded), hasLength(latest));
        expect(api.count('nextup'), 1);

        connectivity.set(ConnectionState.wifi);
        clock.elapse(const Duration(milliseconds: 10));
        expect(row(), containsAll(['film', 'episode']));
        expect(api.count('nextup'), 2);
        answerRows();
        clock.elapse(kOfflineLayoutDelay * 2);
        expect(container.read(settledOfflineProvider), isFalse);
        expect(row(), containsAll(['film', 'episode']));
      });
    });

    test('fifteen seconds offline show the downloads, and online the server rows are back at once', () {
      fakeAsync((clock) {
        container.listen(jellyApiProvider, (_, _) {});
        container.listen(settledOfflineProvider, (_, _) {});
        load();
        clock.elapse(const Duration(milliseconds: 10));

        final connectivity = container.read(connectivityStatusProvider.notifier) as _Connectivity;
        connectivity.set(ConnectionState.offline);
        clock.elapse(kOfflineLayoutDelay - const Duration(milliseconds: 1));
        expect(row(), containsAll(['film', 'episode']));
        clock.elapse(const Duration(seconds: 5));
        expect(container.read(settledOfflineProvider), isTrue);
        // Nothing downloaded here.
        expect(row(), isEmpty);

        connectivity.set(ConnectionState.wifi);
        expect(container.read(settledOfflineProvider), isFalse);
        expect(row(), containsAll(['film', 'episode']), reason: 'before the server has answered');
        clock.elapse(const Duration(milliseconds: 10));
        expect(api.count('nextup'), 2);
        answerRows(nextUp: _emptyItems);
        clock.elapse(const Duration(milliseconds: 10));
        expect(row(), ['film']);
      });
    });

    test('a start with no server shows the downloads at once, without waiting out the delay', () {
      fakeAsync((clock) {
        _downloaded = [
          ItemBaseModel.fromBaseDto(
            const BaseItemDto(
              id: 'downloaded',
              name: 'downloaded',
              type: BaseItemKind.movie,
              userData: UserItemDataDto(playbackPositionTicks: 1000, playedPercentage: 30),
            ),
            null,
          ),
        ];
        container.listen(jellyApiProvider, (_, _) {});
        final dashboard = container.read(dashboardProvider.notifier);
        // The first load goes out while the state is still the start's "mobile".
        dashboard.refresh();
        clock.elapse(const Duration(milliseconds: 10));
        (container.read(connectivityStatusProvider.notifier) as _Connectivity).set(ConnectionState.offline);
        clock.elapse(const Duration(milliseconds: 10));
        expect(container.read(settledOfflineProvider), isFalse);
        expect(row(), ['downloaded']);
        expect(container.read(dashboardProvider).continueLoaded, isTrue);
      });
    });

    test('read first while offline, the delay starts then rather than counting as over', () {
      fakeAsync((clock) {
        (container.read(connectivityStatusProvider.notifier) as _Connectivity).set(ConnectionState.offline);
        expect(container.read(settledOfflineProvider), isFalse);
        clock.elapse(kOfflineLayoutDelay - const Duration(milliseconds: 1));
        expect(container.read(settledOfflineProvider), isFalse);
        clock.elapse(const Duration(milliseconds: 2));
        expect(container.read(settledOfflineProvider), isTrue);
      });
    });

    test('a blip in the middle of a library fetch does not write its empty answers', () async {
      container.listen(jellyApiProvider, (_, _) {});
      container.listen(settledOfflineProvider, (_, _) {});
      await load();
      final before = [
        for (final view in container.read(viewsProvider).dashboardViews)
          for (final item in view.recentlyAdded) item.id,
      ];
      final connectivity = container.read(connectivityStatusProvider.notifier) as _Connectivity;

      final fetch = container.read(viewsProvider.notifier).fetchViews();
      await settle();
      connectivity.set(ConnectionState.offline);
      // What it asks for during the blip comes back as nothing.
      api.answer('views', _libraries([('films', CollectionType.movies), ('shows', CollectionType.tvshows)]));
      api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
      connectivity.set(ConnectionState.wifi);
      api.answerAll('resume-Video', film);
      api.answerAll('resume-Audio', _emptyItems);
      api.answerAll('resume-Book', _emptyItems);
      api.answerAll('nextup', episode);
      await fetch;
      expect([
        for (final view in container.read(viewsProvider).dashboardViews)
          for (final item in view.recentlyAdded) item.id,
      ], before);
    });

    test('a moment online in the middle of a long time offline puts the rows back, and offline again keeps them for the delay', () {
      fakeAsync((clock) {
        container.listen(jellyApiProvider, (_, _) {});
        container.listen(settledOfflineProvider, (_, _) {});
        load();
        clock.elapse(const Duration(milliseconds: 10));
        final connectivity = container.read(connectivityStatusProvider.notifier) as _Connectivity;

        connectivity.set(ConnectionState.offline);
        clock.elapse(const Duration(seconds: 15));
        expect(row(), isEmpty);

        connectivity.set(ConnectionState.wifi);
        expect(row(), containsAll(['film', 'episode']));
        clock.elapse(const Duration(seconds: 1));
        connectivity.set(ConnectionState.offline);
        clock.elapse(const Duration(seconds: 5));
        expect(row(), containsAll(['film', 'episode']));
        clock.elapse(const Duration(seconds: 6));
        expect(row(), isEmpty);

        connectivity.set(ConnectionState.wifi);
        expect(row(), containsAll(['film', 'episode']));
      });
    });

    test('rows put back on reconnecting stay when the fetch after it is refused', () {
      fakeAsync((clock) {
        container.listen(jellyApiProvider, (_, _) {});
        container.listen(settledOfflineProvider, (_, _) {});
        load();
        clock.elapse(const Duration(milliseconds: 10));
        final connectivity = container.read(connectivityStatusProvider.notifier) as _Connectivity;
        connectivity.set(ConnectionState.offline);
        clock.elapse(const Duration(seconds: 15));
        expect(row(), isEmpty);

        connectivity.set(ConnectionState.wifi);
        clock.elapse(const Duration(milliseconds: 10));
        // The server still starting up.
        answerRows(nextUp: refused<BaseItemDtoQueryResult>(503));
        clock.elapse(const Duration(milliseconds: 10));
        expect(row(), containsAll(['film', 'episode']));
      });
    });

    test('the library list answered with an error keeps the Latest rows', () async {
      container.listen(jellyApiProvider, (_, _) {});
      await load();
      List<String> latest() => [
        for (final view in container.read(viewsProvider).dashboardViews)
          for (final item in view.recentlyAdded) item.id,
      ];
      expect(latest(), isNotEmpty);
      final before = latest();

      final fetch = container.read(viewsProvider.notifier).fetchViews();
      await settle();
      api.answerAll('latest', refused<List<BaseItemDto>>(500));
      api.answer('views', refused<BaseItemDtoQueryResult>(502));
      await fetch;
      expect(latest(), before);

      // A Latest row refused on its own keeps the rows as well.
      final second = container.read(viewsProvider.notifier).fetchViews();
      await settle();
      api.answer('views', _libraries([('films', CollectionType.movies), ('shows', CollectionType.tvshows)]));
      await settle();
      api.answerAll('latest', refused<List<BaseItemDto>>(500));
      await second;
      expect(latest(), before);
      expect(container.read(viewsProvider.notifier).lastFetchAnswered, isFalse);
    });

    test('one library whose Latest row is refused does not keep the others from theirs', () async {
      container.listen(jellyApiProvider, (_, _) {});
      final views = container.read(viewsProvider.notifier);
      Map<String, List<String>> latest() => {
        for (final view in container.read(viewsProvider).dashboardViews)
          view.id: [for (final item in view.recentlyAdded) item.id],
      };
      List<BaseItemDto> film(String id) => [BaseItemDto(id: id, name: id, type: BaseItemKind.movie)];
      final libraries = _libraries([('films', CollectionType.movies), ('docs', CollectionType.movies)]);

      // On the very first load as well: the others are there.
      final first = views.fetchViews();
      await settle();
      api.answer('views', libraries);
      await settle();
      api.answer('latest', refused<List<BaseItemDto>>(500));
      api.answer('latest', _FakeService.ok(film('a')));
      await first;
      expect(latest(), {
        'films': <String>[],
        'docs': ['a'],
      });

      final second = views.fetchViews();
      await settle();
      api.answer('latest', _FakeService.ok(film('b')));
      api.answer('latest', refused<List<BaseItemDto>>(500));
      api.answer('views', libraries);
      await second;
      expect(latest(), {
        'films': ['b'],
        'docs': ['a'],
      });
      expect(views.lastFetchAnswered, isFalse);
    });
  });

  group('a change in the libraries', () {
    final twoFilms = [
      for (final id in ['old', 'older']) BaseItemDto(id: id, name: id, type: BaseItemKind.movie),
    ];

    Future<ViewsNotifier> load() async {
      container.listen(jellyApiProvider, (_, _) {});
      final views = container.read(viewsProvider.notifier);
      final fetch = views.fetchViews();
      await settle();
      api.answer('views', _libraries([('films', CollectionType.movies), ('docs', CollectionType.movies)]));
      await settle();
      api.answer('latest', _FakeService.ok([twoFilms.first]));
      api.answer('latest', _FakeService.ok([twoFilms.last]));
      await fetch;
      api.sent.clear();
      api.latestOf.clear();
      return views;
    }

    Map<String, List<String>> rows() => {
      for (final view in container.read(viewsProvider).dashboardViews)
        view.id: [for (final item in view.recentlyAdded) item.id],
    };

    test('asks for the Latest row of the library it is in, and leaves the others as they are', () async {
      final views = await load();
      final docs = container.read(viewsProvider).dashboardViews.last;
      final fetch = views.fetchLatestFor(const LibraryChange(added: {'new'}, collectionFolders: {'films'}));
      await settle();
      expect(api.sent, ['latest']);
      expect(api.latestOf, ['films']);
      api.answer('latest', _FakeService.ok([const BaseItemDto(id: 'new', name: 'new', type: BaseItemKind.movie)]));
      await fetch;
      expect(rows(), {
        'films': ['new'],
        'docs': ['older'],
      });
      expect(identical(container.read(viewsProvider).dashboardViews.last, docs), isTrue);
      expect(views.lastFetchAnswered, isTrue);
    });

    test('asks for the row holding something it changed as well', () async {
      final views = await load();
      final fetch = views.fetchLatestFor(
        const LibraryChange(added: {'new'}, updated: {'older'}, collectionFolders: {'films'}),
      );
      await settle();
      expect(api.latestOf, ['films', 'docs']);
      api.answerAll('latest', _FakeService.ok(twoFilms));
      await fetch;
    });

    for (final (what, change) in const [
      ('that is too large to say', LibraryChange.everything()),
      ('that names no library', LibraryChange(added: {'new'})),
      ('in a library not known here', LibraryChange(added: {'new'}, collectionFolders: {'films', 'fresh'})),
      ('of a library itself', LibraryChange(updated: {'docs'}, collectionFolders: {'films'})),
    ]) {
      test('$what asks for all of it', () async {
        final views = await load();
        final fetch = views.fetchLatestFor(change);
        await settle();
        expect(api.count('views'), 1);
        expect(api.latestOf, ['films', 'docs']);
        api.answer('views', _libraries([('films', CollectionType.movies), ('docs', CollectionType.movies)]));
        api.answerAll('latest', _FakeService.ok(twoFilms));
        await fetch;
      });
    }

    test('that is refused keeps the row, and Home knows it is behind', () async {
      final views = await load();
      final fetch = views.fetchLatestFor(const LibraryChange(added: {'new'}, collectionFolders: {'films'}));
      await settle();
      api.answer('latest', Response<List<BaseItemDto>>(http.Response('', 503), null));
      await fetch;
      expect(rows()['films'], ['old']);
      expect(views.lastFetchAnswered, isFalse);
    });

    test('answered after a newer fetch of everything is dropped', () async {
      final views = await load();
      final older = views.fetchLatestFor(const LibraryChange(added: {'new'}, collectionFolders: {'films'}));
      await settle();
      final newer = views.fetchViews();
      await settle();
      // The change's own request is the oldest; it is answered last here by
      // holding it back.
      final held = api.takeBack('latest');
      api.answer('views', _libraries([('films', CollectionType.movies), ('docs', CollectionType.movies)]));
      await settle();
      api.answer('latest', _FakeService.ok([const BaseItemDto(id: 'newest', name: 'n', type: BaseItemKind.movie)]));
      api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
      await newer;
      held.complete(_FakeService.ok([const BaseItemDto(id: 'new', name: 'new', type: BaseItemKind.movie)]));
      await older;
      expect(rows()['films'], ['newest']);
    });
  });

  group('the libraries of last time', () {
    const key = 'dashboardLibraries..user';
    final noAccount = Response<UserDto>(http.Response('', 500), null);

    test('are remembered once the list is back', () async {
      final done = refresh();
      await settle();
      api.answer('views', _libraries([('films', CollectionType.movies), ('shows', CollectionType.tvshows)]));
      api.answer('me', noAccount);
      await settle();
      api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
      for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
        api.answer(name, _emptyItems);
      }
      await done;
      expect(preferences.getString(key), '[{"id":"films","type":"movies"},{"id":"shows","type":"tvshows"}]');
    });

    test('have their rows asked for before the list comes back, and only once', () async {
      await preferences.setString(key, '[{"id":"films","type":"movies"}]');
      final done = refresh();
      await settle();

      expect(api.count('views'), 1);
      expect(api.count('latest'), 1);
      expect(api.count('genres'), 1);
      expect(api.count('recommendations'), 1);
      // Known to have no music and no books, so those are not asked for.
      expect(api.count('resume-Video'), 1);
      expect(api.count('resume-Audio'), 0);
      expect(api.count('resume-Book'), 0);

      api.answer('views', _libraries([('films', CollectionType.movies)]));
      api.answer('me', noAccount);
      await settle();
      expect(api.count('latest'), 1);
      expect(api.count('genres'), 1);
      expect(api.count('recommendations'), 1);

      api.answer('latest', _FakeService.ok(<BaseItemDto>[]));
      api.answer('resume-Video', _emptyItems);
      api.answer('nextup', _emptyItems);
      await done;
      expect(container.read(viewsProvider).dashboardViews.map((view) => view.id), ['films']);
    });

    test('that are no longer there are asked about again for what there is now', () async {
      await preferences.setString(key, '[{"id":"films","type":"movies"}]');
      final done = refresh();
      await settle();

      api.answer('views', _libraries([('shows', CollectionType.tvshows), ('books', CollectionType.books)]));
      api.answer('me', noAccount);
      await settle();
      // The shows and the books have their Latest rows asked for now; the
      // films' is left unanswered and unused.
      expect(api.count('latest'), 3);
      expect(api.count('genres'), 2);
      expect(api.count('recommendations'), 1);
      expect(api.count('resume-Book'), 1);

      api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
      api.answer('resume-Video', _emptyItems);
      api.answer('resume-Book', _emptyItems);
      api.answer('nextup', _emptyItems);
      await done;
      expect(container.read(viewsProvider).dashboardViews.map((view) => view.id), ['shows', 'books']);
      expect(preferences.getString(key), '[{"id":"shows","type":"tvshows"},{"id":"books","type":"books"}]');
    });
  });

  // Jellyfin 12 says nothing over a socket about what was just played, so a
  // film stopped a moment ago kept its old place until the next fetch.
  test('a film just stopped moves to the front of Continue watching at once', () async {
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('films', CollectionType.movies), ('shows', CollectionType.tvshows)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user', name: 'someone')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    BaseItemDto item(String id, BaseItemKind kind, DateTime played) => BaseItemDto(
          id: id,
          name: id,
          type: kind,
          seriesId: kind == BaseItemKind.episode ? 'show' : null,
          userData: UserItemDataDto(lastPlayedDate: played, playbackPositionTicks: 1000, playedPercentage: 20),
        );
    api.answer(
      'resume-Video',
      _FakeService.ok(BaseItemDtoQueryResult(items: [
        item('episode', BaseItemKind.episode, DateTime.utc(2026, 12, 3)),
        item('film', BaseItemKind.movie, DateTime.utc(2026, 12, 1)),
      ])),
    );
    for (final name in ['resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    await done;
    List<String> row() => container.read(dashboardProvider).continueWatching.map((item) => item.id).toList();
    expect(row(), ['episode', 'film']);

    final film = container.read(dashboardProvider).continueWatching.last;
    container.read(userDataUpdatesProvider.notifier).note(
          'film',
          film.userData.copyWith(lastPlayed: DateTime.now().toUtc(), progress: 60),
        );
    expect(row(), ['film', 'episode'], reason: 'the film just stopped waits for the next fetch');

    // Played to its end, it leaves the row.
    container.read(userDataUpdatesProvider.notifier).note(
          'film',
          film.userData.copyWith(lastPlayed: DateTime.now().toUtc(), progress: 0, played: true),
        );
    expect(row(), ['episode']);
  });

  test('a whole long show marked at once goes over the row once, not once for every episode', () {
    final notifier = container.read(dashboardProvider.notifier);
    ItemBaseModel item(String id) => ItemBaseModel.fromBaseDto(
          BaseItemDto(id: id, name: id, type: BaseItemKind.episode, seriesId: 'show'),
          container.read(_refProvider),
        );
    final nextUp = _Counted([item('next')]);
    // ignore: invalid_use_of_protected_member
    notifier.state = notifier.state.copyWith(resumeVideo: [item('0')], nextUp: nextUp);
    nextUp.reads = 0;

    final played = UserData(played: true, lastPlayed: DateTime.utc(2026, 12, 3));
    // ignore: invalid_use_of_protected_member
    container.read(userDataUpdatesProvider.notifier).state = UserDataUpdate({
      for (var i = 0; i < 1000; i++) '$i': played,
    });
    expect(container.read(dashboardProvider).continueWatching.map((item) => item.id), ['next']);
    expect(nextUp.reads, lessThan(50));
  });

  // The episode after the one just finished is the server's to name, and it
  // can only do so once it has the stop report: until then the rows waited
  // for a pull or a restart to show it.
  test('the rows are fetched again once the server has the stop, not before', () async {
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('shows', CollectionType.tvshows)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user', name: 'someone')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    await done;
    expect(api.count('nextup'), 1);

    final reported = Completer<void>();
    final episode = EpisodeModel.fromBaseDto(
      const BaseItemDto(id: 'episode', name: 'episode', type: BaseItemKind.episode, seriesId: 'show'),
      null,
    );
    container.read(playbackStoppedProvider.notifier).state = PlaybackStopped(episode, reported.future);
    await settle();
    expect(api.count('nextup'), 1, reason: 'the server does not know yet');

    reported.complete();
    await settle();
    expect(api.count('nextup'), 2);
    expect(api.count('resume-Video'), 2);
  });

  // The episode left the row at once, and the one after it came with the next
  // idle refresh, up to two minutes later.
  test('an episode marked as watched has the rows fetched again, once for a batch', () async {
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('shows', CollectionType.tvshows)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user', name: 'someone')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book']) {
      api.answer(name, _emptyItems);
    }
    api.answer(
      'nextup',
      _FakeService.ok(const BaseItemDtoQueryResult(items: [
        BaseItemDto(id: 'e2', name: 'e2', type: BaseItemKind.episode, seriesId: 'show'),
      ])),
    );
    await done;
    expect(api.count('nextup'), 1);

    final updates = container.read(userDataUpdatesProvider.notifier);
    updates.note('e2', const UserData(isFavourite: true));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(api.count('nextup'), 1, reason: 'a heart moves nothing');

    updates.note('e2', const UserData(played: true));
    updates.note('e3', const UserData(played: true));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(api.count('nextup'), 2);
  });

  // Music in a pocket, over mobile data: every song that ended had all of the
  // rows to carry on with fetched again.
  test('a song that ends leaves the rows alone, an episode marked meanwhile does not', () async {
    final done = refresh();
    await settle();
    api.answer('views', _libraries([('shows', CollectionType.tvshows)]));
    api.answer('me', _FakeService.ok(const UserDto(id: 'user', name: 'someone')));
    await settle();
    api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
    for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
      api.answer(name, _emptyItems);
    }
    await done;

    final songs = [
      for (final id in ['one', 'two'])
        AudioModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.audio, albumId: 'album'), null),
    ];
    container.read(playBackModel.notifier).state = DirectPlaybackModel(
      item: songs.last,
      media: const Media(url: 'two'),
      playbackQueue: PlaybackQueueState.fromQueue(songs, initialItemId: 'two'),
    );
    final updates = container.read(userDataUpdatesProvider.notifier);
    // ignore: invalid_use_of_protected_member
    updates.state = const UserDataUpdate({'one': UserData(played: true), 'album': UserData()});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(api.count('nextup'), 1);

    // ignore: invalid_use_of_protected_member
    updates.state = const UserDataUpdate({'two': UserData(played: true), 'episode': UserData(played: true)});
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(api.count('nextup'), 2);
  });

  group('browse rows that failed', () {
    final failed = Response<BaseItemDtoQueryResult>(http.Response('', 500), null);

    /// A first load whose genres the server failed at.
    Future<void> load() async {
      container.listen(jellyApiProvider, (_, _) {});
      final done = refresh();
      await settle();
      api.answer('views', _libraries([('films', CollectionType.movies)]));
      api.answer('me', _FakeService.ok(const UserDto(id: 'user')));
      await settle();
      api.answerAll('latest', _FakeService.ok(<BaseItemDto>[]));
      for (final name in ['resume-Video', 'resume-Audio', 'resume-Book', 'nextup']) {
        api.answer(name, _emptyItems);
      }
      await done;
      api.answer('genres', failed);
      api.answer('recommendations', _FakeService.ok(<RecommendationDto>[]));
      await settle();
      await settle();
    }

    test('are asked for again by the next refresh, and the ones that came are not', () async {
      await load();
      final again = container.read(dashboardProvider.notifier).fetchBrowseRows();
      await settle();
      expect(api.count('genres'), 2);
      expect(api.count('recommendations'), 1);
      api.answer('genres', _emptyItems);
      await again;

      await container.read(dashboardProvider.notifier).fetchBrowseRows();
      expect(api.count('genres'), 2);
    });

    test('are left alone once they have failed a few times over', () async {
      await load();
      for (var i = 0; i < 6; i++) {
        final again = container.read(dashboardProvider.notifier).fetchBrowseRows();
        await settle();
        api.answerAll('genres', failed);
        await again;
      }
      expect(api.count('genres'), 4);
    });
  });
}
