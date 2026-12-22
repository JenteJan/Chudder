// AirPlay on a Mac: nothing counts as casting, and nothing moves away from
// this computer, until a television was chosen and has the picture.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/airplay_output.dart';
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
  Future<void> load(String url, {Duration start = Duration.zero}) async {
    calls.add('load');
    state.value = AirPlayOutputState(ready: true, onTelevision: false, position: start);
  }

  void taken() => state.value = AirPlayOutputState(ready: true, onTelevision: true, position: state.value.position);

  @override
  Future<void> present() async => calls.add('present');
  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async {}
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
  Future<String?> airplayStreamUrl({int? audioStreamIndex, int? subtitleStreamIndex}) async =>
      'http://server/master.m3u8';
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

  void mac(void Function(FakeAsync async, SimMember mac, CastNotifier cast) check, {bool film = true}) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 22)).run((async) {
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
