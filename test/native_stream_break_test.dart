// Android's own player (Media3) when the server goes away in the middle of a
// film: a break, never the film's end.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/src/video_player_helper.g.dart';
import 'package:chudder/wrappers/players/native_player.dart';

const _channel = 'dev.flutter.pigeon.uk_jentejan_chudder.video.VideoPlayerApi.';
const _length = Duration(hours: 2);
const _place = Duration(minutes: 47);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late NativePlayer player;
  late List<PlaybackFailure> told;

  setUp(() {
    for (final call in ['open', 'play', 'pause', 'stop']) {
      messenger.setMockDecodedMessageHandler<Object?>(
        BasicMessageChannel<Object?>('$_channel$call', VideoPlayerApi.pigeonChannelCodec),
        (_) async => <Object?>[true],
      );
    }
    player = NativePlayer();
    told = [];
    player.failures.listen(told.add);
  });

  void says(
    Duration position, {
    bool playing = false,
    bool buffering = false,
    bool completed = false,
    bool failed = false,
    bool? toPlay,
    PlaybackChangeSource? by,
    Duration length = _length,
  }) => player.onPlaybackStateChanged(
    PlaybackState(
      position: position.inMilliseconds,
      buffered: position.inMilliseconds,
      duration: length.inMilliseconds,
      playing: playing,
      buffering: buffering,
      completed: completed,
      failed: failed,
      playWhenReady: toPlay ?? playing,
      changeSource: by,
    ),
  );

  void networkFails([Duration at = _place]) => player.onPlayerError(
    PlayerError(
      errorCode: 2001,
      codeName: 'ERROR_CODE_IO_NETWORK_CONNECTION_FAILED',
      message: 'connection failed',
      track: PlayerErrorTrack.unknown,
      position: at.inMilliseconds,
    ),
  );

  Future<void> load({bool fromServer = true, Duration at = Duration.zero}) async {
    player.fromServer = fromServer;
    await player.loadVideo('stream', true, startPosition: at);
  }

  test('the connection fails: a break, loading where it stands and still to play', () async {
    await load();
    says(_place, playing: true);
    says(_place, buffering: true, toPlay: true);
    networkFails();
    says(_place, failed: true, toPlay: true);
    await pumpEventQueue();
    expect(told.single.streamBroke, isTrue);
    expect(told.single.position, _place);
    expect(player.brokenOff, isTrue);
    final state = player.lastState;
    expect((state.playing, state.buffering, state.completed, state.position), (true, true, false, _place));
  });

  test('a volume of 0 to 100 reaches Media3 as its 0 to 1', () async {
    final sent = <Object?>[];
    messenger.setMockDecodedMessageHandler<Object?>(
      const BasicMessageChannel<Object?>('${_channel}setVolume', VideoPlayerApi.pigeonChannelCodec),
      (message) async {
        sent.add((message! as List).single);
        return <Object?>[null];
      },
    );
    for (final level in [100.0, 40.0, 0.0]) {
      await player.setVolume(level);
    }
    expect(sent, [1.0, 0.4, 0.0]);
  });

  test('the next episode, begun by itself with the server away, waits for it', () async {
    player.goesOn = true;
    await load();
    networkFails(Duration.zero);
    says(Duration.zero, failed: true, toPlay: true);
    await pumpEventQueue();
    expect(told.single.streamBroke, isTrue);
    expect(player.brokenOff, isTrue);
    expect((player.lastState.playing, player.lastState.buffering), (true, true));
  });

  test('a film somebody starts with the server away says so', () async {
    await load();
    networkFails(Duration.zero);
    await pumpEventQueue();
    expect(told.single.streamBroke, isFalse);
    expect(told.single.gaveUp, isTrue);
  });

  test('a proxy in front of a server that restarts is the same break', () async {
    await load();
    says(_place, playing: true);
    player.onPlayerError(
      PlayerError(
        errorCode: 2004,
        codeName: 'ERROR_CODE_IO_BAD_HTTP_STATUS',
        message: 'Response code: 503',
        httpStatus: 503,
        track: PlayerErrorTrack.unknown,
        position: _place.inMilliseconds,
      ),
    );
    await pumpEventQueue();
    expect(told.single.streamBroke, isTrue);
  });

  test('it says how long the film is, once it knows', () async {
    await load();
    says(Duration.zero, buffering: true, length: const Duration(milliseconds: -1));
    expect(player.lastState.duration, Duration.zero);
    says(_place, playing: true);
    expect(player.lastState.duration, _length);
  });

  test('failing on the last bit of a film that has all been shown is its end', () async {
    void fails(Duration at) => player.onPlayerError(
      PlayerError(
        errorCode: 2000,
        codeName: 'ERROR_CODE_IO_UNSPECIFIED',
        message: 'Source error',
        track: PlayerErrorTrack.unknown,
        position: at.inMilliseconds,
      ),
    );
    await load();
    says(_length - const Duration(milliseconds: 100), playing: true);
    fails(_length);
    await pumpEventQueue();
    expect(told, isEmpty);
    expect(player.lastState.completed, isTrue);

    await load();
    says(_place, playing: true);
    fails(_place);
    await pumpEventQueue();
    expect(told, hasLength(1));
    expect(player.lastState.completed, isFalse);
  });

  test('a stream it cannot read ends it there, and is not left black', () async {
    await load();
    player.onPlayerError(
      PlayerError(
        errorCode: 2000,
        codeName: 'ERROR_CODE_IO_UNSPECIFIED',
        message: 'Source error',
        track: PlayerErrorTrack.unknown,
        position: 0,
      ),
    );
    await pumpEventQueue();
    expect(failureShowsError(told.single, serverCanHelp: true), isTrue);
  });

  test('a film that was paused stays paused', () async {
    await load();
    says(_place, playing: true);
    says(_place);
    networkFails();
    expect((player.brokenOff, player.lastState.playing), (true, false));
  });

  test('paused and broken off, play on its own screen is heard', () async {
    await load();
    says(_place, playing: true);
    says(_place);
    says(_place, buffering: true);
    networkFails();
    says(_place, failed: true);
    expect((player.brokenOff, player.lastState.playing), (true, false));
    final heard = <(bool, PlaybackChangeSource?)>[];
    player.stateStream.listen((s) => heard.add((s.playing, s.changeSource)));
    says(_place, failed: true, toPlay: true, by: PlaybackChangeSource.user);
    says(_place, failed: true, toPlay: true);
    await pumpEventQueue();
    expect(heard.first, (true, PlaybackChangeSource.user));
    expect((player.brokenOff, player.lastState.playing, player.lastState.buffering), (true, true, true));
    says(_place, failed: true, by: PlaybackChangeSource.user);
    expect(player.lastState.playing, isFalse);
  });

  test('a pause while it waits for film, just before the break, is one', () async {
    await load();
    says(_place, playing: true);
    says(_place, buffering: true, toPlay: true);
    says(_place, buffering: true, by: PlaybackChangeSource.user);
    networkFails();
    expect((player.brokenOff, player.lastState.playing), (true, false));
  });

  test('a scrub, which pauses, seeks and plays, is still to play when it breaks', () async {
    await load();
    says(_place, playing: true);
    says(_place, by: PlaybackChangeSource.user);
    says(_place + const Duration(minutes: 9), buffering: true, toPlay: true, by: PlaybackChangeSource.user);
    networkFails(_place + const Duration(minutes: 9));
    expect((player.lastState.playing, player.lastState.position), (true, _place + const Duration(minutes: 9)));
  });

  test('sought on its own screen while broken off, it comes back there', () async {
    await load();
    says(_place, playing: true);
    networkFails();
    says(_place, failed: true, toPlay: true);
    says(const Duration(minutes: 80), failed: true, toPlay: true, by: PlaybackChangeSource.user);
    expect(player.lastState.position, const Duration(minutes: 80));
  });

  test('an end far from the length is a break', () async {
    await load();
    says(_place, playing: true);
    says(_place, completed: true);
    await pumpEventQueue();
    expect(told.single.streamBroke, isTrue);
    expect(player.lastState.completed, isFalse);
  });

  test('the end itself is the end', () async {
    await load();
    says(_place, playing: true);
    says(_length - const Duration(seconds: 2), completed: true);
    await pumpEventQueue();
    expect(told, isEmpty);
    expect((player.brokenOff, player.lastState.completed), (false, true));
  });

  test('live TV and a download are left as they were', () async {
    await load(fromServer: false);
    says(_place, playing: true);
    says(_place, completed: true);
    expect((player.brokenOff, player.lastState.completed), (false, true));
    networkFails();
    await pumpEventQueue();
    expect((told.single.streamBroke, told.single.endsPlayback), (false, false));
  });

  test('loaded again it plays on, and a server gone once more is the same break at the place', () async {
    await load();
    says(_place, playing: true);
    networkFails();
    await load(at: _place);
    expect(player.brokenOff, isFalse);
    networkFails(Duration.zero);
    await pumpEventQueue();
    expect(told.map((f) => (f.streamBroke, f.position)), [(true, _place), (true, _place)]);
    await load(at: _place);
    says(_place, playing: true);
    expect((player.brokenOff, player.lastState.buffering), (false, false));
  });

  for (final (code, status, kind) in [
    (2004, 500, PlaybackFailureKind.serverError),
    (2003, null, PlaybackFailureKind.serverError),
    (2000, null, PlaybackFailureKind.unknown),
  ]) {
    test('loaded again after a break and failing with $code, it is still to play', () async {
      await load();
      says(_place, playing: true);
      networkFails();
      await load(at: _place);
      says(Duration.zero, buffering: true, toPlay: true);
      player.onPlayerError(
        PlayerError(
          errorCode: code,
          codeName: 'ERROR',
          message: 'Source error',
          httpStatus: status,
          track: PlayerErrorTrack.unknown,
          position: 0,
        ),
      );
      says(Duration.zero, failed: true, toPlay: true);
      await pumpEventQueue();
      // Told as what it is: how often it may come is the app's to count.
      expect((told.last.kind, told.last.streamBroke, told.last.endsPlayback), (kind, false, true));
      final state = player.lastState;
      expect((player.brokenOff, state.playing, state.buffering, state.position), (true, true, true, _place));
      says(Duration.zero, failed: true, by: PlaybackChangeSource.user);
      expect(player.lastState.playing, isFalse);
      says(Duration.zero, failed: true, toPlay: true, by: PlaybackChangeSource.user);
      expect(player.lastState.playing, isTrue);
    });
  }

  test('Media3 pauses at every end: one that is a break is still to play', () async {
    await load();
    says(_place, playing: true);
    says(_place, completed: true, toPlay: false);
    says(_place, completed: true, toPlay: false);
    expect((player.brokenOff, player.lastState.playing), (true, true));
    says(_place, completed: true, toPlay: true, by: PlaybackChangeSource.user);
    says(_place, completed: true, toPlay: false, by: PlaybackChangeSource.user);
    expect(player.lastState.playing, isFalse);
  });

  test('a film that will not open for want of the server says so', () async {
    await load(at: _place);
    networkFails(Duration.zero);
    await pumpEventQueue();
    expect((told.single.streamBroke, told.single.endsPlayback), (false, true));
  });
}
