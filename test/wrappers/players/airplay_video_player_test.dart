import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/wrappers/players/airplay_output.dart';
import 'package:chudder/wrappers/players/airplay_video_player.dart';
import 'package:chudder/wrappers/players/cast/handed_out_conversions.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';

Future<RemoteStream?> _streams({
  int? audioStreamIndex,
  int? subtitleStreamIndex,
  int? maxBitrate,
  Duration? startPosition,
  CastStreamStep step = CastStreamStep.original,
  bool subtitlePicked = false,
}) async => RemoteStream('http://server/${step.name}', transcoding: true, format: 'hevc', step: step);

class _Output implements AirPlayOutput {
  _Output({bool onTelevision = false}) : state = ValueNotifier(AirPlayOutputState(onTelevision: onTelevision));

  @override
  final ValueNotifier<AirPlayOutputState> state;
  final closed = StreamController<void>.broadcast(sync: true);
  final calls = <String>[];

  @override
  Stream<void> get pickerClosed => closed.stream;

  void tell({bool onTelevision = false, bool playing = false, String? error, bool completed = false, int at = 61}) =>
      state.value = AirPlayOutputState(
        ready: true,
        playing: playing,
        onTelevision: onTelevision,
        error: error,
        completed: completed,
        position: Duration(seconds: at),
        duration: const Duration(minutes: 14),
      );

  final urls = <String>[];
  @override
  Future<void> load(String url, {Duration start = Duration.zero, int? subtitle}) async {
    urls.add(url.split('/').last);
    calls.add('load ${start.inSeconds}');
    state.value = AirPlayOutputState(onTelevision: state.value.onTelevision, position: start);
  }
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

class _NoPlaybackModel extends Fake implements PlaybackModel {}

void main() {
  late int ended;
  late List<(String, CastStreamStep)> learned;

  AirPlayVideoPlayer start(FakeAsync async, _Output output, {bool play = true}) {
    ended = 0;
    learned = [];
    late AirPlayVideoPlayer player;
    AirPlayVideoPlayer.connect(
      streamBuilder: _streams,
      ladder: RemoteStreamLadder(onLearned: (format, step) => learned.add((format, step))),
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

  test('Another quality is a new stream at the same place, once', () {
    fakeAsync((async) {
      final caps = <int?>[];
      final output = _Output(onTelevision: true);
      late AirPlayVideoPlayer player;
      AirPlayVideoPlayer.connect(
        streamBuilder: (
            {audioStreamIndex,
            subtitleStreamIndex,
            maxBitrate,
            startPosition,
            step = CastStreamStep.original,
            subtitlePicked = false}) {
          caps.add(maxBitrate);
          return _streams(step: step);
        },
        ladder: RemoteStreamLadder(),
        initialMaxBitrate: 8000000,
        onSessionEnded: () {},
        output: output,
      ).then((value) => player = value);
      async.flushMicrotasks();
      player.loadVideo('', true, startPosition: const Duration(seconds: 60));
      async.flushMicrotasks();
      output.tell(onTelevision: true, playing: true, at: 75);

      player.setMaxBitrate(420000);
      async.flushMicrotasks();
      player.setMaxBitrate(420000);
      async.flushMicrotasks();
      expect(caps, [8000000, 420000]);
      expect(output.calls.where((call) => call.startsWith('load')), ['load 60', 'load 75']);

      output.tell(onTelevision: true, playing: true, at: 75);
      player.setMaxBitrate(null);
      async.flushMicrotasks();
      expect(caps.last, isNull);

      player.setMaxBitrate(420000);
      async.flushMicrotasks();
      player.syncTrackSelection(maxBitrate: castOriginalBitrate);
      player.loadVideo('', true);
      async.flushMicrotasks();
      expect(caps.last, castOriginalBitrate, reason: 'the next film has its own quality');
      player.dispose();
      async.flushMicrotasks();
    });
  });

  test('A track that plays already is no new stream', () {
    fakeAsync((async) {
      final output = _Output(onTelevision: true);
      final player = start(async, output);
      final model = _NoPlaybackModel();
      final subtitle = SubStreamModel.no().copyWith(index: 3);
      player.setSubtitleTrack(subtitle, model);
      async.flushMicrotasks();
      expect(output.urls, hasLength(2));
      player.setSubtitleTrack(subtitle, model);
      async.flushMicrotasks();
      expect(output.urls, hasLength(2));
    });
  });

  test('The conversion before is thrown away once the next one plays, the last one at the end', () async {
    final asked = <String>[];
    late AirPlayVideoPlayer player;
    fakeAsync((async) {
      var made = 0;
      final output = _Output(onTelevision: true);
      AirPlayVideoPlayer.connect(
        streamBuilder: (
                {audioStreamIndex,
                subtitleStreamIndex,
                maxBitrate,
                startPosition,
                step = CastStreamStep.original,
                subtitlePicked = false}) async =>
            RemoteStream('http://server/master.m3u8?DeviceId=me&PlaySessionId=${++made}', transcoding: true),
        ladder: RemoteStreamLadder(
          conversions: HandedOutConversions(
            SpentConversions((conversion) async {
              asked.add(conversion.session);
              return true;
            }),
            device: 'airplay',
          ),
        ),
        onSessionEnded: () {},
        output: output,
      ).then((value) => player = value);
      async.flushMicrotasks();
      player.loadVideo('', true, startPosition: const Duration(seconds: 60));
      async.flushMicrotasks();
      output.tell(onTelevision: true, playing: true, at: 75);
      player.setMaxBitrate(420000);
      async.flushMicrotasks();
      output.tell(onTelevision: true, playing: true, at: 76);
      async.flushMicrotasks();
      expect(asked, isEmpty);
      output.tell(onTelevision: true, playing: true, at: 80);
      async.flushMicrotasks();
      expect(asked, ['1']);
    });
    await player.dispose();
    expect(asked, ['1', '2']);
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

  group('A television that does not play a stream', () {
    test('gets the next one where the film was to start, and that is remembered once it plays', () {
      fakeAsync((async) {
        final output = _Output(onTelevision: false);
        start(async, output);
        output.tell(onTelevision: true);
        output.tell(onTelevision: true, error: 'refused', at: 0);
        async.flushMicrotasks();
        expect(output.urls, ['original', 'original'], reason: 'it might be the network');
        output.tell(onTelevision: true);
        output.tell(onTelevision: true, error: 'refused', at: 0);
        async.flushMicrotasks();
        expect(output.urls, ['original', 'original', 'keepVideo']);
        expect(output.calls, ['load 60', 'play', 'load 60', 'play', 'load 60', 'play']);
        expect(learned, isEmpty, reason: 'it might be the network');
        output.tell(onTelevision: true, playing: true, at: 64);
        expect(learned, [('hevc', CastStreamStep.keepVideo)]);
        async.elapse(AirPlayVideoPlayer.startGrace * 2);
        expect((output.urls.length, ended), (3, 0));
      });
    });

    test('without saying so is not waited for', () {
      fakeAsync((async) {
        final output = _Output(onTelevision: false);
        start(async, output);
        output.tell(onTelevision: true, playing: true, at: 60);
        async.elapse(AirPlayVideoPlayer.startGrace ~/ 2);
        output.tell(onTelevision: true, playing: true, at: 60);
        expect(output.urls, ['original']);
        async.elapse(AirPlayVideoPlayer.startGrace);
        expect(output.urls, ['original', 'keepVideo']);
      });
    });

    test('while paused is not hurried', () {
      fakeAsync((async) {
        final output = _Output(onTelevision: false);
        start(async, output, play: false);
        output.tell(onTelevision: true, at: 60);
        async.elapse(AirPlayVideoPlayer.startGrace * 4);
        expect(output.urls, ['original']);
      });
    });

    test('at all ends the session, and one that breaks off later is not blamed on the film', () {
      fakeAsync((async) {
        final output = _Output(onTelevision: false);
        start(async, output);
        for (var i = 0; i < CastStreamStep.values.length * 2; i++) {
          output.tell(onTelevision: true);
          output.tell(onTelevision: true, error: 'refused', at: 0);
          async.flushMicrotasks();
        }
        expect(output.urls, ['original', 'original', 'keepVideo', 'keepVideo', 'safe', 'safe']);
        expect(ended, 1);

        final other = _Output(onTelevision: false);
        start(async, other);
        other.tell(onTelevision: true, playing: true, at: 90);
        other.tell(onTelevision: true, error: 'network');
        async.flushMicrotasks();
        expect(other.urls, ['original']);
        expect(ended, 1);
        expect(learned, isEmpty);
      });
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
        streamBuilder: _streams,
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

        final output = choose(async);
        for (var i = 0; i < CastStreamStep.values.length * 2; i++) {
          output.tell(onTelevision: false, error: 'gone');
          async.flushMicrotasks();
          output.tell(onTelevision: false);
        }
        expect(output.urls, ['original', 'original', 'keepVideo', 'keepVideo', 'safe', 'safe']);
        expect((outcome, ended), ('given up', 0));
      });
    });
  });
}
