// A subtitle timing and a cast: the player here is parked meanwhile, and
// gets back the timing of what plays by then, not of what played before.

import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/providers/subtitles/subtitle_timing_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'syncplay_sim/sim_world.dart';

/// Moves subtitles itself, as mpv does.
class _Local extends SimPlayer {
  _Local() : super(Random(2));

  SubtitleTimeMap timing = SubtitleTimeMap.identity;

  @override
  bool get supportsSubtitleDelay => true;

  @override
  Future<void> setSubtitleTiming(SubtitleTimeMap map) async => timing = map;

  /// Every file starts at its own timing.
  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) {
    timing = SubtitleTimeMap.identity;
    return super.loadVideo(url, play, startPosition: startPosition);
  }
}

class _Tv extends SimPlayer implements RemotePlayer {
  _Tv() : super(Random(2));

  @override
  String get deviceName => 'TV';

  @override
  bool get reportsOwnProgress => false;

  @override
  int? get remoteVolumeLevel => null;

  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => ValueNotifier(RemoteVolumeControl.unknown);

  @override
  bool get canLeavePlaying => false;

  @override
  bool? get transcoding => null;

  @override
  Future<void> leave() async {}
}

PlaybackModel _playing(ItemBaseModel item) => DirectPlaybackModel(
  item: item,
  media: Media(url: 'sim://${item.id}'),
  queue: [item],
  mediaStreams: MediaStreamsModel(
    versionStreamIndex: 0,
    defaultSubStreamIndex: 3,
    versionStreams: [
      VersionStreamModel(
        name: 'file',
        index: 0,
        defaultAudioStreamIndex: null,
        defaultSubStreamIndex: 3,
        videoStreams: const [],
        audioStreams: const [],
        subStreams: [
          SubStreamModel(
            name: 'English',
            id: '3',
            title: 'English',
            displayTitle: 'English',
            language: 'eng',
            codec: 'subrip',
            isDefault: true,
            isExternal: false,
            index: 3,
          ),
        ],
      ),
    ],
  ),
);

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

  /// An episode playing on [local], on a virtual clock. A stream let go of
  /// answers on the real event loop, which is let in between the steps.
  Future<void> run(
    Future<void> Function(
      SimMember pc,
      _Local local,
      Future<void> Function(void Function() act, Duration length) go,
    )
    check,
  ) async {
    final time = FakeAsync(initialTime: DateTime.utc(2026, 12, 27));
    late final SimMember pc;
    late final SimWorld world;
    final local = _Local();
    Future<void> go(void Function() act, Duration length) async {
      time.run((_) => act());
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
        time.elapse(length ~/ 20);
      }
    }

    await go(() {
      world = SimWorld(Random(3), prefs);
      pc = SimMember(world, 'pc', Link.lan, prefs);
      world.members.add(pc);
      unawaited(pc.container.read(videoPlayerProvider).setup(local));
      pc.container.read(subtitleTimingProvider);
      pc.container.read(playBackModel.notifier).state = _playing(pc.firstEpisodes.first);
    }, const Duration(seconds: 1));
    await check(pc, local, go);
    time.run((_) => world.server.close());
  }

  test('a delay set for one episode is gone in the next, played after a cast', () async {
    await run((pc, local, go) async {
      final controls = pc.container.read(videoPlayerProvider);
      const delay = Duration(seconds: 2);
      await go(
        () => pc.container.read(subtitleTimingProvider.notifier).set(delay),
        const Duration(seconds: 1),
      );
      expect(local.timing.offset, delay);

      await go(() => controls.startCasting(_Tv()), const Duration(seconds: 5));
      expect(controls.isCasting, isTrue);
      await go(
        () => pc.container.read(playBackModel.notifier).state = _playing(pc.firstEpisodes[1]),
        const Duration(seconds: 1),
      );
      await go(controls.stopCasting, const Duration(seconds: 10));
      expect(controls.isCasting, isFalse);
      expect(pc.container.read(subtitleTimingProvider).delay, Duration.zero);
      expect(local.timing, SubtitleTimeMap.identity);
    });
  });

  test('a correction settled while casting is there once the film is back', () async {
    await run((pc, local, go) async {
      final controls = pc.container.read(videoPlayerProvider);
      const correction = SubtitleTimeMap(offset: Duration(seconds: 3));
      await go(() => controls.startCasting(_Tv()), const Duration(seconds: 5));
      await go(
        () => pc.container.read(subtitleTimingProvider.notifier).correct(correction),
        const Duration(seconds: 1),
      );
      await go(controls.stopCasting, const Duration(seconds: 10));
      expect(controls.isCasting, isFalse);
      expect(local.timing, correction);
    });
  });
}
