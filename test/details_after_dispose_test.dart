// Leaving an album or an artist while its requests are out: the answers come
// back to a notifier the page took with it, and are dropped. Writing them in
// threw.

import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/album_model.dart';
import 'package:chudder/models/items/artist_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/items/album_details_provider.dart';
import 'package:chudder/providers/items/artist_details_provider.dart';
import 'package:chudder/providers/service_provider.dart';

/// Holds every request open until [answerAll].
class _SlowServer implements JellyService {
  final _held = <void Function()>[];

  Future<Response<T>> _hold<T>(T body) {
    final answer = Completer<Response<T>>();
    _held.add(() => answer.complete(Response<T>(http.Response('', 200), body)));
    return answer.future;
  }

  Future<void> answerAll() async {
    // Answering one can send out the next: keep going until nothing is held.
    while (_held.isNotEmpty) {
      final now = List.of(_held);
      _held.clear();
      for (final answer in now) {
        answer();
      }
      await Future<void>.delayed(Duration.zero);
    }
  }

  ItemBaseModel? item;

  @override
  dynamic noSuchMethod(Invocation invocation) => switch (invocation.memberName) {
    #usersUserIdItemsItemIdGet => _hold<ItemBaseModel>(item!),
    #itemsGet => _hold<ServerQueryResult>(ServerQueryResult(items: const [])),
    _ => super.noSuchMethod(invocation),
  };
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

AlbumModel _album() => const AlbumModel(
  name: 'Album',
  id: 'album',
  albumArtist: 'Someone',
  artistIds: ['artist'],
  overview: OverviewModel(),
  parentId: 'artist',
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: UserData(),
);

ArtistModel _artist() => const ArtistModel(
  name: 'Artist',
  id: 'artist',
  overview: OverviewModel(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  userData: UserData(),
);

void main() {
  late _SlowServer server;
  late ProviderContainer container;

  setUp(() {
    server = _SlowServer();
    container = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(server)),
        connectivityStatusProvider.overrideWith(_Online.new),
      ],
    );
  });

  test('an album left while it loads', () async {
    server.item = _album();
    // Kept alive the way the open page keeps it.
    container.listen(albumDetailsProvider('album'), (_, _) {});
    final loading = container.read(albumDetailsProvider('album').notifier).fetchDetails(_album());
    container.dispose();
    await server.answerAll();
    await expectLater(loading, completes);
  });

  test('an artist left while its rows load', () async {
    server.item = _artist();
    container.listen(artistDetailsProvider('artist'), (_, _) {});
    final notifier = container.read(artistDetailsProvider('artist').notifier);
    final loading = notifier.fetchDetails(_artist());
    // The artist arrives; then the rows are out when the page is left.
    await server.answerAll();
    await loading;
    final rows = [notifier.fetchAlbums(), notifier.fetchTracks(), notifier.fetchFavoriteTracks()];
    container.dispose();
    await server.answerAll();
    await expectLater(Future.wait(rows), completes);
  });
}
