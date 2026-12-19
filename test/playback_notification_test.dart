// The phone's playback notification: the line under the title says what the
// video is (it said "null"), one pair of arrows - previous and next - sits
// beside play, and the skips a headset sends do something.

import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/providers/user_data_updates_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'syncplay_sim/sim_world.dart';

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

  void playing(void Function(FakeAsync async, SimMember phone, MediaControlsWrapper controls) check) {
    FakeAsync(initialTime: DateTime.utc(2026, 11, 29)).run((async) {
      final world = SimWorld(Random(1), prefs);
      final phone = SimMember(world, 'phone', Link.lan, prefs);
      phone.container.read(playBackModel.notifier).state = phone.lonelyModel(phone.firstEpisodes.first);
      async.elapse(const Duration(milliseconds: 100));
      final controls = phone.container.read(videoPlayerProvider);
      controls.play();
      async.elapse(const Duration(milliseconds: 200));
      check(async, phone, controls);
      world.server.close();
    });
  }

  test('an episode names its show under the title, never "null"', () {
    playing((async, phone, controls) {
      final item = controls.mediaItem.value;
      final episode = phone.firstEpisodes.first as EpisodeModel;
      expect(item, isNotNull);
      expect(item!.artist, isNot(contains('null')));
      expect(item.artist, contains(episode.seriesName));
      expect(item.displaySubtitle, item.artist);
      expect(item.album, episode.seriesName);
    });
  });

  test('one pair of arrows: previous and next, never the skips as buttons too', () {
    playing((async, phone, controls) {
      final state = controls.playbackState.value;
      final actions = state.controls.map((control) => control.action).toList();
      expect(actions, isNot(contains(MediaAction.rewind)));
      expect(actions, isNot(contains(MediaAction.fastForward)));
      final play = actions.indexWhere((action) => action == MediaAction.pause || action == MediaAction.play);
      expect(state.androidCompactActionIndices, contains(play));
      // A headset's or a car's skips still work.
      expect(state.systemActions, containsAll([MediaAction.rewind, MediaAction.fastForward]));
    });
  });

  test('the skips move the video by the skip lengths', () {
    playing((async, phone, controls) {
      phone.sim.lastState = phone.sim.lastState.update(position: const Duration(minutes: 5));
      controls.fastForward();
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.position.inSeconds, closeTo(331, 1.5), reason: '30 s on, while it plays on');
      controls.rewind();
      async.elapse(const Duration(seconds: 1));
      expect(phone.sim.lastState.position.inSeconds, closeTo(322, 2), reason: '10 s back');
    });
  });

  // Stopped for the next item and the next item never came (its load failed,
  // or was left): the player still reports buffering, and that put the
  // session back on playing at position 0 - for hours, with the screen held
  // awake and Android's screensaver and sleep kept away.
  test('stopped between items, a late buffering report does not make it play again', () {
    playing((async, phone, controls) {
      expect(controls.playbackState.value.playing, isTrue);
      controls.stopForItemSwitch();
      async.elapse(const Duration(milliseconds: 100));
      expect(controls.playbackState.value.playing, isFalse);
      phone.sim.stall(const Duration(seconds: 2));
      async.elapse(const Duration(seconds: 6));
      expect(controls.playbackState.value.playing, isFalse, reason: 'the session says it plays');
    });
  });

  // A recovery replaces a stream that never opened: the player reads 0:00
  // (or the film before), and a stop reported there is the resume point
  // lost on the server.
  test('a switch away from a stream that never opened reports the stop where the item stood', () {
    playing((async, phone, controls) {
      final id = phone.firstEpisodes.first.id;
      phone.sim.lastState = phone.sim.lastState.update(position: Duration.zero);
      controls.stopForItemSwitch(stoppedAt: const Duration(minutes: 12));
      async.elapse(const Duration(seconds: 3));
      final noted = phone.container.read(userDataUpdatesProvider)?.byId[id];
      expect(noted?.playbackPositionTicks, const Duration(minutes: 12).inMicroseconds * 10);
      // Without it, the player's own reading, as before.
      phone.sim.lastState = phone.sim.lastState.update(position: const Duration(minutes: 7));
      controls.stopForItemSwitch();
      async.elapse(const Duration(seconds: 3));
      expect(
        phone.container.read(userDataUpdatesProvider)?.byId[id]?.playbackPositionTicks,
        const Duration(minutes: 7).inMicroseconds * 10,
      );
    });
  });
}
