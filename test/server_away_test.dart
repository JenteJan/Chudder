// What becomes of the place in a film, and of the next episode, when the
// server is slow or away just then.
import 'dart:async';
import 'dart:math';

import 'package:chopper/chopper.dart' as chopper;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';
import 'syncplay_sim/sim_world.dart' show SimPlayer;

/// Answers for the film, unless [away]; notes the stops it is told.
class _Jellyfin extends FakeJellyfin {
  _Jellyfin(super.servers);
  bool away = false;
  final List<int?> bitrates = [];
  int asked = 0;
  final List<Duration> stops = [];

  /// The conversions it was told to throw away.
  final List<String?> thrownAway = [];

  @override
  Future<chopper.Response> videosActiveEncodingsDelete({
    required String? deviceId,
    required String? playSessionId,
  }) async {
    if (away) throw http.ClientException('Connection refused');
    thrownAway.add(playSessionId);
    return chopper.Response(http.Response('', 204), null);
  }
  final List<(String?, Duration)> progress = [];

  @override
  Future<chopper.Response<BaseItemDto>> itemsItemIdGet({String? userId, required String? itemId}) async {
    asked++;
    if (away) throw http.ClientException('Connection refused');
    return super.itemsItemIdGet(userId: userId, itemId: itemId);
  }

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
    if (away) throw http.ClientException('Connection refused');
    final bitrate = maxStreamingBitrate ?? body?.maxStreamingBitrate;
    bitrates.add(bitrate);
    final lowered = bitrate != null && bitrate == Bitrate.b4Mbps.bitRate;
    final source = servers
        .sourceOf(servers.video(itemId!))
        .copyWith(
          supportsDirectPlay: !lowered,
          supportsDirectStream: !lowered,
          supportsTranscoding: true,
          transcodingUrl: '/transcode.m3u8',
        );
    return chopper.Response(http.Response('', 200), PlaybackInfoResponse(mediaSources: [source]));
  }

  @override
  Future<chopper.Response> sessionsPlayingPost({required PlaybackStartInfo? body}) async =>
      chopper.Response(http.Response('', 204), null);

  @override
  Future<chopper.Response> sessionsPlayingProgressPost({required PlaybackProgressInfo? body}) async {
    progress.add((body?.itemId, Duration(microseconds: (body?.positionTicks ?? 0) ~/ 10)));
    return chopper.Response(http.Response('', 204), null);
  }

  @override
  Future<chopper.Response> sessionsPlayingStoppedPost({required PlaybackStopInfo? body}) async {
    stops.add(Duration(microseconds: (body?.positionTicks ?? 0) ~/ 10));
    return chopper.Response(http.Response('', 204), null);
  }
}

/// Opens nothing until told: it reads 0:00 meanwhile, as mpv does.
class _Player extends SimPlayer {
  _Player() : super(Random(1));

  final _said = StreamController<PlayerState>.broadcast(sync: true);
  final List<({String url, Duration at})> loads = [];

  /// The tracks picked since the last load: the model's own when none is named.
  final List<int?> audioPicks = [];
  final List<int?> subtitlePicks = [];

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    final index = (model ?? playbackModel.defaultAudioStream)?.index;
    audioPicks.add(index);
    return index ?? -1;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    final index = (model ?? playbackModel.defaultSubStream)?.index;
    subtitlePicks.add(index);
    return index ?? -1;
  }

  @override
  Stream<PlayerState> get stateStream => Stream.multi((listener) {
    final sub = _said.stream.listen(listener.addSync);
    listener.onCancel = () {
      unawaited(sub.cancel());
      // One of this zone: that of the cancel is never done under fakeAsync.
      return Future<void>.value();
    };
  }, isBroadcast: true);

  void says({Duration? position, bool? playing, bool? buffering}) {
    lastState = lastState.update(
      position: position,
      playing: playing,
      buffering: buffering,
      duration: const Duration(hours: 2),
    );
    _said.add(lastState);
  }

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    loads.add((url: url, at: startPosition));
    audioPicks.clear();
    subtitlePicks.clear();
    lastState = PlayerState(playing: play);
    _said.add(lastState);
  }

  @override
  Future<void> play() async => says(playing: true);
  @override
  Future<void> pause() async => says(playing: false);
  @override
  Future<void> stop() async {}
}

/// Still says where the last film was as it opens the next, as mpv does.
class _SlowPlayer extends _Player {
  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    loads.add((url: url, at: startPosition));
    final before = lastState.position;
    says(playing: play, buffering: true);
    await Future<void>.delayed(const Duration(seconds: 1));
    says(position: before + const Duration(milliseconds: 40));
    await Future<void>.delayed(const Duration(seconds: 1));
    says(position: startPosition);
  }
}

/// A television that says where it is, and when it has ended.
class _Tv extends _Player implements RemotePlayer {
  final _volume = ValueNotifier(RemoteVolumeControl.unknown);

  @override
  String get deviceName => 'TV';
  @override
  bool get reportsOwnProgress => false;
  @override
  int? get remoteVolumeLevel => null;
  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _volume;
  @override
  bool get canLeavePlaying => false;
  @override
  bool? get transcoding => null;
  @override
  Future<void> leave() async {}

  void ends(Duration position) {
    lastState = lastState.update(position: position, playing: false, buffering: false, completed: true);
    _said.add(lastState);
  }
}

class _NoKeys implements SystemMediaKeys {
  @override
  Future<void> take({required bool audioFocus}) async {}
  @override
  Future<void> release() async {}
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref, required this.player}) {
    systemMediaKeys = _NoKeys();
  }
  final _Player player;
  @override
  Future<void> init() => setup(player);
  @override
  Future<void> dispose({bool releasePlayer = true}) async {}
}

class _Notifier extends VideoPlayerNotifier {
  _Notifier(super.ref, _Player player) {
    state = _Wrapper(ref: ref, player: player);
  }
}

/// No downloads.
class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());
  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;
  @override
  Future<void> updatePlaybackPosition({String? itemId, required Duration position}) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _ref = Provider<Ref>((ref) => ref);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMessageHandler(
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
    (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
  );
  MediaControlsWrapper.useSystemMediaSession = false;

  const place = Duration(minutes: 47);
  late _Player player;
  late _Jellyfin jellyfin;
  late ProviderContainer container;
  late SharedPreferences preferences;
  late PlaybackModel first;
  late PlaybackModel second;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  tearDown(() {
    ConnectivityStatus.probeServer = probeJellyfinReachable;
    ConnectivityStatus.readOsConnectivity = () => Connectivity().checkConnectivity();
  });

  MediaPlaybackModel now() => container.read(mediaPlaybackProvider);

  /// Runs [body] with the player set up and nothing playing.
  void ready(
    void Function(FakeAsync async, VideoPlayerNotifier notifier) body, {
    _Player? on,
    bool group = false,
    bool incognito = false,
  }) => fakeAsync((async) {
    final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
    final next = FakeVideo.movie(itemId: 'next', title: 'Next', folder: '/films/Next', baseName: 'Next');
    final servers = FakeSubtitleServers([film, next]);
    player = on ?? _Player();
    jellyfin = _Jellyfin(servers);
    ConnectivityStatus.probeServer = (_) async => !jellyfin.away;
    ConnectivityStatus.readOsConnectivity = () async => [ConnectivityResult.wifi];
    container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(() => FakeSignedIn(admin: true)),
        jellyApiProvider.overrideWith(() => FakeJellyApi(jellyfin)),
        serverUrlProvider.overrideWith((ref) => fakeJellyfinUrl),
        isSyncPlayActiveProvider.overrideWithValue(group),
        sharedPreferencesProvider.overrideWithValue(preferences),
        incognitoProvider.overrideWithValue(incognito),
        syncProvider.overrideWith((ref) => _NoSync()),
        offlineStateProvider.overrideWithValue(false),
        videoPlayerProvider.overrideWith((ref) => _Notifier(ref, player)),
      ],
    );
    final notifier = container.read(videoPlayerProvider.notifier);
    unawaited(notifier.init());
    async.elapse(const Duration(seconds: 2));
    first = playingFrom(container.read(_ref), servers, film, null);
    second = playingFrom(container.read(_ref), servers, next, null);
    body(async, notifier);
    // Nothing left running for the television.
    unawaited(container.read(videoPlayerProvider).stop());
    container.read(videoPlayerProvider).debugPlayer = _Player();
    async.elapse(const Duration(minutes: 2));
    container.dispose();
    async.elapse(const Duration(minutes: 20));
  });

  group('leaving a film that has not started', () {
    test('while it loads keeps the place it was to go on from', () {
      ready((async, notifier) {
        unawaited(notifier.loadPlaybackItem(first, place));
        async.elapse(const Duration(seconds: 25));
        unawaited(container.read(videoPlayerProvider).stop());
        async.elapse(const Duration(seconds: 15));
        expect(jellyfin.stops, [place]);
      });
    });

    test('after the error was shown keeps it too', () {
      ready((async, notifier) {
        unawaited(notifier.loadPlaybackItem(first, place));
        async.elapse(const Duration(seconds: 70));
        container
            .read(mediaPlaybackProvider.notifier)
            .update((s) => s.copyWith(errorPlaying: true, buffering: false, awaitingFirstFrame: false));
        unawaited(container.read(videoPlayerProvider).stop());
        async.elapse(const Duration(seconds: 15));
        expect(jellyfin.stops, [place]);
      });
    });

    test('a film sought back near its start is left there', () {
      ready((async, notifier) {
        unawaited(notifier.loadPlaybackItem(first, place));
        async.elapse(const Duration(seconds: 2));
        player.says(position: place, playing: true, buffering: false);
        async.elapse(const Duration(seconds: 1));
        player.says(position: place + const Duration(seconds: 2));
        async.elapse(const Duration(seconds: 30));
        player.says(position: const Duration(minutes: 1));
        async.elapse(const Duration(seconds: 2));
        unawaited(container.read(videoPlayerProvider).stop());
        async.elapse(const Duration(seconds: 15));
        expect(jellyfin.stops, [const Duration(minutes: 1)]);
      });
    });
  });

  // Told of the second film, the first one's end marks it watched.
  test('the next item is never told to be where the last one ended', () {
    final slow = _SlowPlayer();
    ready(on: slow, (async, notifier) {
      const end = Duration(minutes: 119, seconds: 55);
      unawaited(notifier.loadPlaybackItem(first, const Duration(minutes: 119)));
      async.elapse(const Duration(seconds: 6));
      player.says(position: end, playing: true, buffering: false);
      async.elapse(const Duration(seconds: 2));
      player.says(playing: false);
      async.elapse(const Duration(seconds: 2));
      jellyfin.progress.clear();
      unawaited(notifier.loadPlaybackItem(second, Duration.zero));
      async.elapse(const Duration(seconds: 15));
      expect((player.loads.length, container.read(playBackModel)?.item.id), (2, 'next'));
      expect(now().position, Duration.zero);
      expect(jellyfin.progress.where((told) => told.$1 == 'next' && told.$2 > const Duration(minutes: 1)), isEmpty);
      expect(jellyfin.progress.where((told) => told.$1 == 'film' && told.$2 < end), isEmpty);
    });
  });

  group('the next item, with the server away as it is due', () {
    /// The first film at its end, and going on to the second asked for.
    void due(void Function(FakeAsync async) body) => ready((async, notifier) {
      unawaited(notifier.loadPlaybackItem(first, const Duration(minutes: 119)));
      async.elapse(const Duration(seconds: 2));
      player.says(position: const Duration(minutes: 119, seconds: 55), playing: true, buffering: false);
      async.elapse(const Duration(seconds: 2));
      player.loads.clear();
      jellyfin.away = true;
      unawaited(container.read(playbackModelHelper).loadNewVideo(second.item, finishedCurrent: true));
      async.elapse(const Duration(seconds: 90));
      body(async);
    });

    test('starts once the server is back', () {
      due((async) {
        expect(player.loads, isEmpty);
        expect(now().preparing, isTrue, reason: 'the play button shows it loading');
        jellyfin.away = false;
        async.elapse(const Duration(seconds: 60));
        expect(player.loads.single.url, contains('next'));
        expect(player.goesOn, isTrue, reason: 'away once more as it opens, it is waited for too');
      });
    });

    test('is let go of when the person plays on with what was there', () {
      due((async) {
        unawaited(container.read(videoPlayerProvider.notifier).userPlay());
        async.elapse(const Duration(seconds: 6));
        jellyfin.away = false;
        async.elapse(const Duration(minutes: 2));
        expect(player.loads, isEmpty);
      });
    });

    test('is given up in the end, with the buttons back', () {
      due((async) {
        async.elapse(const Duration(minutes: 25));
        expect((now().buffering, now().preparing), (false, false));
        final asked = jellyfin.asked;
        async.elapse(const Duration(minutes: 5));
        expect(jellyfin.asked, asked);
      });
    });
  });

  test('an item the server has nothing to play for does not leave the player loading', () {
    ready((async, notifier) {
      unawaited(notifier.loadPlaybackItem(first, place));
      async.elapse(const Duration(seconds: 2));
      player.says(position: place, playing: true, buffering: false);
      async.elapse(const Duration(seconds: 1));
      final gone = second.item.copyWith(id: 'gone');
      unawaited(container.read(playbackModelHelper).loadNewVideo(gone));
      async.elapse(const Duration(seconds: 40));
      expect((now().buffering, now().preparing), (false, false));
    });
  });

  group('a quality picked while the server is away', () {
    void picked(void Function(FakeAsync async, Bitrate quality) body) => ready((async, notifier) {
      const quality = Bitrate.b4Mbps;
      final model = (first as DirectPlaybackModel).copyWith(
        bitRateOptions: const {Bitrate.original: true, Bitrate.b4Mbps: false},
      );
      unawaited(notifier.loadPlaybackItem(model, place));
      async.elapse(const Duration(seconds: 2));
      player.says(position: place + const Duration(seconds: 1), playing: true, buffering: false);
      async.elapse(const Duration(seconds: 2));
      player.loads.clear();
      jellyfin.away = true;
      Object? threw;
      unawaited(
        container.read(playbackModelHelper).switchQuality(quality).then((_) {}, onError: (Object e) => threw = e),
      );
      async.elapse(const Duration(seconds: 40));
      expect(threw, isNull, reason: 'the picker closes as it does otherwise');
      expect(player.loads, isEmpty);
      body(async, quality);
    });

    test('is what plays once the server is back, though the film never stopped', () {
      picked((async, quality) {
        jellyfin.away = false;
        async.elapse(const Duration(seconds: 20));
        expect(player.loads.single.url, contains('transcode'));
        expect(jellyfin.bitrates.last, quality.bitRate);
      });
    });

    test('is let go of when the film is left', () {
      picked((async, quality) {
        unawaited(container.read(videoPlayerProvider).stop());
        async.elapse(const Duration(seconds: 5));
        jellyfin.away = false;
        async.elapse(const Duration(minutes: 1));
        expect(player.loads, isEmpty);
      });
    });
  });

  // One that was finished stays on the server's disk until it is asked to
  // throw it away: tens of GB for a film whose picture is copied.
  group('what the server converted is thrown away', () {
    PlaybackModel converted(PlaybackModel model, String session) => TranscodePlaybackModel(
      item: model.item,
      mediaStreams: model.mediaStreams,
      media: Media(url: '$fakeJellyfinUrl/videos/1/master.m3u8?DeviceId=here&PlaySessionId=$session'),
      playbackInfo: PlaybackInfoResponse(playSessionId: session),
    );

    void plays(FakeAsync async, VideoPlayerNotifier notifier, PlaybackModel model) {
      unawaited(notifier.loadPlaybackItem(model, place));
      async.elapse(const Duration(seconds: 2));
      player.says(position: place + const Duration(seconds: 1), playing: true, buffering: false);
      async.elapse(const Duration(seconds: 2));
    }

    for (final (name, group, incognito) in [('', false, false), (' in a group', true, false), (' unseen', false, true)]) {
      test('once another plays$name, and after a stop', () {
        ready(group: group, incognito: incognito, (async, notifier) {
          plays(async, notifier, converted(first, 'one'));
          expect(jellyfin.thrownAway, isEmpty);
          // Another track, or back after a break: the same film anew.
          plays(async, notifier, converted(first, 'two'));
          expect(jellyfin.thrownAway, ['one']);
          plays(async, notifier, converted(second, 'three'));
          expect(jellyfin.thrownAway, ['one', 'two']);
          if (incognito) expect(jellyfin.stops, isEmpty);
          unawaited(container.read(videoPlayerProvider).stop());
          async.elapse(const Duration(seconds: 3));
          expect(jellyfin.thrownAway, ['one', 'two', 'three']);
        });
      });
    }

    test('not when the same stream is opened again', () {
      ready((async, notifier) {
        final model = converted(first, 'one');
        plays(async, notifier, model);
        unawaited(container.read(videoPlayerProvider).loadVideo(model, place, true));
        async.elapse(const Duration(seconds: 3));
        expect(jellyfin.thrownAway, isEmpty);
      });
    });

    test('never without a session, which would take every conversion of this device', () {
      ready((async, notifier) {
        plays(async, notifier, converted(first, ''));
        plays(async, notifier, first);
        unawaited(container.read(videoPlayerProvider).stop());
        async.elapse(const Duration(seconds: 3));
        expect(jellyfin.thrownAway, isEmpty);
      });
    });

    test('from before a cast, when the television is left playing', () {
      ready((async, notifier) {
        plays(async, notifier, converted(first, 'one'));
        final wrapper = container.read(videoPlayerProvider);
        unawaited(wrapper.startCasting(_Tv()));
        async.elapse(const Duration(seconds: 5));
        expect(wrapper.isCasting, isTrue);
        expect(jellyfin.thrownAway, isEmpty, reason: 'it may come back to this device');
        unawaited(wrapper.leaveCasting());
        async.elapse(const Duration(seconds: 5));
        expect(jellyfin.thrownAway, ['one']);
      });
    });

    test('from before a cast that was stopped, once the television is let go of', () {
      ready((async, notifier) {
        plays(async, notifier, converted(first, 'one'));
        final wrapper = container.read(videoPlayerProvider);
        unawaited(wrapper.startCasting(_Tv()));
        async.elapse(const Duration(seconds: 5));
        unawaited(wrapper.stop());
        async.elapse(const Duration(seconds: 5));
        unawaited(wrapper.stopCasting());
        async.elapse(const Duration(seconds: 5));
        expect(jellyfin.thrownAway, ['one']);
      });
    });

    test('later, when the server is away just then', () {
      ready((async, notifier) {
        plays(async, notifier, converted(first, 'one'));
        jellyfin.away = true;
        plays(async, notifier, converted(second, 'two'));
        jellyfin.away = false;
        expect(jellyfin.thrownAway, isEmpty);
        unawaited(container.read(videoPlayerProvider).stop());
        async.elapse(const Duration(seconds: 3));
        expect(jellyfin.thrownAway, unorderedEquals(['one', 'two']));
      });
    });
  });

  group('back from a television', () {
    void back(void Function(FakeAsync async, MediaControlsWrapper wrapper) end) => ready((async, notifier) {
      unawaited(notifier.loadPlaybackItem(first, place));
      async.elapse(const Duration(seconds: 25));
      final wrapper = container.read(videoPlayerProvider);
      unawaited(wrapper.startCasting(_Tv()));
      async.elapse(const Duration(seconds: 5));
      expect(wrapper.isCasting, isTrue);
      final loads = player.loads.length;
      end(async, wrapper);
      expect(wrapper.isCasting, isFalse);
      expect(player.loads.length, loads + 1);
      // A subtitle file, and a picture track the app draws, are not in the
      // stream as it opens: nothing shows them until they are picked.
      expect(player.subtitlePicks, isNotEmpty);
      expect(player.audioPicks, isNotEmpty);
    });

    test('the film has its tracks picked again', () {
      back((async, wrapper) {
        unawaited(wrapper.stopCasting());
        async.elapse(const Duration(seconds: 25));
      });
    });

    test('and after moving to another one failed', () {
      back((async, wrapper) {
        unawaited(wrapper.stopCasting(resumeLocal: false).then((_) => wrapper.abortCastSwitch()));
        async.elapse(const Duration(seconds: 25));
      });
    });
  });

  group('a television that says it has ended', () {
    void ended(Duration at, void Function() check) {
      final tv = _Tv();
      ready(on: tv, (async, notifier) {
        final queued = first.updatePlaybackQueue(
          PlaybackQueueState.fromQueue([first.item, second.item], initialItemId: first.item.id),
        );
        unawaited(notifier.loadPlaybackItem(queued, place));
        async.elapse(const Duration(seconds: 2));
        tv.says(position: place + const Duration(seconds: 1), playing: true, buffering: false);
        async.elapse(const Duration(seconds: 2));
        tv.loads.clear();
        tv.ends(at);
        async.elapse(const Duration(seconds: 30));
        check();
      });
    }

    test('goes on to the next at the end', () {
      ended(const Duration(minutes: 119, seconds: 30), () => expect(player.loads, hasLength(1)));
    });

    test('and an hour short of it, stops there and keeps the place', () {
      ended(place + const Duration(minutes: 3), () {
        expect(player.loads, isEmpty);
        expect(jellyfin.stops, [place + const Duration(minutes: 3)]);
      });
    });
  });
}
