// Every way playback starts or resumes makes this app the one the system's
// media keys, headset buttons and media flyout talk to - as a press of play
// after a pause does - and tells the session it plays. Each start below ends
// with the keys taken (a fake stands in for Windows' media session and
// Android's audio focus) and the session's state on playing.

import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/providers/remote_control/remote_commands.dart';
import 'package:chudder/providers/remote_control/remote_control_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'syncplay_sim/sim_world.dart';

/// Stands in for the system: counts what it is asked for.
class _FakeKeys implements SystemMediaKeys {
  int taken = 0;
  int released = 0;

  /// Takes that asked for the audio focus too.
  int focusTaken = 0;

  /// Whether the system has the keys with this app, after the last take or
  /// release to finish.
  bool held = false;

  /// When set, a take finishes only once this completes.
  Completer<void>? slowTake;

  @override
  Future<void> take({required bool audioFocus}) async {
    taken++;
    if (audioFocus) focusTaken++;
    await slowTake?.future;
    held = true;
  }

  @override
  Future<void> release() async {
    released++;
    held = false;
  }
}

/// Android's own player, which takes the audio focus itself.
class _OwnFocus extends SimPlayer {
  _OwnFocus() : super(Random(2));

  @override
  bool get takesAudioFocus => true;
}

/// A cast device as the wrapper sees it.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  MediaControlsWrapper.useSystemMediaSession = false;

  late SharedPreferences prefs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  /// A phone with the fake system under its wrapper.
  void phone(
    void Function(
      FakeAsync async,
      SimWorld world,
      SimMember phone,
      _FakeKeys keys,
    )
    body,
  ) {
    FakeAsync(initialTime: DateTime.utc(2026, 12, 16, 20)).run((async) {
      final world = SimWorld(Random(3), prefs);
      final member = SimMember(world, 'phone', Link.lan, prefs);
      world.members.add(member);
      final keys = _FakeKeys();
      member.container.read(videoPlayerProvider).systemMediaKeys = keys;
      async.elapse(const Duration(milliseconds: 100));
      body(async, world, member, keys);
      world.server.close();
    });
  }

  MediaControlsWrapper controlsOf(SimMember m) =>
      m.container.read(videoPlayerProvider);

  /// The keys were taken since [before], and the session says it plays what
  /// the player plays.
  void expectActive(
    SimMember m,
    _FakeKeys keys,
    int before, {
    String? because,
  }) {
    expect(
      m.sim.lastState.playing,
      isTrue,
      reason: 'the player plays${because == null ? '' : ' ($because)'}',
    );
    expect(
      keys.taken,
      greaterThan(before),
      reason:
          'the media keys were taken${because == null ? '' : ' ($because)'}',
    );
    final controls = controlsOf(m);
    expect(
      controls.playbackState.value.playing,
      isTrue,
      reason: 'the session says it plays',
    );
    expect(
      controls.mediaItem.value?.id,
      m.model?.item.id,
      reason: 'the session names what plays',
    );
  }

  /// Plays the first episode from a play button, and pauses it a while later.
  void playThenPause(FakeAsync async, SimMember m) {
    unawaited(
      m.player.loadPlaybackItem(
        m.lonelyModel(m.firstEpisodes.first),
        Duration.zero,
        openFullScreen: true,
      ),
    );
    async.elapse(const Duration(seconds: 3));
    unawaited(controlsOf(m).pause());
    async.elapse(const Duration(seconds: 2));
    expect(m.sim.lastState.playing, isFalse);
  }

  test('a player that takes the audio focus itself is not robbed of it', () {
    phone((async, world, m, keys) {
      controlsOf(m).debugPlayer = _OwnFocus();
      playThenPause(async, m);
      unawaited(controlsOf(m).play());
      async.elapse(const Duration(seconds: 2));
      expect((keys.taken > 0, keys.focusTaken), (true, 0));
    });
  });

  test(
    'a play button: the keys are taken once for the start, not on every tick',
    () {
      phone((async, world, m, keys) {
        unawaited(
          m.player.loadPlaybackItem(
            m.lonelyModel(m.firstEpisodes.first),
            Duration.zero,
            openFullScreen: true,
          ),
        );
        async.elapse(const Duration(seconds: 5));
        expectActive(m, keys, 0);
        expect(keys.taken, 1);
      });
    },
  );

  test('play after a pause takes the keys back', () {
    phone((async, world, m, keys) {
      playThenPause(async, m);
      final before = keys.taken;
      unawaited(controlsOf(m).play());
      async.elapse(const Duration(seconds: 1));
      expectActive(m, keys, before);
    });
  });

  test('a start after a stop while playing takes the keys again', () {
    phone((async, world, m, keys) {
      unawaited(
        m.player.loadPlaybackItem(
          m.lonelyModel(m.firstEpisodes.first),
          Duration.zero,
          openFullScreen: true,
        ),
      );
      async.elapse(const Duration(seconds: 3));
      // Stopped while it plays: the stop used to swallow the player's own
      // report, and the keys stayed counted as taken for the next start.
      unawaited(controlsOf(m).stop());
      async.elapse(const Duration(seconds: 3));
      expect(keys.released, greaterThan(0), reason: 'a stop gives the keys up');
      final before = keys.taken;
      unawaited(
        m.player.loadPlaybackItem(
          m.lonelyModel(m.firstEpisodes[1]),
          Duration.zero,
          openFullScreen: true,
        ),
      );
      async.elapse(const Duration(seconds: 5));
      expectActive(m, keys, before);
    });
  });

  test('a stop while the keys are still being taken leaves them given up', () {
    phone((async, world, m, keys) {
      final take = keys.slowTake = Completer<void>();
      unawaited(
        m.player.loadPlaybackItem(
          m.lonelyModel(m.firstEpisodes.first),
          Duration.zero,
          openFullScreen: true,
        ),
      );
      async.elapse(const Duration(seconds: 3));
      expect(keys.taken, 1, reason: 'the take is on its way');
      unawaited(controlsOf(m).stop());
      async.elapse(const Duration(seconds: 1));
      take.complete();
      async.elapse(const Duration(seconds: 1));
      expect(keys.held, isFalse, reason: 'the take that finished after the stop was given up again');
    });
  });

  test('casting: a play there takes the keys, not the audio focus of what plays here', () {
    phone((async, world, m, keys) {
      playThenPause(async, m);
      final controls = controlsOf(m);
      final taken = keys.taken;
      final focus = keys.focusTaken;
      final tv = _Tv();
      unawaited(controls.startCasting(tv));
      async.elapse(const Duration(seconds: 2));
      expect(controls.isCasting, isTrue);
      unawaited(tv.play());
      async.elapse(const Duration(seconds: 1));
      expect(keys.taken, greaterThan(taken), reason: 'the remote controls still follow the cast');
      expect(keys.focusTaken, focus, reason: 'nothing plays on this device to take the sound for');
    });
  });

  test('the next episode, going on by itself at the end, takes the keys', () {
    phone((async, world, m, keys) {
      final show = m.firstEpisodes;
      final first = show.first;
      final model = DirectPlaybackModel(
        item: first,
        media: Media(url: 'sim://${first.id}'),
        queue: show,
      );
      unawaited(
        m.player.loadPlaybackItem(model, Duration.zero, openFullScreen: true),
      );
      async.elapse(const Duration(seconds: 3));
      final before = keys.taken;
      final next = m.model!.nextVideo;
      expect(next, isNotNull);
      unawaited(m.helper.loadNewVideo(next!, finishedCurrent: true));
      async.elapse(const Duration(seconds: 5));
      expect(m.model?.item.id, next.id);
      expectActive(m, keys, before);
    });
  });

  test(
    'a player that starts by itself - no play asked of the wrapper - takes the keys',
    () {
      phone((async, world, m, keys) {
        playThenPause(async, m);
        final before = keys.taken;
        // As the music queue's steps, a native player's own button, or a cast
        // device reporting it plays.
        unawaited(m.sim.play());
        async.elapse(const Duration(seconds: 1));
        expectActive(m, keys, before);
      });
    },
  );

  test('the play/pause toggle takes the keys as play does', () {
    phone((async, world, m, keys) {
      playThenPause(async, m);
      final before = keys.taken;
      unawaited(controlsOf(m).playOrPause());
      async.elapse(const Duration(seconds: 1));
      expectActive(m, keys, before);
    });
  });

  test("another Jellyfin app's unpause takes the keys", () {
    phone((async, world, m, keys) {
      playThenPause(async, m);
      final before = keys.taken;
      unawaited(
        m.container
            .read(remoteControlProvider)
            .playstate(const RemotePlaystateCommand(RemotePlaystate.unpause)),
      );
      async.elapse(const Duration(seconds: 1));
      expectActive(m, keys, before);
    });
  });

  test("another Jellyfin app's play/pause, from paused, takes the keys", () {
    phone((async, world, m, keys) {
      playThenPause(async, m);
      final before = keys.taken;
      unawaited(
        m.container
            .read(remoteControlProvider)
            .playstate(const RemotePlaystateCommand(RemotePlaystate.playPause)),
      );
      async.elapse(const Duration(seconds: 1));
      expectActive(m, keys, before);
    });
  });

  group('SyncPlay', () {
    /// In a group of one, with the show queued and playing.
    void inGroup(FakeAsync async, SimMember m) {
      unawaited(() async {
        await m.sync.connect();
        await m.sync.createGroup('sim');
      }());
      async.elapse(const Duration(seconds: 5));
      expect(m.group.isInGroup, isTrue);
      unawaited(
        m.sync.setNewQueue(
          itemIds: [for (var i = 0; i < episodeCount; i++) 'ep$i'],
          playingItemPosition: 0,
        ),
      );
      async.elapse(const Duration(seconds: 15));
    }

    test("the group's start takes the keys", () {
      phone((async, world, m, keys) {
        inGroup(async, m);
        expectActive(m, keys, 0, because: 'the group started playing');
      });
    });

    test("the group's unpause takes the keys", () {
      phone((async, world, m, keys) {
        inGroup(async, m);
        unawaited(m.sync.requestPause());
        async.elapse(const Duration(seconds: 3));
        expect(m.sim.lastState.playing, isFalse);
        final before = keys.taken;
        unawaited(m.sync.requestUnpause());
        async.elapse(const Duration(seconds: 5));
        expectActive(m, keys, before, because: 'the group resumed');
      });
    });

    test("the group's next episode takes the keys", () {
      phone((async, world, m, keys) {
        inGroup(async, m);
        final before = keys.taken;
        unawaited(m.sync.requestNextItem());
        async.elapse(const Duration(seconds: 15));
        expect(m.model?.item.id, 'ep1');
        expectActive(m, keys, before, because: 'the group went on');
      });
    });
  });
}
