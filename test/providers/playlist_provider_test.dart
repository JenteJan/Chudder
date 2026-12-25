import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/playlist_provider.dart';

import 'details_other/fake_jelly_service.dart';

class _Service extends FakeJellyService {
  @override
  Future<Response<dynamic>> playlistsPlaylistIdItemsPost({String? playlistId, List<String>? ids}) async =>
      Response(http.Response('', 204), null);
}

/// The playlists, and which of them hold an item. Building the list - which
/// the music sidebar does every time it is built - asked for the items of
/// every playlist at once, with no item to look for.
void main() {
  late FakeJellyService service;
  late ProviderContainer container;

  setUp(() {
    service = _Service();
    container = fakeContainer(service);
  });

  tearDown(() => container.dispose());

  Iterable<FakeCall> lookups() => service.named('playlistsPlaylistIdItemsGet');

  /// Answers everything asked until nothing more is: [playlists] playlists,
  /// no collections, list3 holding the song and list5 unreadable. Returns
  /// the most lookups that were out at once.
  Future<int> answerAll(int playlists) async {
    var mostOpen = 0;
    var quiet = 0;
    while (quiet < 3) {
      await Future<void>.delayed(Duration.zero);
      final open = service.calls.where((call) => !call.completer.isCompleted).toList();
      if (open.isEmpty) {
        quiet++;
        continue;
      }
      quiet = 0;
      final openLookups = open.where((call) => call.member == 'playlistsPlaylistIdItemsGet').length;
      if (openLookups > mostOpen) mostOpen = openLookups;
      for (final call in open) {
        if (call.member == 'usersUserIdItemsGet') {
          final kinds = call.arg<List<BaseItemKind>>('includeItemTypes') ?? const [];
          call.completer.complete(
            okResponse(
              BaseItemDtoQueryResult(
                items: [
                  if (kinds.contains(BaseItemKind.playlist))
                    for (var i = 0; i < playlists; i++)
                      BaseItemDto(id: 'list$i', name: 'List $i', type: BaseItemKind.playlist),
                ],
              ),
            ),
          );
        } else if (call.member == 'playlistsPlaylistIdItemsGet') {
          final id = call.arg<String>('playlistId');
          if (id == 'list5') {
            call.completer.completeError(Exception('server error'));
          } else {
            call.completer.complete(queryResult([if (id == 'list3') fakeItem('song', BaseItemKind.audio)]));
          }
        }
      }
    }
    return mostOpen;
  }

  Map<String?, bool?> membership() => {
    for (final entry in container.read(playlistProvider).collections.entries) entry.key.id: entry.value,
  };

  test('the list alone asks for the playlists, and for nothing in them', () async {
    container.listen(playlistProvider, (_, _) {});
    await answerAll(12);

    expect(membership().keys, [for (var i = 0; i < 12; i++) 'list$i']);
    expect(container.read(playlistProvider).isLoading, isFalse);
    expect(lookups(), isEmpty);
  });

  test('which hold an item is asked a few at a time, and one that fails is unknown', () async {
    container.listen(playlistProvider, (_, _) {});
    final opened = container.read(playlistProvider.notifier).setItems([fakeItem('song', BaseItemKind.audio)]);
    final mostOpen = await answerAll(12);
    await opened;

    expect(mostOpen, lessThanOrEqualTo(6));
    expect(lookups(), hasLength(12));
    expect(membership()['list3'], isTrue);
    expect(membership()['list5'], isNull);
    expect(membership()['list0'], isFalse);
    expect(container.read(playlistProvider).isLoading, isFalse);
  });

  test('the dialog opening asks for the playlists once, its refresh again', () async {
    Iterable<FakeCall> listings() => service.named('usersUserIdItemsGet').where(
          (call) => call.arg<List<BaseItemKind>>('includeItemTypes')?.contains(BaseItemKind.playlist) ?? false,
        );
    container.listen(playlistProvider, (_, _) {});
    final notifier = container.read(playlistProvider.notifier);
    final opened = notifier.setItems([fakeItem('song', BaseItemKind.audio)]);
    expect(listings(), hasLength(1));
    // One from before the refresh does not know what it is asked to find.
    final refreshed = notifier.setItems([fakeItem('song', BaseItemKind.audio)], refresh: true);
    expect(listings(), hasLength(2));
    await answerAll(4);
    await opened;
    await refreshed;
    expect(membership()['list3'], isTrue);
    expect(container.read(playlistProvider).isLoading, isFalse);
  });

  test('the dialog opened again takes what is known; its refresh asks again', () async {
    container.listen(playlistProvider, (_, _) {});
    final notifier = container.read(playlistProvider.notifier);
    final first = notifier.setItems([fakeItem('song', BaseItemKind.audio)]);
    await answerAll(4);
    await first;
    expect(lookups(), hasLength(4));

    final again = notifier.setItems([fakeItem('song', BaseItemKind.audio)]);
    await answerAll(4);
    await again;
    expect(lookups(), hasLength(4));
    expect(membership()['list3'], isTrue);

    final refreshed = notifier.setItems([fakeItem('song', BaseItemKind.audio)], refresh: true);
    await answerAll(4);
    await refreshed;
    expect(lookups(), hasLength(8));
  });

  test('closed while it looks, it writes nothing and throws nothing', () async {
    final subscription = container.listen(playlistProvider, (_, _) {});
    final opened = container.read(playlistProvider.notifier).setItems([fakeItem('song', BaseItemKind.audio)]);
    await Future<void>.delayed(Duration.zero);
    subscription.close();
    await answerAll(8);
    await opened;
  });

  test('ticking a playlist reads that playlist again, and nothing else', () async {
    container.listen(playlistProvider, (_, _) {});
    final notifier = container.read(playlistProvider.notifier);
    final opened = notifier.setItems([fakeItem('song', BaseItemKind.audio)]);
    await answerAll(12);
    await opened;
    final asked = service.calls.length;

    final playlist = container.read(playlistProvider).collections.keys.firstWhere((list) => list.id == 'list3');
    final change = notifier.addToPlaylist(playlist: playlist);
    await answerAll(12);
    expect((await change).isSuccessful, isTrue);
    expect(service.calls.skip(asked).map((call) => call.arg<String>('playlistId')), ['list3']);
    expect(membership()['list3'], isTrue);
    expect(membership()['list0'], isFalse);
  });
}
