// Going on to another song of the queue: it is there without waiting for the
// server to hear that the one before it stopped, and the server still hears
// every stop and start in the order they happened.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/video_stream_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

AudioModel _song(String id) =>
    AudioModel.fromBaseDto(BaseItemDto(id: id, name: id, type: BaseItemKind.audio), null);

/// What the server is told, each held until the test lets it through.
class _Server {
  final told = <String>[];
  final _waiting = <Completer<void>>[];

  Future<void> tell(String what) {
    told.add(what);
    final answer = Completer<void>();
    _waiting.add(answer);
    return answer.future;
  }

  void answer({bool fail = false}) {
    final next = _waiting.removeAt(0);
    fail ? next.completeError(Exception('connection lost')) : next.complete();
  }
}

class _Model extends DirectPlaybackModel {
  _Model(this.server, AudioModel song, PlaybackQueueState queue)
    : super(
        item: song,
        media: Media(url: song.id),
        mediaStreams: MediaStreamsModel(versionStreams: const []),
        playbackQueue: queue,
      );

  final _Server server;

  @override
  _Model updatePlaybackQueue(PlaybackQueueState newQueue) => _Model(server, item as AudioModel, newQueue);

  @override
  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) async {
    await server.tell('start ${item.id}');
    return null;
  }

  @override
  Future<PlaybackModel?> playbackStopped(Duration position, Duration? totalDuration, Ref ref) async {
    await server.tell('stop ${item.id}');
    return null;
  }
}

class _Helper extends PlaybackModelHelper {
  _Helper(this.server, {required super.ref});

  final _Server server;

  @override
  Future<PlaybackModel?> createPlaybackModel(
    BuildContext? context,
    ItemBaseModel? item, {
    PlaybackModel? oldModel,
    List<ItemBaseModel>? libraryQueue,
    PlaybackQueueSource? queueSource,
    bool showPlaybackOptions = false,
    PlaybackType? forcedPlaybackType,
    Duration? startPosition,
    bool itemIsFresh = false,
    bool preferDownloaded = false,
    bool startAheadOfFullItem = false,
    bool openLiveStream = true,
  }) async => _Model(server, item! as AudioModel, const PlaybackQueueState());
}

class _NoApi extends JellyApi {
  @override
  JellyService build() => _NoService();
}

class _NoService implements JellyService {
  @override
  dynamic noSuchMethod(Invocation invocation) => switch (invocation.memberName) {
    #audioItemIdLyricsGet => Future.value(Response<LyricDto?>(http.Response('', 404), null)),
    _ => super.noSuchMethod(invocation),
  };
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = MediaControlsWrapper(ref: ref);
  }

  @override
  Future<void> init() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;
  late ProviderContainer container;
  final songs = ['a', 'b', 'c'].map(_song).toList();

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    MediaControlsWrapper.useSystemMediaSession = false;
    SharedPreferences.setMockInitialValues({});
    server = _Server();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        jellyApiProvider.overrideWith(_NoApi.new),
        videoPlayerProvider.overrideWith(_Player.new),
        playbackModelHelper.overrideWith((ref) => _Helper(server, ref: ref)),
      ],
    );
    container.read(playBackModel.notifier).state = _Model(
      server,
      songs.first,
      PlaybackQueueState.fromQueue(songs, initialItemId: 'a'),
    );
  });

  tearDown(() {
    container.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  String? playing() => container.read(playBackModel)?.item.id;

  Future<void> goTo(int song) async {
    unawaited(container.read(videoPlayerProvider).jumpToQueueItem(songs[song]));
    await pumpEventQueue();
  }

  test('the next song is there before the server knows the last one stopped', () async {
    await goTo(1);
    expect(playing(), 'b');
    expect(server.told, ['stop a']);
    server.answer();
    await pumpEventQueue();
    expect(server.told, ['stop a', 'start b']);
  });

  test('a stop waits for the start before it', () async {
    await goTo(1);
    server.answer();
    await pumpEventQueue();
    await goTo(2);
    expect(playing(), 'c');
    expect(server.told, ['stop a', 'start b']);
    server.answer();
    await pumpEventQueue();
    server.answer();
    await pumpEventQueue();
    expect(server.told, ['stop a', 'start b', 'stop b', 'start c']);
  });

  test('a song passed by before the server heard of it is not reported as playing', () async {
    await goTo(1);
    await goTo(2);
    server.answer();
    await pumpEventQueue();
    server.answer();
    await pumpEventQueue();
    expect(server.told, ['stop a', 'stop b', 'start c']);
  });

  test('a stop that cannot be reported does not hold up the next song', () async {
    await goTo(1);
    server.answer(fail: true);
    await pumpEventQueue();
    expect(playing(), 'b');
    expect(server.told, ['stop a', 'start b']);
  });
}
