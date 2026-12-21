// One "loading" for every play button: playback waits rather than plays,
// whatever it waits for. Opening and setting up show at once; a stall while
// playing only once it outlasts the hold-off, so a blip does not flash.

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/playback_loading_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';

import 'dpad/dpad_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  void update(MediaPlaybackModel Function(MediaPlaybackModel) change) =>
      container.read(mediaPlaybackProvider.notifier).update(change);

  bool loading() => container.read(playbackLoadingProvider);

  /// A container with [playbackLoadingProvider] kept alive, as a button does.
  void start({bool playing = true}) {
    container = ProviderContainer(overrides: playerFakes);
    container.listen(playbackLoadingProvider, (_, _) {});
    update((state) => state.copyWith(state: VideoPlayerState.fullScreen, playing: playing));
  }

  tearDown(() => container.dispose());

  test('playing, paused, nothing open: not loading', () {
    fakeAsync((async) {
      start();
      expect(loading(), isFalse);
      update((state) => state.copyWith(playing: false));
      async.elapse(const Duration(seconds: 1));
      expect(loading(), isFalse);
    });
  });

  test('opening shows at once, and goes when the first frame does', () {
    fakeAsync((async) {
      start(playing: false);
      update((state) => state.copyWith(awaitingFirstFrame: true, buffering: true));
      expect(loading(), isTrue, reason: 'an opening waits for no hold-off');
      // Still opening, paused or not: loading, not play.
      update((state) => state.copyWith(playing: true));
      expect(loading(), isTrue);
      update((state) => state.copyWith(awaitingFirstFrame: false, buffering: false));
      expect(loading(), isFalse);
    });
  });

  test('opened and held paused is not loading, and playing it is not either', () {
    fakeAsync((async) {
      start(playing: false);
      update((state) => state.copyWith(awaitingFirstFrame: true, buffering: true));
      async.elapse(const Duration(seconds: 5));
      expect(loading(), isTrue, reason: 'still opening');
      update((state) => state.copyWith(buffering: false, duration: const Duration(minutes: 90)));
      expect(loading(), isTrue, reason: 'between the open and the play');
      async.elapse(PlaybackLoading.heldAfter + const Duration(milliseconds: 10));
      expect(loading(), isFalse, reason: 'it waits for a play');
      update((state) => state.copyWith(playing: true, awaitingFirstFrame: false));
      expect(loading(), isFalse);
    });
  });

  test('setting up what plays next shows at once', () {
    fakeAsync((async) {
      start();
      update((state) => state.copyWith(preparing: true, playing: false));
      expect(loading(), isTrue);
      update((state) => state.copyWith(preparing: false));
      expect(loading(), isFalse);
    });
  });

  test('a stall while playing shows once it outlasts the hold-off, and goes with it', () {
    fakeAsync((async) {
      start();
      update((state) => state.copyWith(buffering: true));
      expect(loading(), isFalse, reason: 'a stall showed before the hold-off');
      async.elapse(PlaybackLoading.stallHoldOff - const Duration(milliseconds: 10));
      expect(loading(), isFalse);
      async.elapse(const Duration(milliseconds: 20));
      expect(loading(), isTrue, reason: 'a stall that lasted did not show');
      update((state) => state.copyWith(buffering: false));
      expect(loading(), isFalse, reason: 'the stall was over and it still showed');
    });
  });

  test('a blip shorter than the hold-off never shows, however often it comes', () {
    fakeAsync((async) {
      start();
      final seen = <bool>[];
      container.listen(playbackLoadingProvider, (_, next) => seen.add(next));
      for (var i = 0; i < 5; i++) {
        update((state) => state.copyWith(buffering: true));
        async.elapse(const Duration(milliseconds: 200));
        update((state) => state.copyWith(buffering: false));
        async.elapse(const Duration(milliseconds: 200));
      }
      expect(seen, isEmpty, reason: 'a blip flashed the spinner');
    });
  });

  test('buffering while paused by choice is not loading', () {
    fakeAsync((async) {
      start(playing: false);
      update((state) => state.copyWith(buffering: true));
      async.elapse(const Duration(seconds: 2));
      expect(loading(), isFalse);
      // Paused in the middle of a stall that showed: it goes.
      update((state) => state.copyWith(playing: true));
      async.elapse(const Duration(seconds: 1));
      expect(loading(), isTrue);
      update((state) => state.copyWith(playing: false));
      expect(loading(), isFalse);
    });
  });

  test('an opening that ends in a stall carries on without a gap', () {
    fakeAsync((async) {
      start();
      final seen = <bool>[];
      container.listen(playbackLoadingProvider, (_, next) => seen.add(next));
      update((state) => state.copyWith(awaitingFirstFrame: true, buffering: true));
      async.elapse(const Duration(seconds: 1));
      // Taken as played (a second of it) while the player still buffers.
      update((state) => state.copyWith(awaitingFirstFrame: false));
      expect(loading(), isTrue);
      update((state) => state.copyWith(buffering: false));
      expect(seen, [true, false], reason: 'the spinner went and came back between the two');
    });
  });

  test('an error is never loading', () {
    fakeAsync((async) {
      start();
      update((state) => state.copyWith(awaitingFirstFrame: true, preparing: true, buffering: true));
      async.elapse(const Duration(seconds: 1));
      expect(loading(), isTrue);
      update((state) => state.copyWith(errorPlaying: true));
      expect(loading(), isFalse);
    });
  });

  test('whilePreparing holds preparing for as long as any set-up runs', () {
    fakeAsync((async) {
      start();
      final player = container.read(videoPlayerProvider.notifier);
      final first = Completer<void>();
      final second = Completer<void>();
      unawaited(player.whilePreparing(() => first.future));
      unawaited(player.whilePreparing(() => second.future));
      async.flushMicrotasks();
      expect(container.read(mediaPlaybackProvider).preparing, isTrue);
      expect(loading(), isTrue);
      first.complete();
      async.flushMicrotasks();
      expect(container.read(mediaPlaybackProvider).preparing, isTrue, reason: 'the first to end cleared it');
      second.complete();
      async.flushMicrotasks();
      expect(container.read(mediaPlaybackProvider).preparing, isFalse);
      expect(loading(), isFalse);
    });
  });

  test('whilePreparing ends with a set-up that fails', () {
    fakeAsync((async) {
      start();
      final player = container.read(videoPlayerProvider.notifier);
      Object? error;
      player.whilePreparing<void>(() async => throw StateError('no server')).catchError((Object e) => error = e);
      async.flushMicrotasks();
      expect(error, isA<StateError>());
      expect(container.read(mediaPlaybackProvider).preparing, isFalse);
      expect(loading(), isFalse);
    });
  });
}
