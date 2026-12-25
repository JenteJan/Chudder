// Hundreds of titles at once: the ids are in the address of a request, which
// a server takes up to 8 KB of, so they go in groups - in their order, and no
// further than the first that fails.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';

import 'dpad/dpad_fakes.dart';

class _Service extends JellyService {
  _Service(Ref ref, this.raw) : super(ref, raw);
  final JellyfinOpenApi raw;
  @override
  JellyfinOpenApi get api => raw;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <http.Request>[];
  int? failsAt;
  late ProviderContainer container;
  late JellyService service;

  setUp(() {
    asked.clear();
    failsAt = null;
    container = ProviderContainer(overrides: [userProvider.overrideWith(AdminUser.new)]);
    final client = MockClient((request) async {
      asked.add(request);
      if (request.url.toString().length > 8000) return http.Response('', 414);
      if (asked.length == failsAt) return http.Response('', 500);
      final creates = request.method == 'POST' && request.url.pathSegments.length == 1;
      return creates
          ? http.Response(jsonEncode({'Id': 'new'}), 200, headers: {'content-type': 'application/json'})
          : http.Response('', 204);
    });
    service = container.read(Provider((ref) => _Service(
          ref,
          JellyfinOpenApi.create(
            baseUrl: Uri.parse('http://server'),
            httpClient: client,
            converter: const FladderJsonConverter(),
          ),
        )));
  });

  tearDown(() => container.dispose());

  final ids = [for (var i = 0; i < 450; i++) '$i'.padLeft(32, '0')];

  List<String> sent([String name = 'ids']) => [
        for (final request in asked)
          for (final value in request.url.queryParametersAll[name] ?? const <String>[]) ...value.split(','),
      ];

  test('added to a playlist, in order', () async {
    final response = await service.playlistsPlaylistIdItemsPost(playlistId: 'list', ids: ids);
    expect(response.isSuccessful, isTrue);
    expect(sent(), ids);
    expect(asked, hasLength(5));
  });

  test('added to a collection, and taken out of both', () async {
    expect((await service.collectionsCollectionIdItemsPost(collectionId: 'set', ids: ids)).isSuccessful, isTrue);
    expect(sent(), ids);
    asked.clear();
    expect((await service.collectionsCollectionIdItemsDelete(collectionId: 'set', ids: ids)).isSuccessful, isTrue);
    expect(sent(), ids);
    asked.clear();
    expect((await service.playlistsPlaylistIdItemsDelete(playlistId: 'list', entryIds: ids)).isSuccessful, isTrue);
    expect(sent('entryIds'), ids);
  });

  test('a new playlist and a new collection hold them all', () async {
    final playlist = await service.playlistsPost(name: 'New', ids: ids, body: null);
    expect((playlist.isSuccessful, (playlist.body as PlaylistCreationResult).id), (true, 'new'));
    expect(asked.map((request) => request.url.path).toSet(), {'/Playlists', '/Playlists/new/Items'});
    expect(sent(), ids);
    asked.clear();
    final collection = await service.collectionsPost(name: 'New', ids: ids);
    expect((collection.isSuccessful, (collection.body as CollectionCreationResult).id), (true, 'new'));
    expect(asked.map((request) => request.url.path).toSet(), {'/Collections', '/Collections/new/Items'});
    expect(sent(), ids);
  });

  test('one group that fails is said, and nothing goes after it', () async {
    failsAt = 2;
    final response = await service.playlistsPlaylistIdItemsPost(playlistId: 'list', ids: ids);
    expect(response.statusCode, 500);
    expect(asked, hasLength(2));
  });

  test('a few are one request, as they were', () async {
    await service.playlistsPlaylistIdItemsPost(playlistId: 'list', ids: ids.take(3).toList());
    expect(asked, hasLength(1));
    expect(sent(), ids.take(3));
  });
}
