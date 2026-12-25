// The rows of the music home: seven requests, of which the slowest used to
// decide when the first row appeared, and one refused took all of them along.
import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/music_dashboard_provider.dart';
import 'package:chudder/providers/service_provider.dart';

class _Service implements JellyService {
  final asked = <String, Completer<Response<ServerQueryResult>>>{};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (!invocation.memberName.toString().contains('itemsGet')) return super.noSuchMethod(invocation);
    final args = invocation.namedArguments;
    final kind = (args[#includeItemTypes] as List<BaseItemKind>).single.name;
    final sort = (args[#sortBy] as List<ItemSortBy>).first.name;
    final answer = Completer<Response<ServerQueryResult>>();
    asked['$kind $sort${args[#isFavorite] == true ? ' favourite' : ''}'] = answer;
    return answer.future;
  }
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

void main() {
  late _Service service;
  late ProviderContainer container;

  setUp(() {
    service = _Service();
    container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api(service))]);
    addTearDown(container.dispose);
  });

  MusicDashboardModel home() => container.read(musicDashboardProvider);

  Future<void> answer(String row, List<String> ids) {
    service.asked.remove(row)!.complete(
      Response(
        http.Response('', 200),
        ServerQueryResult(
          items: [
            for (final id in ids)
              ItemBaseModel.fromBaseDto(
                BaseItemDto(
                  id: id,
                  name: id,
                  type: BaseItemKind.values.firstWhere((kind) => kind.name == row.split(' ').first),
                ),
                container.read(Provider((ref) => ref)),
              ),
          ],
        ),
      ),
    );
    return pumpEventQueue();
  }

  Future<void> refuseTheRest() {
    for (final row in service.asked.values) {
      row.completeError(Exception('refused'));
    }
    service.asked.clear();
    return pumpEventQueue();
  }

  test('a row is there once the ones above it are, not after the slowest', () async {
    final fetch = container.read(musicDashboardProvider.notifier).fetchMusicHome();
    await pumpEventQueue();
    expect(service.asked, hasLength(7));

    // The second row waits for the first, or it would be pushed down by it.
    await answer('musicalbum datecreated', ['album']);
    expect(home().recentlyAddedAlbums, isEmpty);
    await answer('playlist datecreated', ['list']);
    expect(home().playlists.single.id, 'list');
    expect(home().recentlyAddedAlbums.single.id, 'album');
    expect(home().loading, isTrue);

    await refuseTheRest();
    await fetch;
    expect(home().loading, isFalse);
    expect(home().playlists.single.id, 'list');
  });

  test('a row that is refused stays as it was, and the others are renewed', () async {
    final notifier = container.read(musicDashboardProvider.notifier);
    final first = notifier.fetchMusicHome();
    await pumpEventQueue();
    await answer('playlist datecreated', ['old list']);
    await answer('musicalbum datecreated', ['old album']);
    await refuseTheRest();
    await first;

    final second = notifier.fetchMusicHome();
    await pumpEventQueue();
    await answer('musicalbum datecreated', ['new album']);
    await refuseTheRest();
    await second;
    expect(home().playlists.single.id, 'old list');
    expect(home().recentlyAddedAlbums.single.id, 'new album');
  });

  test('what an account asked for is not shown to the next one', () async {
    final notifier = container.read(musicDashboardProvider.notifier);
    final old = notifier.fetchMusicHome();
    await pumpEventQueue();
    notifier.clear();
    await answer('playlist datecreated', ['old list']);
    await refuseTheRest();
    await old;
    expect(home().playlists, isEmpty);
  });
}
