// AirPlay on a Mac: nothing counts as casting, and nothing moves away from
// this computer, until a television was chosen and has the picture.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/airplay_output.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'syncplay_sim/sim_world.dart';

class _Output implements AirPlayOutput {
  @override
  final ValueNotifier<AirPlayOutputState> state = ValueNotifier(const AirPlayOutputState(onTelevision: false));
  final calls = <String>[];
  final closed = StreamController<void>.broadcast();

  @override
  Stream<void> get pickerClosed => closed.stream;
  @override
  bool get choosesSubtitle => true;
  @override
  Future<void> load(String url, {Duration start = Duration.zero, int? subtitle}) async {
    calls.add('load');
    state.value = AirPlayOutputState(ready: true, onTelevision: false, position: start);
  }

  void taken() => _tell(playing: false);

  void _tell({required bool playing}) => state.value = AirPlayOutputState(
    ready: true,
    playing: playing,
    onTelevision: true,
    position: state.value.position,
  );

  @override
  Future<void> present() async => calls.add('present');
  @override
  Future<void> play() async {
    calls.add('play');
    _tell(playing: true);
  }

  @override
  Future<void> pause() async {
    if (state.value.playing) _tell(playing: false);
  }

  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> dispose() async => calls.add('dispose');
}

class _Cast extends CastNotifier {
  _Cast(super.ref);

  @override
  Future<RemoteStreamBuilder> airplayStreams(RemoteDevice device) async =>
      ({
        audioStreamIndex,
        subtitleStreamIndex,
        maxBitrate,
        startPosition,
        step = CastStreamStep.original,
        subtitlePicked = false,
      }) async => const RemoteStream('http://server/master.m3u8', transcoding: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  late SharedPreferences prefs;
  late _Output output;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
  });

  (SimWorld, SimMember) open() {
    final world = SimWorld(Random(1), prefs);
    output = _Output();
    final member = SimMember(
      world,
      'mac',
      Link.lan,
      prefs,
      overrides: [
        airPlayTelevisionFirstProvider.overrideWithValue(true),
        airPlayOutputProvider.overrideWithValue(() => output),
        castProvider.overrideWith(_Cast.new),
      ],
    );
    return (world, member);
  }

  void mac(void Function(FakeAsync async, SimMember mac, CastNotifier cast) check, {bool film = true}) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 22)).run((async) {
      final (world, member) = open();
      if (film) {
        member.container.read(playBackModel.notifier).state = member.lonelyModel(member.firstEpisodes.first);
      }
      async.elapse(const Duration(milliseconds: 100));
      check(async, member, member.container.read(castProvider.notifier));
      world.server.close();
    });
  }

  test('casting starts once a television has the picture', () {
    mac((async, member, cast) {
      cast.connect(RemoteDevice.airplay());
      async.elapse(const Duration(minutes: 1));
      expect(output.calls, ['load', 'present']);
      expect(cast.state.choosingTelevision, isTrue);
      expect(cast.state.isConnected, isFalse);
      expect(member.container.read(videoPlayerProvider).isCasting, isFalse);

      cast.showTelevisions();
      async.flushMicrotasks();
      expect(output.calls, ['load', 'present', 'present']);

      output.taken();
      async.elapse(const Duration(seconds: 2));
      expect(cast.state.isConnected, isTrue);
      expect(cast.state.choosingTelevision, isFalse);
      expect(member.container.read(videoPlayerProvider).isCasting, isTrue);
      expect(output.calls.where((call) => call == 'load'), hasLength(1));
      expect(output.calls, contains('play'));
    });
  });

  test('cancelled without one: as it was', () {
    mac((async, member, cast) {
      cast.connect(RemoteDevice.airplay());
      async.elapse(const Duration(seconds: 5));
      cast.cancelConnect();
      async.elapse(const Duration(seconds: 5));
      expect(output.calls, contains('dispose'));
      expect(output.calls, isNot(contains('play')));
      expect(cast.state.status, CastConnectionStatus.idle);
      expect(cast.state.error, isNull);
      expect(member.container.read(videoPlayerProvider).isCasting, isFalse);
    });
  });

  // In real time: a stream closed on the way back is done outside a FakeAsync.
  for (final paused in [true, false]) {
    test('stopped while ${paused ? 'paused' : 'playing'}: so it is here', () async {
      Future<void> until(bool Function() done) async {
        final watch = Stopwatch()..start();
        while (!done() && watch.elapsed.inSeconds < 8) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(done(), isTrue);
      }

      final (world, member) = open();
      member.container.read(playBackModel.notifier).state = member.lonelyModel(member.firstEpisodes.first);
      final cast = member.container.read(castProvider.notifier);
      final player = member.container.read(videoPlayerProvider);
      unawaited(cast.connect(RemoteDevice.airplay()));
      await until(() => output.calls.contains('present'));
      output.taken();
      await until(() => cast.state.isConnected && (player.lastState?.playing ?? false));
      if (paused) await player.pause();
      await until(() => player.lastState?.playing == !paused);

      await cast.disconnect();
      expect(player.isCasting, isFalse);
      expect(cast.state.status, CastConnectionStatus.idle);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(player.lastState?.playing, !paused);
      world.server.close();
    });
  }

  test('nothing open: not offered', () {
    mac(film: false, (async, member, cast) {
      expect(cast.needsFilmFirst(RemoteDevice.airplay()), isTrue);
      cast.connect(RemoteDevice.airplay());
      async.elapse(const Duration(seconds: 5));
      expect(output.calls, isEmpty);
      expect(cast.state.status, CastConnectionStatus.idle);
    });
  });
}
