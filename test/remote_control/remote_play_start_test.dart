// Another Jellyfin app plays a list from one of its items on, in the version
// and with the tracks it picked: the playback here starts at that item, in
// that version, with those tracks - and the items before it stay queued.

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/providers/remote_control/remote_commands.dart';
import 'package:chudder/providers/remote_control/remote_play_runner.dart';
import 'package:chudder/providers/service_provider.dart';

AudioStreamModel _audio(int index) => AudioStreamModel(
  displayTitle: 'Track $index',
  name: '',
  codec: 'ac3',
  isDefault: false,
  isExternal: false,
  index: index,
  language: 'eng',
  channelLayout: '5.1',
  sampleRate: 48000,
  channels: 6,
  bitRate: 448000,
  bitDepth: null,
  profile: null,
  spatialFormat: null,
);

VersionStreamModel _version(int index, String id, List<int> audio) => VersionStreamModel(
  name: id,
  index: index,
  id: id,
  defaultAudioStreamIndex: audio.first,
  defaultSubStreamIndex: -1,
  videoStreams: const [],
  audioStreams: [for (final track in audio) _audio(track)],
  subStreams: const [],
);

MovieModel _movie(String id, {bool versions = true}) => MovieModel(
  originalTitle: id,
  premiereDate: DateTime(2000),
  sortName: id,
  status: '',
  name: id,
  id: id,
  overview: const OverviewModel(),
  userData: const UserData(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  parentImages: null,
  mediaStreams: MediaStreamsModel(
    versionStreamIndex: 0,
    defaultAudioStreamIndex: versions ? 1 : null,
    defaultSubStreamIndex: -1,
    versionStreams: versions
        ? [
            _version(0, 'hd', [1, 2]),
            _version(1, 'uhd', [3, 4]),
          ]
        : const [],
  ),
  canDownload: null,
  canDelete: null,
);

/// Lists come without versions, as the server gives them; an item by itself
/// comes whole.
class _Service implements JellyService {
  final alone = <String>[];
  bool fails = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final named = invocation.namedArguments;
    switch (invocation.memberName) {
      case #usersUserIdItemsItemIdGet:
        final id = named[#itemId] as String;
        alone.add(id);
        if (fails) return Future<Response<ItemBaseModel>>.error(StateError('gone'));
        return Future.value(Response<ItemBaseModel>(http.Response('', 200), _movie(id)));
      case #itemsGet:
        final items = [for (final id in named[#ids] as List<String>) _movie(id, versions: false)];
        return Future.value(Response(http.Response('', 200), ServerQueryResult(items: items)));
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  final films = <ItemBaseModel>[_movie('a'), _movie('b'), _movie('c')];

  test('starts at its start index with the whole list kept', () {
    final start = remotePlayStart(
      films,
      const RemotePlay(mode: RemotePlayMode.now, itemIds: ['a', 'b', 'c'], startIndex: 1),
    );
    expect(start.items.map((item) => item.id), ['a', 'b', 'c']);
    expect(start.index, 1);
  });

  test('the version it picked plays, with its track numbers meaning that version\'s tracks', () {
    final start = remotePlayStart(
      films,
      const RemotePlay(
        mode: RemotePlayMode.now,
        itemIds: ['a', 'b', 'c'],
        startIndex: 2,
        mediaSourceId: 'uhd',
        audioStreamIndex: 4,
        subtitleStreamIndex: -1,
      ),
    );
    expect(start.choiceApplied, isTrue);
    final streams = start.items[2].streamModel!;
    expect(streams.currentVersionStream?.id, 'uhd');
    expect(streams.defaultAudioStreamIndex, 4);
    expect(streams.defaultSubStreamIndex, -1);
    expect(streams.pickedByHand, isTrue, reason: 'remembered languages do not go over it');
    expect(start.items[0].streamModel?.currentVersionStream?.id, 'hd', reason: 'only the item it starts at');
  });

  test('a track the version does not have is left to the version\'s own default', () {
    final start = remotePlayStart(
      films,
      const RemotePlay(mode: RemotePlayMode.now, itemIds: ['a'], mediaSourceId: 'uhd', audioStreamIndex: 1),
    );
    final streams = start.items.first.streamModel!;
    expect(streams.currentVersionStream?.id, 'uhd');
    expect(streams.defaultAudioStreamIndex, 3);
  });

  test('the item a list starts at is fetched whole, so the version asked for can be found', () async {
    final service = _Service();
    const play = RemotePlay(mode: RemotePlayMode.now, itemIds: ['a', 'b', 'c'], startIndex: 1, mediaSourceId: 'uhd');
    final items = await remotePlayItems(service, play.itemIds, startId: play.startId);
    expect(items.map((item) => item.id), ['a', 'b', 'c']);
    expect(service.alone, ['b']);
    final start = remotePlayStart(items, play);
    expect(start.choiceApplied, isTrue);
    expect(start.items[1].streamModel!.currentVersionStream?.id, 'uhd');

    service.fails = true;
    expect(await remotePlayItems(service, play.itemIds, startId: play.startId), hasLength(3), reason: 'the list then');
  });

  test('an item without versions to choose from has its tracks switched once it plays instead', () {
    final start = remotePlayStart([
      _movie('a', versions: false),
    ], const RemotePlay(mode: RemotePlayMode.now, itemIds: ['a'], audioStreamIndex: 2));
    expect(start.choiceApplied, isFalse);
  });
}
