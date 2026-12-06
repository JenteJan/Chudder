// Home's snapshot of last session's rows: whose it is, what a damaged or old
// one does, and how long a full one takes to read.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';

/// A server that never answers: whatever Home shows came from the snapshot.
class _SilentService extends JellyService {
  _SilentService(Ref ref) : super(ref, JellyfinOpenApi.create());

  static Future<T> _never<T>() => Completer<T>().future;

  static Response<T> _ok<T>(T body) =>
      Response<T>(http.Response('', 200), body);

  @override
  Future<Response<UserDto>> usersMeGet() => _never();

  @override
  Future<Response<bool>> quickConnectEnabled() async => _ok(false);

  @override
  Future<Response<ServerConfiguration>> systemConfigurationGet() async =>
      _ok(const ServerConfiguration());

  @override
  Future<Response<UserSettings>> getCustomConfig() async => _ok(UserSettings());

  @override
  Future<Response<BaseItemDtoQueryResult>> usersUserIdViewsGet({
    bool? includeExternalContent,
    List<CollectionType>? presetViews,
    bool? includeHidden,
  }) => _never();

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
  }) => _never();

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
  }) => _never();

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
  }) => _never();

  @override
  Future<Response<BaseItemDtoQueryResult>> genresGet({
    String? parentId,
    List<ItemSortBy>? sortBy,
    List<SortOrder>? sortOrder,
    List<BaseItemKind>? includeItemTypes,
  }) => _never();

  @override
  Future<Response<BaseItemDtoQueryResult>> liveTvChannelsGet({int? limit}) =>
      _never();

  @override
  Future<Response<List<RecommendationDto>>> moviesRecommendationsGet({
    String? parentId,
    List<ItemFields>? fields,
    int? categoryLimit,
    int? itemLimit,
  }) => _never();
}

class _SilentApi extends JellyApi {
  @override
  JellyService build() => _SilentService(ref);
}

AccountModel _account(String id) => AccountModel(
  name: id,
  id: id,
  avatar: '',
  lastUsed: DateTime(2026),
  credentials: CredentialsModel.internal(
    serverId: 'server',
    url: 'https://media.example.com',
    token: 'secret',
  ),
);

final _alex = _account('alex');
final _sam = _account('sam');

class _Accounts extends User {
  @override
  AccountModel? build() => _alex;

  void become(AccountModel account) => state = account;
}

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

class _NoUserDataUpdates extends UserDataUpdatesNotifier {
  _NoUserDataUpdates(super.ref);
}

/// An episode as Continue gets it from the server: pictures of its own and
/// its show's, the progress, the streams.
BaseItemDto _episode(int index) => BaseItemDto(
  id: 'episode-$index',
  name: 'The one where it all comes together, part $index',
  serverId: 'server',
  type: BaseItemKind.episode,
  mediaType: MediaType.video,
  seriesName: 'A Long Running Show ${index % 20}',
  seriesId: 'series-${index % 20}',
  seasonId: 'season-${index % 20}-${index % 6}',
  parentId: 'season-${index % 20}-${index % 6}',
  parentIndexNumber: index % 6 + 1,
  indexNumber: index % 12 + 1,
  overview: 'An overview of the kind the server sends, a paragraph long. ' * 6,
  premiereDate: DateTime(2024, 1 + index % 12, 1 + index % 28),
  dateCreated: DateTime(2026, 11, 1 + index % 28),
  runTimeTicks: 26000000000,
  officialRating: 'TV-14',
  communityRating: 8.1,
  productionYear: 2024,
  genres: const ['Drama', 'Comedy'],
  imageTags: {'Primary': 'tag$index', 'Thumb': 'thumb$index'},
  parentThumbItemId: 'series-${index % 20}',
  parentThumbImageTag: 'sthumb${index % 20}',
  seriesPrimaryImageTag: 'sprimary${index % 20}',
  parentLogoItemId: 'series-${index % 20}',
  parentLogoImageTag: 'slogo${index % 20}',
  parentBackdropItemId: 'series-${index % 20}',
  parentBackdropImageTags: ['sbackdrop${index % 20}'],
  imageBlurHashes: BaseItemDto$ImageBlurHashes(
    primary: {'tag$index': 'LEHV6nWB2yk8pyo0adR*.7kCMdnj'},
    thumb: {'thumb$index': 'L6PZfSi_.AyE_3t7t7R**0o#DgR4'},
    backdrop: {'sbackdrop${index % 20}': 'LKN]Rv%2Tw=w]~RBVZRi};RPxuwH'},
    logo: {'slogo${index % 20}': 'L5H2EC=PM+yV0g-mq.wG9c010J}I'},
  ),
  userData: UserItemDataDto(
    playbackPositionTicks: 1000000000 + index,
    playedPercentage: 30.0 + index % 50,
    played: false,
    isFavorite: index.isEven,
    playCount: 1,
    lastPlayedDate: DateTime(2026, 12, 1 + index % 5),
    key: 'episode-$index',
    itemId: 'episode-$index',
  ),
  mediaSources: [
    MediaSourceInfo(
      id: 'episode-$index',
      path: '/media/shows/A Long Running Show/Season 1/Episode $index.mkv',
      container: 'mkv',
      size: 1500000000,
      bitrate: 8000000,
      mediaStreams: [
        for (final (type, codec) in [
          (MediaStreamType.video, 'hevc'),
          (MediaStreamType.audio, 'eac3'),
          (MediaStreamType.audio, 'aac'),
          (MediaStreamType.subtitle, 'subrip'),
          (MediaStreamType.subtitle, 'subrip'),
        ])
          MediaStream(
            type: type,
            codec: codec,
            language: 'eng',
            displayTitle: 'English - ${codec.toUpperCase()} - Default',
            isDefault: true,
            isExternal: false,
            isForced: false,
            isHearingImpaired: false,
            isInterlaced: false,
            isTextSubtitleStream: type == MediaStreamType.subtitle,
            supportsExternalStream: false,
          ),
      ],
    ),
  ],
  people: [
    for (var person = 0; person < 12; person++)
      BaseItemPerson(
        id: 'person-$person',
        name: 'An Actor $person',
        role: 'A Part',
        type: PersonKind.actor,
      ),
  ],
);

BaseItemDto _library(String id, CollectionType type) => BaseItemDto(
  id: id,
  name: id,
  serverId: 'server',
  type: BaseItemKind.collectionfolder,
  collectionType: type,
  imageTags: const {'Primary': 'p1'},
  path: '/config/data/root/default/$id',
);

/// A snapshot file for [account] as Home writes it.
String _snapshotFile(
  AccountModel account, {
  required Map<String, List<String>> home,
  required Map<String, List<String>> latest,
  required List<BaseItemDto> items,
  int schema = kHomeSnapshotSchema,
}) {
  final body = StringBuffer()
    ..write(
      '{"schema":$schema,"owner":${jsonEncode(homeSnapshotOwner(account))},',
    )
    ..write(
      '"layout":${jsonEncode({
        'home': home,
        'views': {'all': latest.keys.toList(), 'dashboard': latest.keys.toList(), 'latest': latest},
      })},"items":{',
    );
  body.write(
    items
        .map(
          (item) =>
              '${jsonEncode(item.id)}:${HomeSnapshotStore.encodeItem(item)}',
        )
        .join(','),
  );
  body.write('},"savedAt":"2026-12-06T20:00:00.000Z"}');
  return body.toString();
}

File _fileOf(Directory folder, AccountModel account) =>
    File('${folder.path}/home-${homeSnapshotOwner(account)}.json');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  late ProviderContainer container;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('home_snapshot_');
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        jellyApiProvider.overrideWith(_SilentApi.new),
        userProvider.overrideWith(_Accounts.new),
        connectivityStatusProvider.overrideWith(_Online.new),
        userDataUpdatesProvider.overrideWith(_NoUserDataUpdates.new),
        homeSnapshotDirectoryProvider.overrideWithValue(Future.value(folder)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await folder.delete(recursive: true);
  });

  /// Opens Home and waits until its rows are last session's, or [timeout].
  Future<bool> openHome({Duration timeout = const Duration(seconds: 3)}) async {
    container.read(dashboardProvider.notifier).refresh().ignore();
    final until = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(until)) {
      if (container.read(dashboardProvider).fromSnapshot) return true;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return false;
  }

  final films = [for (var i = 0; i < 4; i++) _episode(i)];
  final library = _library('lib-shows', CollectionType.tvshows);

  Future<void> storeFor(AccountModel account) =>
      _fileOf(folder, account).writeAsString(
        _snapshotFile(
          account,
          home: {
            'continueWatching': ['episode-0', 'episode-1'],
            'nextUp': ['episode-2'],
          },
          latest: {
            'lib-shows': ['episode-3', 'episode-1'],
          },
          items: [...films, library],
        ),
      );

  test(
    'the account\'s own snapshot shows while the server is silent',
    () async {
      await storeFor(_alex);
      expect(await openHome(), isTrue);

      final home = container.read(dashboardProvider);
      expect(home.continueWatching.map((item) => item.id), [
        'episode-0',
        'episode-1',
      ]);
      expect(home.nextUp.map((item) => item.id), ['episode-2']);
      expect(
        home.continueLoaded,
        isTrue,
        reason: 'nothing under it waits for the server',
      );
      final views = container.read(viewsProvider);
      expect(views.loaded && views.fromSnapshot, isTrue);
      expect(views.dashboardViews.single.recentlyAdded.map((item) => item.id), [
        'episode-3',
        'episode-1',
      ]);
      expect(
        identical(
          home.continueWatching[1],
          views.dashboardViews.single.recentlyAdded[1],
        ),
        isTrue,
        reason: 'a thing in two rows is made once',
      );
    },
  );

  test('another account on the same device never sees it', () async {
    await storeFor(_alex);
    // Even under the other account's name: what the file says is whose.
    await _fileOf(folder, _alex).copy(_fileOf(folder, _sam).path);
    (container.read(userProvider.notifier) as _Accounts).become(_sam);

    expect(await openHome(timeout: const Duration(milliseconds: 600)), isFalse);
    expect(container.read(dashboardProvider).continueWatching, isEmpty);
    expect(container.read(viewsProvider).views, isEmpty);
  });

  test('switching accounts while the snapshot is read drops it', () async {
    await storeFor(_alex);
    container.read(dashboardProvider.notifier).refresh().ignore();
    // What signing in as another account does, before the file is read.
    (container.read(userProvider.notifier) as _Accounts).become(_sam);
    container.read(dashboardProvider.notifier).clear();
    container.read(viewsProvider.notifier).clear();

    expect(await openHome(timeout: const Duration(milliseconds: 600)), isFalse);
    expect(container.read(dashboardProvider).continueWatching, isEmpty);
    expect(container.read(viewsProvider).views, isEmpty);
  });

  for (final (name, content) in [
    ('not JSON', '{"schema":1,"owner":"server.alex","layout":{'),
    ('empty', ''),
    ('of an older version', null),
    (
      'of the wrong shape',
      '{"schema":1,"owner":"server.alex","layout":[1,2],"items":"none"}',
    ),
    (
      'with rows of the wrong shape',
      '{"schema":1,"owner":"server.alex","layout":{"home":{"nextUp":"x"}},"items":{"a":3}}',
    ),
  ]) {
    test('a snapshot that is $name is passed over', () async {
      await _fileOf(folder, _alex).writeAsString(
        content ??
            _snapshotFile(
              _alex,
              schema: 0,
              home: {
                'nextUp': ['episode-2'],
              },
              latest: const {},
              items: films,
            ),
      );
      expect(
        await openHome(timeout: const Duration(milliseconds: 600)),
        isFalse,
      );
      expect(container.read(dashboardProvider).nextUp, isEmpty);
      expect(
        container.read(dashboardProvider).continueLoaded,
        isFalse,
        reason: 'the page still waits for the server',
      );
    });
  }

  test('a full snapshot is small and read well before a server answers', () async {
    // A well-used account at the cap: Continue, Next up and the banner full,
    // six libraries' Latest rows, and the browse rows - every thing as heavy
    // as the server sends it.
    final items = [for (var i = 0; i < kHomeSnapshotMaxItems; i++) _episode(i)];
    final libraries = [
      for (var i = 0; i < 6; i++) _library('lib-$i', CollectionType.tvshows),
    ];
    List<String> ids(int from) => [
      for (var i = from; i < from + kHomeSnapshotRowItems; i++) 'episode-$i',
    ];
    final text = _snapshotFile(
      _alex,
      home: {
        'continueWatching': ids(0),
        'nextUp': ids(24),
        'resumeVideo': ids(0),
        'banner': ids(48).take(20).toList(),
      },
      latest: {for (var i = 0; i < 6; i++) 'lib-$i': ids(72 + i * 24)},
      items: [...items, ...libraries],
    );
    await _fileOf(folder, _alex).writeAsString(text);
    final serverSent = utf8
        .encode(jsonEncode([for (final item in items) item.toJson()]))
        .length;

    final watch = Stopwatch()..start();
    expect(await openHome(), isTrue);
    final readIn = watch.elapsedMilliseconds;
    final bytes = utf8.encode(text).length;
    // ignore: avoid_print
    print(
      'snapshot: ${(bytes / 1024).round()} KB for $kHomeSnapshotMaxItems things '
      '(the server sent ${(serverSent / 1024).round()} KB for them); on screen after $readIn ms',
    );

    expect(container.read(viewsProvider).dashboardViews, hasLength(6));
    expect(
      text,
      isNot(contains('/media/')),
      reason: 'where the server keeps its files stays there',
    );
    expect(text, isNot(contains('secret')), reason: 'no token');
    expect(text, isNot(contains('example.com')), reason: 'no address');
    expect(text, isNot(contains('/config/')));
    expect(
      bytes,
      lessThan(serverSent / 2),
      reason: 'no streams, people or paths',
    );
    expect(bytes, lessThan(800 * 1024));
    expect(
      readIn,
      lessThan(1500),
      reason:
          "read off the screen's thread; a debug test run, so generous - a release build is a fraction of it",
    );
  });
}
