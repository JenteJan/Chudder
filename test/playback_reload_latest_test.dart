// A track or quality switch asks the server for the stream again. Answers
// can come back out of order, or after the person moved on: only the latest
// reload asked may load what it was told.

import 'dart:async';
import 'dart:collection';

import 'package:chopper/chopper.dart' as chopper;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';

/// Holds every PlaybackInfo answer until the test lets it go, each a
/// transcode the test can tell apart by its tag.
class _HeldJellyfin extends FakeJellyfinOpenApi {
  _HeldJellyfin(this.servers);
  final FakeSubtitleServers servers;
  final Queue<Completer<String>> asked = Queue();

  @override
  Future<chopper.Response<PlaybackInfoResponse>> itemsItemIdPlaybackInfoPost({
    required String? itemId,
    String? userId,
    int? maxStreamingBitrate,
    int? startTimeTicks,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    int? maxAudioChannels,
    String? mediaSourceId,
    String? liveStreamId,
    bool? autoOpenLiveStream,
    bool? enableDirectPlay,
    bool? enableDirectStream,
    bool? enableTranscoding,
    bool? allowVideoStreamCopy,
    bool? allowAudioStreamCopy,
    required PlaybackInfoDto? body,
  }) async {
    final answer = Completer<String>();
    asked.add(answer);
    final tag = await answer.future;
    final source = servers
        .sourceOf(servers.video(itemId!))
        .copyWith(supportsTranscoding: true, transcodingUrl: '/videos/$itemId/master.m3u8?tag=$tag');
    return chopper.Response(http.Response('', 200), PlaybackInfoResponse(mediaSources: [source]));
  }
}

/// Records what it was told to load, and starts the load as the real one
/// does for the recovery's bookkeeping.
class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = FakePlayerWrapper(ref: ref);
  }

  final List<String> loads = [];

  @override
  Future<bool> loadPlaybackItem(
    PlaybackModel model,
    Duration startPosition, {
    bool waitForSyncPlayCommand = true,
    bool openFullScreen = false,
    void Function()? onOpened,
    bool goesOn = false,
    bool previousFinished = false,
    bool recovering = false,
  }) async {
    recovery.beginLoad(model.item.id, recovering: recovering);
    loads.add(model.media?.url ?? '');
    ref.read(playBackModel.notifier).update((_) => model);
    return true;
  }
}

final _ref = Provider<Ref>((ref) => ref);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
  final other = FakeVideo.movie(itemId: 'other', title: 'Other', folder: '/films/Other', baseName: 'Other');

  late FakeSubtitleServers servers;
  late _HeldJellyfin jellyfin;
  late ProviderContainer container;
  late _Player player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    servers = FakeSubtitleServers([film, other]);
    jellyfin = _HeldJellyfin(servers);
    container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(() => FakeSignedIn(admin: true)),
        jellyApiProvider.overrideWith(() => FakeJellyApi(jellyfin)),
        serverUrlProvider.overrideWith((ref) => fakeJellyfinUrl),
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        isSyncPlayActiveProvider.overrideWithValue(false),
        videoPlayerProvider.overrideWith(_Player.new),
        playBackModel.overrideWith((ref) => playingFrom(ref, servers, film, null)),
      ],
    );
    player = container.read(videoPlayerProvider.notifier) as _Player;
  });

  tearDown(() => container.dispose());

  /// Lets the next answer the server holds go as [tag], and waits for the
  /// reload to have done with it.
  Future<void> answer(String tag) async {
    jellyfin.asked.removeFirst().complete(tag);
    await pumpEventQueue();
  }

  Future<void> asked(int count) async {
    for (var i = 0; i < 50 && jellyfin.asked.length < count; i++) {
      await pumpEventQueue();
    }
    expect(jellyfin.asked, hasLength(count));
  }

  Matcher loaded(String tag) => contains('tag=$tag');

  test('two switches answered out of order: only the later one is loaded', () async {
    final helper = container.read(playbackModelHelper);
    final model = container.read(playBackModel)!;
    final first = helper.shouldReload(model);
    await asked(1);
    final second = helper.shouldReload(model);
    await asked(2);

    // The later switch is answered first and loads; the earlier answer,
    // arriving after, is dropped.
    final earlier = jellyfin.asked.removeFirst();
    await answer('second');
    earlier.complete('first');
    await Future.wait([first, second]);

    expect(player.loads, hasLength(1));
    expect(player.loads.single, loaded('second'));
  });

  test('two switches answered in order: the earlier answer is not loaded over the later', () async {
    final helper = container.read(playbackModelHelper);
    final model = container.read(playBackModel)!;
    final first = helper.shouldReload(model);
    await asked(1);
    final second = helper.shouldReload(model);
    await asked(2);

    await answer('first');
    await answer('second');
    await Future.wait([first, second]);

    expect(player.loads, hasLength(1));
    expect(player.loads.single, loaded('second'));
  });

  test('a switch overtaken by another item is dropped', () async {
    final helper = container.read(playbackModelHelper);
    final reload = helper.shouldReload(container.read(playBackModel)!);
    await asked(1);

    await player.loadPlaybackItem(playingFrom(container.read(_ref), servers, other, null), Duration.zero);
    await answer('stale');
    await reload;

    expect(player.loads, hasLength(1));
    expect(player.loads.single, isNot(loaded('stale')));
    expect(container.read(playBackModel)!.item.id, 'other');
  });

  test('a recovery step started meanwhile overtakes the switch', () async {
    final helper = container.read(playbackModelHelper);
    final model = container.read(playBackModel)!;
    final reload = helper.shouldReload(model);
    await asked(1);
    final step = helper.recoverPlayback(
      RecoveryAttempt(
        request: const RecoveryRequest(RecoveryRung.transcode),
        position: const Duration(minutes: 5),
        isCurrent: () => true,
      ),
    );
    await asked(2);

    final switchAnswer = jellyfin.asked.removeFirst();
    await answer('step');
    switchAnswer.complete('switch');
    await reload;

    expect(await step, RecoveryOutcome.reloaded);
    expect(player.loads, hasLength(1));
    expect(player.loads.single, loaded('step'));
  });

  test('a switch answered after the player was closed loads nothing', () async {
    final helper = container.read(playbackModelHelper);
    final reload = helper.shouldReload(container.read(playBackModel)!);
    await asked(1);

    // What closing the player does (see MediaControlsWrapper.stop()).
    container.read(mediaPlaybackProvider.notifier).update((state) => state.copyWith(state: VideoPlayerState.disposed));
    container.read(playBackModel.notifier).update((_) => null);
    await answer('late');

    await reload;
    expect(player.loads, isEmpty);
    expect(container.read(playBackModel), isNull);
  });

  test('a lone switch still loads', () async {
    final helper = container.read(playbackModelHelper);
    final reload = helper.shouldReload(container.read(playBackModel)!);
    await asked(1);
    await answer('only');
    await reload;

    expect(player.loads.single, loaded('only'));
  });
}
