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
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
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

  /// Away without a word: what it is asked meanwhile is never answered.
  bool silent = false;
  int probed = 0;

  Future<bool> answers(String _) async {
    probed++;
    if (silent) await Future<void>.delayed(const Duration(seconds: 5));
    return !away && !silent;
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
    asked++;
    if (silent) await Completer<void>().future;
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

  /// The next loads do not open: the player gives up on each.
  PlaybackFailure wontOpenFor = _away;
  static const _away = PlaybackFailure(PlaybackFailureKind.network, detail: 'HTTP error 503', gaveUp: true);
  bool wontOpen = false;
  double speed = 1.0;

  void breakOff(Duration position, {bool cleanEnd = false}) {
    _broken = true;
    says(position: position, buffering: true);
    _failures.add(PlaybackFailure.brokeOff(position: position, cleanEnd: cleanEnd));
  }

  void dies(Duration position) {
    says(position: position, buffering: true);
    _failures.add(PlaybackFailure.brokeOff(position: position));
  }

  @override
  Future<void> setSpeed(double speed) async => this.speed = speed;

  @override
  void endAtBreak() {
    _broken = false;
    ended = true;
  }

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    loads.add((url: url, at: startPosition));
    _broken = false;
    if (wontOpen) {
      says(position: Duration.zero, playing: play, buffering: true);
      Timer(
        const Duration(seconds: 2),
        () => _failures.add(wontOpenFor),
      );
      return;
    }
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

  tearDown(() => ConnectivityStatus.probeServer = probeJellyfinReachable);

  MediaPlaybackModel now() => container.read(mediaPlaybackProvider);

  /// Runs [body] with the film playing at [place]. Each question to the server
  /// takes three seconds here, for want of a platform to describe.
  void playing(void Function(FakeAsync async) body) => fakeAsync((async) {
    final film = FakeVideo.movie(itemId: 'film', title: 'Film', folder: '/films/Film', baseName: 'Film');
    final servers = FakeSubtitleServers([film]);
    player = _Player();
    jellyfin = _Jellyfin(servers);
    ConnectivityStatus.probeServer = jellyfin.answers;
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
        expect(jellyfin.probed, greaterThan(10));

        jellyfin.away = false;
        async.elapse(const Duration(seconds: 10));
        expect(player.loads.single.at, place);
        expect(player.loads.single.url, contains('Static=true'), reason: 'the file as it is, as it was');
        expect((now().playing, now().buffering), (true, false));
      });
    });

    test('comes back soon after a network that went without a word', () {
      playing((async) {
        jellyfin.silent = true;
        player.breakOff(place);
        async.elapse(const Duration(seconds: 90));
        expect(player.loads, isEmpty);
        jellyfin.silent = false;
        async.elapse(const Duration(seconds: 14));
        expect(player.loads.single.at, place);
      });
    });

    test('keeps its speed', () {
      playing((async) {
        container.read(playbackRateProvider.notifier).state = 1.5;
        unawaited(container.read(videoPlayerProvider).setSpeed(1.5));
        player.breakOff(place);
        async.elapse(const Duration(seconds: 3));
        expect(player.loads, hasLength(1));
        expect((player.speed, container.read(playbackRateProvider)), (1.5, 1.5));
      });
    });

    test('and one that only waits for film does too', () {
      playing((async) {
        container.read(playbackRateProvider.notifier).state = 1.5;
        unawaited(container.read(videoPlayerProvider).setSpeed(1.5));
        player.says(buffering: true);
        async.elapse(const Duration(seconds: 3));
        player.says(buffering: false);
        async.elapse(const Duration(seconds: 3));
        expect(player.speed, 1.5);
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

    test('one that comes to by itself is left alone', () {
      playing((async) {
        // Silent, not ended: the player waits on it yet.
        player.dies(place);
        async.elapse(const Duration(seconds: 1));
        player.says(position: place + const Duration(seconds: 1), buffering: false);
        async.elapse(const Duration(seconds: 30));
        expect(player.loads, isEmpty);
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
          player.breakOff(place, cleanEnd: true);
          async.elapse(const Duration(seconds: 10));
        }
        expect(player.loads, hasLength(2));
        expect(player.ended, isTrue);
      });
    });

    test('brought back and broken again at the same place by the network, is not at its end', () {
      playing((async) {
        for (var i = 0; i < 6; i++) {
          player.breakOff(place);
          async.elapse(const Duration(seconds: 12));
        }
        expect(player.ended, isFalse);
        expect(player.loads, hasLength(6));
      });
    });

    test('and is given up in the end, however often the server says yes to it', () {
      playing((async) {
        for (var i = 0; i < 400 && !now().errorPlaying; i++) {
          player.breakOff(place);
          async.elapse(const Duration(seconds: 12));
        }
        expect(player.ended, isFalse);
        expect(now().errorPlaying, isTrue);
        expect(player.loads.length, inInclusiveRange(100, 130));
      });
    });

    test('a stream that will not open yet, with the server answering, is asked for again', () {
      playing((async) {
        player.wontOpen = true;
        player.breakOff(place);
        async.elapse(const Duration(minutes: 2));
        expect(now().errorPlaying, isFalse);
        expect(player.loads.length, greaterThan(5));
        expect(player.loads.map((l) => l.at).toSet(), {place});
        player.wontOpen = false;
        async.elapse(const Duration(seconds: 15));
        expect((now().playing, now().buffering), (true, false));
        final loads = player.loads.length;
        async.elapse(const Duration(minutes: 1));
        expect(player.loads, hasLength(loads));
      });
    });

    test('one that fails for no reason given, time after time, shows the error', () {
      playing((async) {
        player.wontOpenFor = const PlaybackFailure(PlaybackFailureKind.unknown, detail: 'Source error', gaveUp: true);
        player.wontOpen = true;
        player.breakOff(place);
        async.elapse(const Duration(minutes: 1));
        expect(now().errorPlaying, isTrue);
        expect(player.loads.length, inInclusiveRange(3, 8));
      });
    });

    test('one the server keeps failing to send is stepped down for, not asked for on and on', () {
      playing((async) {
        player.wontOpenFor = const PlaybackFailure(
          PlaybackFailureKind.serverError,
          httpStatus: 500,
          detail: 'HTTP error 500',
          gaveUp: true,
        );
        player.wontOpen = true;
        player.breakOff(place);
        async.elapse(const Duration(seconds: 30));
        final recovery = container.read(videoPlayerProvider.notifier).recovery;
        expect(recovery.floorFor('film'), isNull, reason: 'a server just back may say so for a while');
        expect(player.loads.length, greaterThan(2));
        async.elapse(const Duration(minutes: 4));
        expect(recovery.floorFor('film'), isNotNull);
        expect(now().errorPlaying, isTrue);
        expect(player.loads.length, inInclusiveRange(8, 14));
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
        final asked = jellyfin.probed;
        async.elapse(const Duration(minutes: 5));
        expect(jellyfin.probed, asked);
      });
    });
  });

  test('a new film starts at the normal speed, on the player as on the screen', () {
    playing((async) {
      container.read(playbackRateProvider.notifier).state = 1.5;
      unawaited(container.read(videoPlayerProvider).setSpeed(1.5));
      expect(player.speed, 1.5);
      final model = container.read(playBackModel)!;
      final other = (model as DirectPlaybackModel).copyWith(item: model.item.copyWith(id: 'other'));
      unawaited(container.read(videoPlayerProvider.notifier).loadPlaybackItem(other, Duration.zero));
      async.elapse(const Duration(seconds: 3));
      expect((player.speed, container.read(playbackRateProvider)), (1.0, 1.0));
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
  });

  group('a skip of ten seconds with the server gone', () {
    const film = Duration(hours: 2), from = Duration(minutes: 47), sent = Duration(minutes: 47, seconds: 10);
    HeadedFor skipping() {
      final headed = HeadedFor();
      for (var ms = 0; ms <= 2000; ms += 50) {
        headed.takes(from - const Duration(seconds: 2) + Duration(milliseconds: ms), film);
      }
      return headed..place = sent;
    }

    test('a late word from the place left is no arrival, and the end after it not believed', () {
      final headed = skipping();
      headed.takes(sent, film);
      headed.takes(from + const Duration(milliseconds: 50), film);
      headed.takes(from + const Duration(milliseconds: 100), film);
      expect(headed.place, sent);
      expect(headed.takes(film, film), isFalse);
      expect(headed.place, sent);
    });

    test('playing on from there is the arrival, also far from the place asked for', () {
      for (final landed in [sent + const Duration(milliseconds: 40), sent + const Duration(seconds: 25)]) {
        final headed = skipping();
        for (var ms = 0; ms <= 1000; ms += 50) {
          expect(headed.takes(landed + Duration(milliseconds: ms), film), isTrue);
        }
        expect(headed.place, isNull, reason: '$landed');
      }
    });

    test('nor is the end believed right after an arrival', () {
      final headed = skipping();
      for (var ms = 0; ms <= 1000; ms += 50) {
        headed.takes(sent + Duration(milliseconds: ms), film);
      }
      expect(headed.takes(film, film), isFalse);
    });

    test('a film played or sent to its end is there', () {
      final headed = HeadedFor();
      for (var s = 7180; s <= 7200; s++) {
        expect(headed.takes(Duration(seconds: s), film), isTrue);
      }
      headed.place = film - const Duration(seconds: 5);
      expect(headed.takes(film - const Duration(seconds: 5), film), isTrue);
      expect(headed.takes(film, film), isTrue);
    });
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

  test('silence while the buffer played out counts, until something comes in', () {
    DeadStreamSample at(int speed, {int ahead = 0}) =>
        DeadStreamSample(waiting: true, bytesPerSecond: speed, ahead: Duration(milliseconds: ahead));
    int? deadAfter(Duration silentFor, [List<DeadStreamSample> first = const []]) {
      final judge = DeadStreamJudge(patience: const Duration(seconds: 20), silentFor: silentFor);
      for (var s = 0; s < 40; s++) {
        if (judge.observe(Duration(seconds: s), s < first.length ? first[s] : at(900))) return s;
      }
      return null;
    }

    expect(deadAfter(Duration.zero), 21);
    expect(deadAfter(const Duration(seconds: 10)), 11);
    expect(deadAfter(const Duration(minutes: 1)), 4);
    // The last of the buffer going is not film coming in.
    expect(deadAfter(const Duration(minutes: 1), [at(900, ahead: 80), at(900, ahead: 20)]), 6);
    // One that is back after all has its full patience again.
    expect(deadAfter(const Duration(minutes: 1), [at(900), at(5000), at(7000)]), greaterThan(20));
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
