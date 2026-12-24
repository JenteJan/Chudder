// A film whose connection breaks - the server restarts, the Wi-Fi goes, the
// computer wakes before its network does - comes back by itself where it
// stood, as it was. mpv calls such a break the end of the file.
import 'dart:async';
import 'dart:math';

import 'package:chopper/chopper.dart' as chopper;
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/fake/fake_jellyfin_open_api.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/stream_return.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/stream_break.dart';

import 'helpers/fake_subtitle_player.dart';
import 'helpers/fake_subtitle_servers.dart';
import 'syncplay_sim/sim_world.dart' show SimPlayer;

/// Answers for the film, unless [away].
class _Jellyfin extends FakeJellyfinOpenApi {
  _Jellyfin(this.servers);
  final FakeSubtitleServers servers;
  bool away = false;
  int asked = 0;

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
    asked++;
    if (away) throw http.ClientException('Connection refused');
    final source = servers.sourceOf(servers.video(itemId!)).copyWith(supportsDirectPlay: true);
    return chopper.Response(http.Response('', 200), PlaybackInfoResponse(mediaSources: [source]));
  }
}

/// Breaks off when told to, the way LibMPV tells it.
class _Player extends SimPlayer {
  _Player() : super(Random(1));

  final _failures = StreamController<PlaybackFailure>.broadcast(sync: true);
  final _said = StreamController<PlayerState>.broadcast(sync: true);
  final List<({String url, Duration at})> loads = [];
  bool _broken = false;
  bool ended = false;

  @override
  Stream<PlaybackFailure> get failures => _failures.stream;
  @override
  Stream<PlayerState> get stateStream => _said.stream;
  @override
  bool get brokenOff => _broken;

  void says({Duration? position, bool? playing, bool? buffering}) {
    lastState = lastState.update(
      position: position,
      playing: playing,
      buffering: buffering,
      duration: const Duration(hours: 2),
    );
    _said.add(lastState);
  }

  void breakOff(Duration position) {
    _broken = true;
    says(position: position, buffering: true);
    _failures.add(PlaybackFailure.brokeOff(position: position));
  }

  @override
  void endAtBreak() {
    _broken = false;
    ended = true;
  }

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    loads.add((url: url, at: startPosition));
    _broken = false;
    says(position: startPosition, playing: play, buffering: false);
  }

  @override
  Future<void> play() async => says(playing: true);
  @override
  Future<void> pause() async => says(playing: false);
  @override
  Future<void> seek(Duration position) async => says(position: position);
  @override
  Future<void> stop() async => _broken = false;
}

class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref, required this.player});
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  MediaPlaybackModel now() => container.read(mediaPlaybackProvider);

  /// Runs [body] with the film playing at [place]. Each question to the server
  /// takes three seconds here, for want of a platform to describe.
  void playing(void Function(FakeAsync async) body) => fakeAsync((async) {
    final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
    final servers = FakeSubtitleServers([film]);
    player = _Player();
    jellyfin = _Jellyfin(servers);
    container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(() => FakeSignedIn(admin: true)),
        jellyApiProvider.overrideWith(() => FakeJellyApi(jellyfin)),
        serverUrlProvider.overrideWith((ref) => fakeJellyfinUrl),
        isSyncPlayActiveProvider.overrideWithValue(false),
        sharedPreferencesProvider.overrideWithValue(preferences),
        videoPlayerProvider.overrideWith((ref) => _Notifier(ref, player)),
      ],
    );
    final notifier = container.read(videoPlayerProvider.notifier);
    unawaited(notifier.init());
    async.elapse(const Duration(seconds: 2));
    unawaited(notifier.loadPlaybackItem(playingFrom(container.read(_ref), servers, film, null), place));
    async.elapse(const Duration(seconds: 2));
    player.says(position: place, playing: true, buffering: false);
    async.elapse(const Duration(seconds: 1));
    player.loads.clear();
    jellyfin.asked = 0;
    body(async);
    container.dispose();
    async.elapse(const Duration(minutes: 1));
  });

  group('a film that broke off', () {
    test('reads as loading, and comes back where it stood once the server answers', () {
      playing((async) {
        jellyfin.away = true;
        player.breakOff(place);
        async.elapse(const Duration(seconds: 90));
        expect(player.loads, isEmpty);
        expect((now().playing, now().buffering, now().errorPlaying), (true, true, false));
        expect(jellyfin.asked, greaterThan(10));

        jellyfin.away = false;
        async.elapse(const Duration(seconds: 10));
        expect(player.loads.single.at, place);
        expect(player.loads.single.url, contains('Static=true'), reason: 'the file as it is, as it was');
        expect((now().playing, now().buffering), (true, false));
      });
    });

    test('keeps its speed', () {
      playing((async) {
        container.read(playbackRateProvider.notifier).state = 1.5;
        player.breakOff(place);
        async.elapse(const Duration(seconds: 3));
        expect(player.loads, hasLength(1));
        expect(container.read(playbackRateProvider), 1.5);
      });
    });

    test('paused meanwhile, stays paused until play is pressed', () {
      playing((async) {
        jellyfin.away = true;
        player.breakOff(place);
        async.elapse(const Duration(seconds: 3));
        unawaited(container.read(videoPlayerProvider.notifier).userPause());
        jellyfin.away = false;
        async.elapse(const Duration(hours: 1));
        expect(player.loads, isEmpty);
        expect(now().playing, isFalse);

        unawaited(container.read(videoPlayerProvider.notifier).userPlay());
        async.elapse(const Duration(seconds: 6));
        expect(player.loads.single.at, place);
        expect(now().playing, isTrue);
      });
    });

    test('comes back where it was sought to meanwhile', () {
      playing((async) {
        jellyfin.away = true;
        player.breakOff(place);
        async.elapse(const Duration(seconds: 3));
        unawaited(container.read(videoPlayerProvider.notifier).userSeek(const Duration(minutes: 80)));
        async.elapse(const Duration(seconds: 3));
        jellyfin.away = false;
        async.elapse(const Duration(seconds: 10));
        expect(player.loads.single.at, const Duration(minutes: 80));
      });
    });

    test('stopped meanwhile, stays away', () {
      playing((async) {
        jellyfin.away = true;
        player.breakOff(place);
        async.elapse(const Duration(seconds: 3));
        unawaited(container.read(videoPlayerProvider).stop());
        async.elapse(const Duration(seconds: 3));
        jellyfin.away = false;
        async.elapse(const Duration(minutes: 1));
        expect(player.loads, isEmpty);
      });
    });

    test('a break after a break is seen to again, without a step down in quality', () {
      playing((async) {
        for (final at in [place, place + const Duration(minutes: 5), place + const Duration(minutes: 9)]) {
          player.breakOff(at);
          async.elapse(const Duration(seconds: 3));
          player.says(position: at + const Duration(minutes: 1));
          async.elapse(const Duration(seconds: 3));
        }
        expect(player.loads, hasLength(3));
        expect(container.read(videoPlayerProvider.notifier).recovery.floorFor('film'), isNull);
      });
    });

    test('a file that is shorter than it says ends there, after two more looks', () {
      playing((async) {
        for (var i = 0; i < 3; i++) {
          expect(player.ended, isFalse);
          player.breakOff(place);
          async.elapse(const Duration(seconds: 10));
        }
        expect(player.loads, hasLength(2));
        expect(player.ended, isTrue);
      });
    });

    test('a server that stays away shows the error in the end, and trying again starts at the place', () {
      playing((async) {
        jellyfin.away = true;
        player.breakOff(place);
        async.elapse(const Duration(minutes: 9));
        expect(now().errorPlaying, isFalse);
        async.elapse(const Duration(minutes: 11));
        expect(now().errorPlaying, isTrue);
        final asked = jellyfin.asked;
        async.elapse(const Duration(minutes: 5));
        expect(jellyfin.asked, asked);
      });
    });
  });

  test('a server that is starting, or away behind a proxy, is the network, not the file', () {
    for (final line in ['HTTP error 502', 'HTTP error 503', 'HTTP error 504']) {
      expect(classifyMpvLine('curl', 'error', line), PlaybackFailureKind.network, reason: line);
    }
    expect(classifyMpvLine('curl', 'error', 'HTTP error 500'), PlaybackFailureKind.serverError);
    for (final line in [
      'error: Could not connect to server',
      'transfer failed: Could not connect to server',
      'error: Could not resolve hostname',
      'error: Timeout was reached',
    ]) {
      expect(classifyMpvLine('curl', 'error', line), PlaybackFailureKind.network, reason: line);
    }
  });

  test('only an end with film left is a break', () {
    const film = Duration(hours: 2);
    expect(endedEarly(position: const Duration(minutes: 47), duration: film), isTrue);
    expect(endedEarly(position: film - const Duration(seconds: 4), duration: film), isFalse);
    expect(endedEarly(position: Duration.zero, duration: Duration.zero), isFalse);
  });

  test('a seek nothing could be fetched for does not read as the end of the film', () {
    const film = Duration(hours: 2), sent = Duration(minutes: 80);
    final headed = HeadedFor()..place = sent;
    expect(headed.takes(sent, film), isTrue, reason: 'the seek said back');
    expect(headed.takes(film, film), isFalse);
    expect(headed.place, sent);
    expect(headed.takes(sent + const Duration(milliseconds: 40), film), isTrue);
    expect(headed.place, isNull, reason: 'it is there');
    expect(headed.takes(film, film), isTrue);
  });

  test('a connection is dead once nothing about it changes, not while it is slow', () {
    DeadStreamSample at(int speed, {bool waiting = true}) =>
        DeadStreamSample(waiting: waiting, bytesPerSecond: speed, ahead: Duration.zero);
    final dead = DeadStreamJudge(patience: const Duration(seconds: 20));
    final slow = DeadStreamJudge(patience: const Duration(seconds: 20));
    final said = [for (var s = 0; s < 30; s++) dead.observe(Duration(seconds: s), at(220534))];
    expect(said.indexOf(true), 21);
    for (var s = 0; s < 120; s++) {
      expect(slow.observe(Duration(seconds: s), at(3000 + s % 2)), isFalse);
    }
  });

  test('the waits between tries stay short', () {
    var total = Duration.zero;
    for (var i = 1; i <= StreamReturn.maxTries; i++) {
      total += StreamReturn.waitAfter(i);
    }
    expect(total, greaterThan(const Duration(minutes: 10)));
    expect(StreamReturn.waitAfter(50), const Duration(seconds: 5));
  });
}
