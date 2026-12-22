import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/airplay_output.dart';
import 'package:chudder/wrappers/players/airplay_video_player.dart';

class _Output implements AirPlayOutput {
  _Output({bool? onTelevision}) : state = ValueNotifier(AirPlayOutputState(onTelevision: onTelevision));

  @override
  final ValueNotifier<AirPlayOutputState> state;
  final closed = StreamController<void>.broadcast(sync: true);
  final calls = <String>[];

  @override
  Stream<void> get pickerClosed => closed.stream;

  void tell({bool? onTelevision, bool playing = false, String? error, bool completed = false}) =>
      state.value = AirPlayOutputState(
        ready: true,
        playing: playing,
        onTelevision: onTelevision,
        error: error,
        completed: completed,
        position: const Duration(seconds: 61),
        duration: const Duration(minutes: 14),
      );

  @override
  Future<void> load(String url, {Duration start = Duration.zero}) async => calls.add('load ${start.inSeconds}');
  @override
  Future<void> present() async => calls.add('present');
  @override
  Future<void> play() async => calls.add('play');
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> seek(Duration position) async => calls.add('seek ${position.inSeconds}');
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> dispose() async => calls.add('dispose');
}

void main() {
  late int ended;

  AirPlayVideoPlayer start(FakeAsync async, _Output output, {bool play = true}) {
    ended = 0;
    late AirPlayVideoPlayer player;
    AirPlayVideoPlayer.connect(
      streamBuilder: ({audioStreamIndex, subtitleStreamIndex}) async => 'http://server/master.m3u8',
      onSessionEnded: () => ended++,
      output: output,
    ).then((value) => player = value);
    async.flushMicrotasks();
    player.loadVideo('', play, startPosition: const Duration(seconds: 60));
    async.flushMicrotasks();
    return player;
  }

  test('Nothing plays until a television has the picture', () {
    fakeAsync((async) {
      final output = _Output(onTelevision: false);
      final player = start(async, output);
      expect(output.calls, ['load 60']);
      expect(player.lastState.buffering, isTrue);

      output.tell(onTelevision: true);
      expect(output.calls, ['load 60', 'play']);
      output.tell(onTelevision: true, playing: true);
      expect(output.calls, ['load 60', 'play'], reason: 'started once');
      expect(player.lastState.buffering, isFalse);
      expect(player.lastState.position, const Duration(seconds: 61));
    });
  });

  test('A paused film stays paused on the television', () {
    fakeAsync((async) {
      final output = _Output(onTelevision: false);
      final player = start(async, output, play: false);
      output.tell(onTelevision: true);
      expect(output.calls, ['load 60']);
      expect(player.lastState.playing, isFalse);
    });
  });

  test('Closing the picker without a choice ends the session, once', () {
    fakeAsync((async) {
      final output = _Output(onTelevision: false);
      start(async, output);
      output.closed.add(null);
      async.elapse(AirPlayVideoPlayer.televisionGrace ~/ 2);
      expect(ended, 0);
      async.elapse(AirPlayVideoPlayer.televisionGrace);
      expect(ended, 1);
      output.closed.add(null);
      async.elapse(AirPlayVideoPlayer.televisionGrace * 2);
      expect(ended, 1);
    });
  });

  test('A television that takes the picture just after the picker closes is kept', () {
    fakeAsync((async) {
      final output = _Output(onTelevision: false);
      start(async, output);
      output.closed.add(null);
      async.elapse(AirPlayVideoPlayer.televisionGrace ~/ 2);
      output.tell(onTelevision: true);
      async.elapse(AirPlayVideoPlayer.televisionGrace * 2);
      expect(ended, 0);
    });
  });

  test('A lost television pauses, may come back, and else ends the session', () {
    fakeAsync((async) {
      final output = _Output(onTelevision: false);
      start(async, output);
      output.tell(onTelevision: true, playing: true);
      output.calls.clear();
      output.tell(onTelevision: false, playing: true);
      expect(output.calls, ['pause']);
      output.tell(onTelevision: true);
      expect(output.calls, ['pause', 'play']);
      async.elapse(AirPlayVideoPlayer.televisionGrace * 2);
      expect(ended, 0);

      output.tell(onTelevision: false);
      async.elapse(AirPlayVideoPlayer.televisionGrace * 2);
      expect(ended, 1);
    });
  });

  test('A player that does not tell about televisions just plays (iOS)', () {
    fakeAsync((async) {
      final output = _Output();
      start(async, output);
      expect(output.calls, ['load 60', 'play']);
      async.elapse(const Duration(minutes: 1));
      expect(ended, 0);
      output.tell(error: 'gone');
      expect(ended, 1);
    });
  });

  group('The television is chosen first', () {
    late AirPlayVideoPlayer player;
    String? outcome;

    _Output choose(FakeAsync async) {
      outcome = null;
      ended = 0;
      final output = _Output(onTelevision: false);
      AirPlayVideoPlayer.connect(
        streamBuilder: ({audioStreamIndex, subtitleStreamIndex}) async => 'http://server/master.m3u8',
        onSessionEnded: () => ended++,
        output: output,
      ).then((value) => player = value);
      async.flushMicrotasks();
      player
          .takeTelevision(const Duration(seconds: 60))
          .then((_) => outcome = 'taken', onError: (_) => outcome = 'given up');
      async.flushMicrotasks();
      output.tell(onTelevision: false);
      return output;
    }

    test('the list may be closed and opened again, and the film starts once', () {
      fakeAsync((async) {
        final output = choose(async);
        expect(output.calls, ['load 60', 'present']);
        output.closed.add(null);
        async.elapse(const Duration(minutes: 5));
        expect((outcome, ended), (null, 0), reason: 'no hurry');
        player.chooseTelevision();
        output.tell(onTelevision: true);
        async.flushMicrotasks();
        expect(outcome, 'taken');
        expect(output.calls, isNot(contains('play')));

        output.calls.clear();
        player.loadVideo('', true, startPosition: const Duration(seconds: 60));
        async.flushMicrotasks();
        expect(output.calls, ['play'], reason: 'what was loaded is kept');
      });
    });

    test('giving up or a stream that fails ends the wait', () {
      fakeAsync((async) {
        choose(async);
        player.dispose();
        async.flushMicrotasks();
        expect((outcome, ended), ('given up', 0));

        choose(async).tell(onTelevision: false, error: 'gone');
        async.flushMicrotasks();
        expect((outcome, ended), ('given up', 0));
      });
    });
  });
}
