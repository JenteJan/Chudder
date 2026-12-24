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
    says(_place, buffering: true);
    networkFails();
    says(_place, failed: true);
    await pumpEventQueue();
    expect(told.single.streamBroke, isTrue);
    expect(told.single.position, _place);
    expect(player.brokenOff, isTrue);
    final state = player.lastState;
    expect((state.playing, state.buffering, state.completed, state.position), (true, true, false, _place));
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

  test('a film that was paused stays paused', () async {
    await load();
    says(_place, playing: true);
    says(_place);
    networkFails();
    expect((player.brokenOff, player.lastState.playing), (true, false));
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

  test('a film that will not open for want of the server says so', () async {
    await load(at: _place);
    networkFails(Duration.zero);
    await pumpEventQueue();
    expect((told.single.streamBroke, told.single.endsPlayback), (false, true));
  });
}
