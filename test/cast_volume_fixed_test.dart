// Whether the volume of the device cast to is fixed has one answer, the
// playback wrapper's: the volume controls hide by it and the volume keys and
// commands are dropped by it, so the two can't disagree while a cast starts
// or ends.

import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'syncplay_sim/sim_world.dart';

/// A cast device as the wrapper sees it: a player that says whether its
/// volume can be set.
class _Tv extends SimPlayer implements RemotePlayer {
  _Tv() : super(Random(2));

  final control = ValueNotifier(RemoteVolumeControl.unknown);

  @override
  String get deviceName => 'TV';

  @override
  bool get reportsOwnProgress => false;

  @override
  int? get remoteVolumeLevel => null;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => control;

  @override
  bool get canLeavePlaying => false;

  @override
  bool? get transcoding => null;

  @override
  Future<void> leave() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  late SharedPreferences prefs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
  });

  test('the device says its volume is fixed after the cast started: the controls and the keys both follow', () {
    FakeAsync(initialTime: DateTime.utc(2026, 11, 29)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final phone = SimMember(world, 'phone', Link.lan, prefs);
      phone.container.read(playBackModel.notifier).state = phone.lonelyModel(phone.firstEpisodes.first);
      async.elapse(const Duration(milliseconds: 100));
      final seen = <bool>[];
      phone.container.listen(castVolumeFixedProvider, (_, fixed) => seen.add(fixed), fireImmediately: true);
      final controls = phone.container.read(videoPlayerProvider);
      expect(controls.remoteVolumeFixed, isFalse, reason: 'nothing cast');

      final tv = _Tv();
      controls.startCasting(tv);
      async.elapse(const Duration(seconds: 2));
      expect(controls.isCasting, isTrue);
      expect(controls.remoteVolumeFixed, isFalse, reason: 'not known yet: the controls stay');

      tv.control.value = RemoteVolumeControl.fixed;
      async.flushMicrotasks();
      expect(controls.remoteVolumeFixed, isTrue);
      expect(phone.container.read(castVolumeFixedProvider), isTrue, reason: 'the same answer');

      tv.control.value = RemoteVolumeControl.adjustable;
      async.flushMicrotasks();
      expect(controls.remoteVolumeFixed, isFalse);
      expect(phone.container.read(castVolumeFixedProvider), isFalse);
      expect(seen, [false, true, false]);
      world.server.close();
    });
  });

  test('the screen hears of a television taking over, and of this device having the film back', () {
    FakeAsync(initialTime: DateTime.utc(2026, 11, 29)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final phone = SimMember(world, 'phone', Link.lan, prefs);
      final casting = <bool>[];
      phone.container.listen(videoPlayerProvider, (_, player) => casting.add(player.isCasting));
      final wrapper = phone.container.read(videoPlayerProvider);
      for (final player in [SimPlayer(Random(3)), _Tv(), SimPlayer(Random(4))]) {
        wrapper.setup(player);
        async.elapse(const Duration(seconds: 1));
      }
      expect(casting, containsAllInOrder([true, false]));
      world.server.close();
    });
  });
}
