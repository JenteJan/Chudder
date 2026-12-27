// The keys that step through a paused film: the next and previous chapter,
// and one frame at a time.

import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'syncplay_sim/sim_world.dart';

MediaStreamsModel _streams({required bool video}) => MediaStreamsModel(
  versionStreamIndex: 0,
  versionStreams: [
    VersionStreamModel(
      name: 'file',
      index: 0,
      defaultAudioStreamIndex: null,
      defaultSubStreamIndex: null,
      videoStreams: [
        if (video)
          VideoStreamModel(
            name: 'video',
            codec: 'h264',
            isDefault: true,
            isExternal: false,
            index: 0,
            videoDoViTitle: null,
            videoRangeType: null,
            bitRate: null,
            width: 1920,
            height: 1080,
            frameRate: 25,
          ),
      ],
      audioStreams: const [],
      subStreams: const [],
    ),
  ],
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

  /// A film with chapters at 0:00 and 0:02, playing for [length], then paused.
  void paused(Duration length, void Function(FakeAsync async, SimMember pc) check, {bool video = true}) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 27)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final pc = SimMember(world, 'pc', Link.lan, prefs);
      world.members.add(pc);
      final item = pc.firstEpisodes.first;
      unawaited(
        pc.player.loadPlaybackItem(
          DirectPlaybackModel(
            item: item,
            media: Media(url: 'sim://${item.id}'),
            queue: [item],
            mediaStreams: _streams(video: video),
            chapters: [
              Chapter(name: 'one', imageUrl: '', startPosition: Duration.zero),
              Chapter(name: 'two', imageUrl: '', startPosition: const Duration(seconds: 2)),
            ],
          ),
          Duration.zero,
          openFullScreen: true,
        ),
      );
      async.elapse(length);
      unawaited(pc.container.read(videoPlayerProvider).pause());
      async.elapse(const Duration(seconds: 1));
      expect(pc.sim.lastState.playing, isFalse);
      check(async, pc);
      world.server.close();
    });
  }

  test('the next chapter in the last one leaves the film where it is', () {
    paused(const Duration(seconds: 8), (async, pc) {
      final stood = pc.sim.position;
      expect(stood, greaterThan(const Duration(seconds: 5)));
      pc.container.read(videoPlayerSettingsProvider.notifier).nextChapter();
      async.elapse(const Duration(seconds: 1));
      expect(pc.sim.position, stood);
      pc.container.read(videoPlayerSettingsProvider.notifier).prevChapter();
      async.elapse(const Duration(seconds: 1));
      expect(pc.sim.position, Duration.zero);
      pc.container.read(videoPlayerSettingsProvider.notifier).nextChapter();
      async.elapse(const Duration(seconds: 1));
      expect(pc.sim.position, const Duration(seconds: 2));
    });
  });

  test('a frame step moves one frame from the picture on screen, also the first', () {
    paused(const Duration(milliseconds: 6300), (async, pc) {
      const frame = Duration(milliseconds: 40);
      final stood = pc.sim.position;
      expect(pc.player.playbackState.position, isNot(stood), reason: "the screen's copy runs behind");
      pc.player.stepFrames(1);
      async.elapse(const Duration(seconds: 1));
      expect(pc.sim.position, stood + frame);
      // Faster than the seeks land: each counts.
      pc.player.stepFrames(1);
      pc.player.stepFrames(1);
      async.elapse(const Duration(seconds: 1));
      expect(pc.sim.position, stood + frame * 3);
      pc.player.stepFrames(-1);
      async.elapse(const Duration(seconds: 1));
      expect(pc.sim.position, stood + frame * 2);
    });
  });

  // What the next-up card's countdown tells a pause from the end by.
  test('at the end of the film the app knows it ended, and no longer once it goes back', () {
    paused(const Duration(seconds: 4), (async, pc) {
      final player = pc.container.read(videoPlayerProvider);
      expect(pc.player.playbackState.completed, isFalse);
      unawaited(player.seek(episodeLength - const Duration(seconds: 2)));
      unawaited(player.play());
      async.elapse(const Duration(seconds: 4));
      expect(pc.player.playbackState.completed, isTrue);
      unawaited(player.seek(Duration.zero));
      async.elapse(const Duration(seconds: 2));
      expect(pc.player.playbackState.completed, isFalse);
    });
  });

  test('a file without a picture has no frames to step', () {
    paused(video: false, const Duration(seconds: 4), (async, pc) {
      final stood = pc.sim.position;
      pc.player.stepFrames(1);
      async.elapse(const Duration(seconds: 1));
      expect(pc.sim.position, stood);
    });
  });
}
