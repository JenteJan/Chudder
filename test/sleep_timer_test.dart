// The sleep timer and "Are you still watching?": playback fades away and
// pauses after a while or at the end of what plays, and goes on to the next
// item by itself only while somebody is there - out of a group first, so the
// others carry on.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/movie_model.dart';
import 'package:chudder/models/items/overview_model.dart';
import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sleep_timer_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

import 'widgets/syncplay/syncplay_fakes.dart';

/// A player that only remembers what it was told.
class _Wrapper extends MediaControlsWrapper {
  _Wrapper({required super.ref});

  bool casting = false;
  bool native = false;
  final fades = <double>[];
  var pauses = 0;
  var stops = 0;
  var nexts = 0;

  @override
  bool get isCasting => casting;

  @override
  bool get isNativePlayerActive => native;

  @override
  Future<void> setOutputFade(double factor) async => fades.add(factor);

  @override
  Future<void> pause() async => pauses++;

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> loadNextVideo() async => nexts++;
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref) {
    state = wrapper = _Wrapper(ref: ref);
  }

  late _Wrapper wrapper;
}

class _Helper extends PlaybackModelHelper {
  _Helper({required super.ref});

  final loaded = <(String, bool)>[];

  @override
  Future<PlaybackModel?> loadNewVideo(ItemBaseModel newItem, {bool finishedCurrent = false}) async {
    loaded.add((newItem.id, finishedCurrent));
    return null;
  }
}

final _film = MovieModel(
  originalTitle: 'Film',
  premiereDate: DateTime(2019),
  sortName: 'Film',
  status: '',
  name: 'Film',
  id: 'film',
  overview: const OverviewModel(),
  userData: const UserData(),
  parentId: null,
  playlistId: null,
  images: null,
  childCount: null,
  primaryRatio: null,
  parentImages: null,
  mediaStreams: MediaStreamsModel(versionStreams: const []),
  canDownload: false,
  canDelete: null,
);

PlaybackModel _playing(MovieModel item) => DirectPlaybackModel(
  item: item,
  queue: [item, item.copyWith(id: 'next')],
  media: const Media(url: 'film'),
  mediaStreams: item.mediaStreams,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences preferences;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
  });

  /// The app with [_film] playing; [answers] are what "Are you still
  /// watching?" gets, in turn.
  ({ProviderContainer container, _Wrapper player, FixedSyncPlay group, List<bool> asked}) app({
    bool inAGroup = false,
    List<bool> answers = const [],
  }) {
    final asked = <bool>[];
    final group = FixedSyncPlay(inAGroup ? inGroup() : SyncPlayState());
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        videoPlayerProvider.overrideWith(_Player.new),
        syncPlayProvider.overrideWith(() => group),
        playbackModelHelper.overrideWith((ref) => _Helper(ref: ref)),
        stillWatchingAskProvider.overrideWithValue(() async {
          final answer = answers[asked.length];
          asked.add(answer);
          return answer;
        }),
      ],
    );
    container.read(playBackModel.notifier).state = _playing(_film);
    container.read(mediaPlaybackProvider.notifier).state = MediaPlaybackModel(
      playing: true,
      position: const Duration(minutes: 10),
      duration: const Duration(minutes: 90),
    );
    final player = (container.read(videoPlayerProvider.notifier) as _Player).wrapper;
    return (container: container, player: player, group: group, asked: asked);
  }

  group('the sleep timer', () {
    test('fades the sound away at the end of its time, pauses, and puts the volume back', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app();
        container.read(sleepTimerProvider.notifier).setMinutes(15);
        expect(container.read(sleepTimerProvider)!.left, const Duration(minutes: 15));

        async.elapse(const Duration(minutes: 14, seconds: 49));
        expect(player.fades, isEmpty);
        expect(player.pauses, 0);

        async.elapse(const Duration(seconds: 12));
        expect(player.fades.first, lessThan(1));
        expect(player.fades.reversed.skip(1).first, 0, reason: 'silent at the end of the fade');
        expect(player.fades.last, 1, reason: 'the volume back for the next play');
        expect(player.pauses, 1);
        expect(container.read(sleepTimerProvider), isNull);
        container.dispose();
      });
    });

    test('turned off, it does nothing', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app();
        container.read(sleepTimerProvider.notifier).setMinutes(15);
        container.read(sleepTimerProvider.notifier).cancel();
        async.elapse(const Duration(hours: 1));
        expect(player.pauses, 0);
        container.dispose();
      });
    });

    test('closing the player turns a timer set to a length off, so it never stops what plays later', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app();
        container.read(sleepTimerProvider.notifier).setMinutes(30);
        async.elapse(const Duration(minutes: 10));
        container.read(playBackModel.notifier).state = null;
        expect(container.read(sleepTimerProvider), isNull);

        async.elapse(const Duration(minutes: 20));
        container.read(playBackModel.notifier).state = _playing(_film);
        async.elapse(const Duration(minutes: 30));
        expect(player.fades, isEmpty);
        expect(player.pauses, 0);
        container.dispose();
      });
    });

    test('turned off while the sound fades, the fade stops, the volume comes back and playback goes on', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app();
        container.read(sleepTimerProvider.notifier).setMinutes(15);
        async.elapse(const Duration(minutes: 14, seconds: 55));
        expect(player.fades, isNotEmpty);
        final fadedSoFar = player.fades.length;

        container.read(sleepTimerProvider.notifier).cancel();
        async.elapse(const Duration(seconds: 30));
        expect(player.fades.length, fadedSoFar + 1, reason: 'no further steps, only the volume back');
        expect(player.fades.last, 1);
        expect(player.pauses, 0);
        expect(container.read(sleepTimerProvider), isNull);

        // Set again afterwards, it still works.
        container.read(sleepTimerProvider.notifier).setMinutes(15);
        async.elapse(const Duration(minutes: 15, seconds: 1));
        expect(player.pauses, 1);
        container.dispose();
      });
    });

    test('set to the end of what plays, the next item does not start and playback pauses', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app();
        container.read(sleepTimerProvider.notifier).setEndOfItem();
        final gate = container.read(autoAdvanceGateProvider);
        bool? goesOn;
        gate.mayGoOn().then((value) => goesOn = value);
        async.elapse(const Duration(seconds: 11));
        expect(goesOn, isFalse);
        expect(player.pauses, 1);
        expect(container.read(sleepTimerProvider), isNull);
        container.dispose();
      });
    });

    test('set to the end of what plays, the fade starts in its last seconds', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app();
        container.read(sleepTimerProvider.notifier).setEndOfItem();
        final playback = container.read(mediaPlaybackProvider.notifier);
        playback.state = playback.state.copyWith(position: const Duration(minutes: 89, seconds: 40));
        async.elapse(const Duration(seconds: 1));
        expect(player.pauses, 0);
        playback.state = playback.state.copyWith(position: const Duration(minutes: 89, seconds: 51));
        async.elapse(const Duration(seconds: 11));
        expect(player.pauses, 1);
        container.dispose();
      });
    });

    test('in a group it takes this player out of the group, so the others play on', () {
      fakeAsync((async) {
        final (:container, :player, :group, asked: _) = app(inAGroup: true);
        container.read(sleepTimerProvider.notifier).setMinutes(30);
        async.elapse(const Duration(minutes: 31));
        expect(group.left, 1);
        expect(player.pauses, 1);
        container.dispose();
      });
    });

    test('while casting the device is paused without a fade, when the time is up', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app();
        player.casting = true;
        container.read(sleepTimerProvider.notifier).setMinutes(15);
        async.elapse(const Duration(minutes: 14, seconds: 59));
        expect(player.pauses, 0, reason: 'no ten seconds early: there is no fade to make room for');
        async.elapse(const Duration(seconds: 1));
        expect(player.fades, isEmpty);
        expect(player.pauses, 1);
        container.dispose();
      });
    });

    test('called off in the last seconds, the device plays on', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app();
        player.casting = true;
        container.read(sleepTimerProvider.notifier).setMinutes(15);
        async.elapse(const Duration(minutes: 14, seconds: 55));
        container.read(sleepTimerProvider.notifier).cancel();
        async.elapse(const Duration(minutes: 1));
        expect(player.pauses, 0);
        container.dispose();
      });
    });
  });

  group('the countdown on the screen of Android\'s own player', () {
    List<(String, bool)> countDown(
      FakeAsync async, {
      bool inAGroup = false,
      void Function(ProviderContainer container)? before,
      List<bool>? asks,
    }) {
      final (:container, :player, group: _, :asked) = app(inAGroup: inAGroup, answers: [false]);
      player.native = true;
      before?.call(container);
      player.onNextUpCountdownDone();
      async.flushMicrotasks();
      asks?.addAll(asked);
      expect(player.stops, 0);
      final loaded = (container.read(playbackModelHelper) as _Helper).loaded;
      container.dispose();
      return loaded;
    }

    test('goes on to the next', () {
      fakeAsync((async) => expect(countDown(async), [('next', true)]));
    });

    test('leaves a group where it is', () {
      fakeAsync((async) => expect(countDown(async, inAGroup: true), isEmpty));
    });

    test('stops at the end a sleep timer is set to', () {
      fakeAsync(
        (async) => expect(
          countDown(async, before: (container) => container.read(sleepTimerProvider.notifier).setEndOfItem()),
          isEmpty,
        ),
      );
    });

    test('does not ask whether anybody is watching under that screen, where nobody can answer', () {
      fakeAsync((async) {
        final asks = <bool>[];
        final loaded = countDown(
          async,
          asks: asks,
          before: (container) {
            container.read(videoPlayerSettingsProvider.notifier).setStillWatchingPrompt(true);
            container.read(viewerPresenceProvider).autoplayed = 20;
          },
        );
        expect(asks, isEmpty);
        expect(loaded, [('next', true)]);
      });
    });
  });

  group('are you still watching', () {
    Future<bool> goOn(FakeAsync async, ProviderContainer container) {
      final result = container.read(autoAdvanceGateProvider).mayGoOn();
      async.flushMicrotasks();
      return result;
    }

    test('is never asked with the setting off, its default', () {
      fakeAsync((async) {
        final (:container, :player, group: _, :asked) = app();
        expect(container.read(videoPlayerSettingsProvider).stillWatchingPrompt, isFalse);
        for (var i = 0; i < 10; i++) {
          goOn(async, container);
        }
        async.elapse(const Duration(hours: 5));
        goOn(async, container);
        expect(asked, isEmpty);
        expect(player.stops, 0);
        container.dispose();
      });
    });

    test('is asked after the set number of items in a row with nothing pressed', () {
      fakeAsync((async) {
        final (:container, :player, group: _, :asked) = app(answers: [true, false]);
        container.read(videoPlayerSettingsProvider.notifier).setStillWatchingPrompt(true);
        final presence = container.read(viewerPresenceProvider);
        bool? last;
        for (var i = 0; i < 3; i++) {
          goOn(async, container).then((value) => last = value);
          async.flushMicrotasks();
        }
        expect(asked, isEmpty, reason: 'three may play by themselves');
        expect(last, isTrue);

        goOn(async, container).then((value) => last = value);
        async.flushMicrotasks();
        expect(asked, [true]);
        expect(last, isTrue, reason: 'answered: it goes on, and the count starts again');
        expect(presence.autoplayed, 0);

        // Something pressed in between starts the count again too.
        for (var i = 0; i < 2; i++) {
          goOn(async, container);
        }
        presence.noteInput();
        for (var i = 0; i < 3; i++) {
          goOn(async, container);
        }
        async.flushMicrotasks();
        expect(asked, [true]);

        goOn(async, container).then((value) => last = value);
        async.flushMicrotasks();
        expect(asked, [true, false]);
        expect(last, isFalse);
        expect(player.stops, 1, reason: 'no answer stops playback');
        container.dispose();
      });
    });

    test('is asked after two and a half hours with nothing pressed, however few played', () {
      fakeAsync((async) {
        final (:container, player: _, group: _, :asked) = app(answers: [true]);
        container.read(videoPlayerSettingsProvider.notifier).setStillWatchingPrompt(true);
        container.read(viewerPresenceProvider);
        async.elapse(const Duration(hours: 2, minutes: 29));
        goOn(async, container);
        expect(asked, isEmpty);
        async.elapse(const Duration(minutes: 1));
        goOn(async, container);
        expect(asked, [true]);
        container.dispose();
      });
    });

    test('unanswered in a group, this player leaves the group and stops; the group is not stopped', () {
      fakeAsync((async) {
        final (:container, :player, :group, asked: _) = app(inAGroup: true, answers: [false]);
        container.read(videoPlayerSettingsProvider.notifier)
          ..setStillWatchingPrompt(true)
          ..setStillWatchingEpisodes(2);
        bool? last;
        for (var i = 0; i < 3; i++) {
          goOn(async, container).then((value) => last = value);
          async.flushMicrotasks();
        }
        expect(last, isFalse);
        expect(group.left, 1);
        expect(player.stops, 1);
        container.dispose();
      });
    });

    test('the small players go on through the same question', () {
      fakeAsync((async) {
        final (:container, :player, group: _, asked: _) = app(answers: [false]);
        container.read(videoPlayerSettingsProvider.notifier)
          ..setStillWatchingPrompt(true)
          ..setStillWatchingEpisodes(2);
        final gate = container.read(autoAdvanceGateProvider);
        for (var i = 0; i < 3; i++) {
          gate.nextByItself();
          async.flushMicrotasks();
        }
        expect(player.nexts, 2);
        expect(player.stops, 1);
        container.dispose();
      });
    });
  });
}
