// What a Linux desktop's media controls ask over MPRIS reaches the app, and
// what they read there is so. Without a bus: the objects the bus calls.

import 'package:audio_service_mpris/audio_service_mpris.dart';
import 'package:audio_service_mpris/mpris.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

const _player = 'org.mpris.MediaPlayer2.Player';

class _App implements AudioHandlerCallbacks {
  final asked = <String>[];
  double volume = 0.4;

  @override
  Future<void> stop(StopRequest request) async => asked.add('stop');

  @override
  Future<void> seek(SeekRequest request) async => asked.add('seek ${request.position.inSeconds}');

  @override
  Future<dynamic> customAction(CustomActionRequest request) async {
    if (request.extras?['value'] case final double value) volume = value;
    return volume;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _App app;
  late AudioServiceMpris service;
  late OrgMprisMediaPlayer2 bus;

  setUp(() {
    app = _App();
    bus = OrgMprisMediaPlayer2(identity: 'test');
    service = AudioServiceMpris()
      ..attach(bus)
      ..setHandlerCallbacks(app);
  });

  Future<Object?> read(String name) async =>
      (await bus.getProperty(_player, name)).returnValues.single.asVariant().toNative();

  Future<void> state({bool playing = false, List<MediaControlMessage> controls = const []}) => service.setState(
    SetStateRequest(
      state: PlaybackStateMessage(
        playing: playing,
        controls: controls,
        updatePosition: const Duration(seconds: 100),
        updateTime: DateTime.now().subtract(const Duration(seconds: 20)),
      ),
    ),
  );

  test('Stop stops', () async {
    await bus.doStop();
    await pumpEventQueue();
    expect(app.asked, ['stop']);
  });

  test('a seek by a step counts from where the film is', () async {
    await state();
    await bus.doSeek(const Duration(seconds: 10).inMicroseconds);
    await state(playing: true);
    await bus.doSeek(const Duration(seconds: 10).inMicroseconds);
    await bus.doSeek(-const Duration(hours: 1).inMicroseconds);
    await pumpEventQueue();
    expect(app.asked, ['seek 110', 'seek 130', 'seek 0']);
  });

  test('the volume is the app\'s, both ways', () async {
    expect(await read('Volume'), 0.4);
    await bus.setVolume(0.7);
    await pumpEventQueue();
    expect(app.volume, 0.7);
    expect(await read('Volume'), 0.7);
  });

  test('next and previous only where there is one', () async {
    await state();
    expect(await read('CanGoNext'), isFalse);
    expect(await read('CanGoPrevious'), isFalse);
    await state(
      controls: const [
        MediaControlMessage(androidIcon: '', label: 'Next', action: MediaActionMessage.skipToNext),
      ],
    );
    expect(await read('CanGoNext'), isTrue);
    expect(await read('CanGoPrevious'), isFalse);
  });
}
