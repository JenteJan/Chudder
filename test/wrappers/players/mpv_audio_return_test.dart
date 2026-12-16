// Bringing the sound back after mpv gave up on its output (MpvAudioReturn);
// against a real libmpv in mpv_audio_return_live_test.dart.

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_audio_return.dart';

void main() {
  String? restore({
    bool opening = false,
    bool idle = false,
    bool offChosen = false,
    String? aid = 'no',
    String? lastPlayed = '1',
  }) => audioTrackToRestore(
    opening: opening,
    idle: idle,
    offChosen: offChosen,
    aid: aid,
    lastPlayed: lastPlayed,
  );

  group('audioTrackToRestore', () {
    test('a track mpv gave up on comes back', () {
      expect(restore(), '1');
      expect(restore(lastPlayed: '3'), '3');
    });

    test('a track still playing is left alone', () {
      expect(restore(aid: '1'), isNull);
      expect(restore(aid: '2', lastPlayed: '1'), isNull);
    });

    test('not while a file opens or with none', () {
      expect(restore(opening: true), isNull);
      expect(restore(idle: true), isNull);
    });

    test('no sound picked on purpose stays off', () {
      expect(restore(offChosen: true), isNull);
    });

    test('nothing to go back to: a file with no sound, or none played', () {
      expect(restore(lastPlayed: null), isNull);
      expect(restore(lastPlayed: 'auto'), isNull);
      expect(restore(lastPlayed: 'no'), isNull);
    });
  });

  group('MpvAudioReturn', () {
    test('remembers the last track played, per file', () {
      final audio = MpvAudioReturn()
        ..played('2')
        ..played('no')
        ..played('auto');
      expect(audio.lastPlayed, '2');
      audio.fileStarting();
      expect(audio.lastPlayed, isNull);
      audio.chose('3');
      expect(audio.lastPlayed, '3');
    });

    Future<String?> look(MpvAudioReturn audio, {String aid = 'no'}) {
      final values = {'aid': aid, 'idle-active': 'no'};
      return audio.restore(
        opening: false,
        getProperty: (name) async => values[name],
        switchTo: (aid) async => values['aid'] = aid,
      );
    }

    test('selects the track again, unless no sound was chosen', () async {
      final audio = MpvAudioReturn()..played('1');
      expect(await look(audio), '1');
      expect(await look(audio, aid: '1'), isNull);
      audio.chose('no');
      expect(await look(audio), isNull);
      audio.chose('auto');
      expect(await look(audio), '1');
    });

    test('a flurry of changes makes one look, a moment after the last', () {
      fakeAsync((async) {
        final audio = MpvAudioReturn(delay: const Duration(seconds: 1));
        var looks = 0;
        Future<void> count() async => looks++;
        for (var i = 0; i < 5; i++) {
          audio.outputsChanged(count);
          async.elapse(const Duration(milliseconds: 300));
        }
        audio.outputFailed(count);
        expect(looks, 0);
        async.elapse(const Duration(seconds: 1));
        expect(looks, 1);
      });
    });

    test(
      'a failing output is tried again a few times, until the outputs change',
      () {
        fakeAsync((async) {
          final audio = MpvAudioReturn(maxRetries: 2);
          var looks = 0;
          Future<void> count() async => looks++;
          for (var i = 0; i < 4; i++) {
            audio.outputFailed(count);
            async.elapse(const Duration(seconds: 2));
          }
          expect(looks, 2);
          audio.outputsChanged(count);
          async.elapse(const Duration(seconds: 2));
          audio.outputFailed(count);
          async.elapse(const Duration(seconds: 2));
          expect(looks, 4);
        });
      },
    );

    test('looks run one after another', () {
      fakeAsync((async) {
        final audio = MpvAudioReturn();
        var running = 0, most = 0;
        Future<void> slow() async {
          most = ++running > most ? running : most;
          await Future<void>.delayed(const Duration(seconds: 5));
          running--;
        }

        audio.outputsChanged(slow);
        async.elapse(const Duration(seconds: 2));
        audio.outputsChanged(slow);
        async.elapse(const Duration(seconds: 20));
        expect(most, 1);
      });
    });

    test('a look that throws does not stop the next', () {
      fakeAsync((async) {
        final audio = MpvAudioReturn();
        var looks = 0;
        audio.outputsChanged(() async => throw StateError('mpv gone'));
        async.elapse(const Duration(seconds: 2));
        audio.outputsChanged(() async => looks++);
        async.elapse(const Duration(seconds: 2));
        expect(looks, 1);
      });
    });

    test('a failure while paused is tried again when the film plays', () {
      fakeAsync((async) {
        final audio = MpvAudioReturn();
        var looks = 0;
        Future<void> count() async => looks++;
        audio.outputFailed(count, paused: true);
        async.elapse(const Duration(seconds: 10));
        expect(looks, 0);
        audio.resumed();
        async.elapse(const Duration(seconds: 2));
        expect(looks, 1);
        audio.resumed();
        async.elapse(const Duration(seconds: 2));
        expect(looks, 1);
      });
    });

    test('says why it looked, on which output, whether it opened, and when it gave up', () {
      fakeAsync((async) {
        final lines = <String>[];
        final audio = MpvAudioReturn(maxRetries: 2, report: lines.add)..played('1');
        final values = {'aid': 'no', 'idle-active': 'no'};
        Future<void> look() async {
          await audio.restore(
            opening: false,
            getProperty: (name) async => values[name],
            switchTo: (aid) async {},
            device: 'wasapi/headset',
          );
        }

        audio.outputsChanged(look);
        async.elapse(const Duration(seconds: 1));
        audio.outputFailed(look);
        async.elapse(const Duration(seconds: 1));
        audio.outputFailed(look);
        async.elapse(const Duration(seconds: 1));
        audio.outputFailed(look);
        audio.outputFailed(look);
        async.elapse(const Duration(seconds: 10));
        expect(lines, [
          'sound: audio track 1 selected again after the sound outputs changed, output wasapi/headset; '
              'the output did not open',
          'sound: audio track 1 selected again after the output failed (try 1 of 2), output wasapi/headset; '
              'the output did not open',
          'sound: audio track 1 selected again after the output failed (try 2 of 2), output wasapi/headset; '
              'the output did not open',
          'sound: gave up after 2 tries; trying again when the sound outputs change',
        ]);

        lines.clear();
        audio.outputsChanged(look);
        async.elapse(const Duration(seconds: 5));
        expect(lines, ['sound: audio track 1 selected again after the sound outputs changed, output wasapi/headset; '
            'the output opened']);
      });
    });
  });
}
