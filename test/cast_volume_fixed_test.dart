// Whether the volume of the device cast to is fixed has one answer, the
// playback wrapper's: the volume controls hide by it and the volume keys and
// commands are dropped by it, so the two can't disagree while a cast starts
// or ends.

import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'syncplay_sim/sim_world.dart';

/// A cast device as the wrapper sees it: a player that says whether its
/// volume can be set.
class _Tv extends SimPlayer implements RemotePlayer, StepsVolume {
  _Tv() : super(Random(2));

  final control = ValueNotifier(RemoteVolumeControl.unknown);

  final got = <String>[];

  @override
  Future<void> stepVolume({required bool up}) async => got.add(up ? 'up' : 'down');

  @override
  Future<void> setVolume(double volume) async => got.add('$volume');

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

/// The player here, whose sound may be passed through.
class _Here extends SimPlayer implements SaysVolumeControl {
  _Here() : super(Random(5));

  final control = ValueNotifier(RemoteVolumeControl.adjustable);
  final got = <double>[];

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => control;

  @override
  Future<void> setVolume(double volume) async => got.add(volume);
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
      phone.container.listen(volumeFixedProvider, (_, fixed) => seen.add(fixed), fireImmediately: true);
      final controls = phone.container.read(videoPlayerProvider);
      expect(controls.volumeCanBeSet, isTrue, reason: 'nothing cast');

      final tv = _Tv();
      controls.startCasting(tv);
      async.elapse(const Duration(seconds: 2));
      expect(controls.isCasting, isTrue);
      expect(controls.volumeCanBeSet, isTrue, reason: 'not known yet: the controls stay');

      tv.control.value = RemoteVolumeControl.fixed;
      async.flushMicrotasks();
      expect(controls.volumeCanBeSet, isFalse);
      expect(phone.container.read(volumeFixedProvider), isTrue, reason: 'the same answer');

      tv.control.value = RemoteVolumeControl.adjustable;
      async.flushMicrotasks();
      expect(controls.volumeCanBeSet, isTrue);
      expect(phone.container.read(volumeFixedProvider), isFalse);
      expect(seen, [false, true, false]);
      world.server.close();
    });
  });

  test('a device that only takes up and down: keys, wheel and system send steps, and no level moves', () {
    FakeAsync(initialTime: DateTime.utc(2026, 11, 29)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final phone = SimMember(world, 'phone', Link.lan, prefs);
      phone.container.read(playBackModel.notifier).state = phone.lonelyModel(phone.firstEpisodes.first);
      async.elapse(const Duration(milliseconds: 100));
      final controls = phone.container.read(videoPlayerProvider);
      final tv = _Tv();
      controls.startCasting(tv);
      async.elapse(const Duration(seconds: 2));
      tv.control.value = RemoteVolumeControl.steps;
      async.flushMicrotasks();
      expect(phone.container.read(volumeControlProvider), RemoteVolumeControl.steps);
      expect(phone.container.read(volumeFixedProvider), isFalse, reason: 'there is something to show');
      tv.got.clear();

      final settings = phone.container.read(videoPlayerSettingsProvider.notifier);
      final level = phone.container.read(videoPlayerSettingsProvider).internalVolume;
      settings.steppedVolume(5);
      settings.steppedVolume(-5);
      controls.androidAdjustRemoteVolume(AndroidVolumeDirection.raise);
      controls.androidAdjustRemoteVolume(AndroidVolumeDirection.lower);
      controls.androidAdjustRemoteVolume(AndroidVolumeDirection.same);
      settings.setVolume(20);
      settings.toggleMute();
      controls.androidSetRemoteVolume(10);
      async.flushMicrotasks();
      expect(tv.got, ['up', 'down', 'up', 'down']);
      expect(phone.container.read(videoPlayerSettingsProvider).internalVolume, level);
      world.server.close();
    });
  });

  test('surround sound that goes out as it is, here: the kept level stays, and the player still has it', () {
    FakeAsync(initialTime: DateTime.utc(2026, 11, 29)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final pc = SimMember(world, 'pc', Link.lan, prefs);
      final controls = pc.container.read(videoPlayerProvider);
      final player = _Here();
      controls.setup(player);
      async.elapse(const Duration(seconds: 1));
      final settings = pc.container.read(videoPlayerSettingsProvider.notifier);
      double level() => pc.container.read(videoPlayerSettingsProvider).internalVolume;

      settings.setVolume(60);
      player.control.value = RemoteVolumeControl.fixed;
      async.flushMicrotasks();
      expect(controls.isCasting, isFalse);
      expect(pc.container.read(volumeFixedProvider), isTrue, reason: 'the controls hide');
      settings.setVolume(20);
      settings.steppedVolume(-5);
      settings.toggleMute();
      expect(level(), 60);

      // A film starting: the player is told the level whatever sounds now.
      player.got.clear();
      controls.setVolume(level());
      expect(player.got, [60]);

      player.control.value = RemoteVolumeControl.adjustable;
      async.flushMicrotasks();
      settings.steppedVolume(-5);
      expect(level(), 55);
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
