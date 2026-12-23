// What the random evenings found, one small story each. [CastEvening.settle]
// holds each to the same promises: the place, the play state, the tracks, no
// needless streams.
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';

import 'cast_evening.dart';
import 'sim_server.dart';

void _story(EveningDevice kind, String what, void Function(CastEvening e) script, {bool originals = false}) {
  test('${kind.name}: $what', () {
    for (var seed = 0; seed < 4; seed++) {
      final problems = runEvening(kind, seed, script, originals: originals, lengths: [7200, 5400], queued: seed.isEven);
      expect(problems, isEmpty, reason: problems.join('\n'));
    }
  });
}

void main() {
  const chromecast = EveningDevice.chromecast;
  const dlna = EveningDevice.dlna;
  const receiver = EveningDevice.receiver;
  const minute = Duration(minutes: 1);
  Duration seconds(int n) => Duration(seconds: n);
  Duration ms(int n) => Duration(milliseconds: n);

  group('both that this app feeds:', () {
    for (final kind in [chromecast, dlna]) {
      _story(kind, 'a connection that breaks again and again is not held against the film', (e) {
        e.pass(minute * 20);
        for (var i = 0; i < 4; i++) {
          e.breakStreams();
          e.pass(seconds(75));
        }
        e.settle();
        expect(e.tv.plan!['step'], CastStreamStep.keepVideo.name);
      });
      _story(kind, 'a conversion that ends early goes on from there, and is not the end of the film', (e) {
        e.pass(minute * 20);
        e.endEarly();
        e.settle();
        expect(e.film, 0);
        expect(e.shown, greaterThan(1200));
      });
      _story(kind, 'a stream that brings nothing more is asked for again', (e) {
        e.pass(minute * 20);
        e.stall();
        e.settle();
        expect(e.shown, greaterThan(1200));
      });
      _story(kind, 'a server that is away for a minute costs nothing but that minute', (e) {
        e.pass(minute * 20);
        e.serverAway(minute);
        e.settle();
        expect(e.errors, 0);
      });
      _story(kind, 'play after an error plays, from where it was', (e) {
        e.pass(minute * 20);
        e.serverAway(minute * 8);
        expect(e.errors, 1);
        // Settling presses it.
        e.settle();
        expect(e.shown, greaterThan(1200));
      });
      _story(kind, 'the next film gets its chance when the server is away for a moment', (e) {
        e.pass(minute * 5);
        e.seekTo(7140);
        e.pass(seconds(50));
        e.serverAway(seconds(30));
        e.settle();
        expect(e.film, 1);
        expect(e.errors, 0);
      });
      _story(kind, 'two picks and a seek in quick succession all count', (e) {
        e.pass(minute * 20);
        e.pickSubtitle(3);
        e.pass(ms(300));
        e.pickAudio(otherAudio);
        e.pass(ms(300));
        e.seekTo(3000);
        e.settle();
        expect(e.shown, greaterThan(3000));
      });
      _story(kind, 'a seek while the file loads is where it goes', (e) {
        e.pass(ms(300));
        e.seekTo(3000);
        e.settle();
        expect(e.shown, greaterThan(3000));
      }, originals: true);
      _story(kind, 'subtitles put off while they load are off', (e) {
        e.pass(minute * 20);
        e.pickSubtitle(3);
        e.pass(ms(1200));
        e.pickSubtitle(-1);
        e.settle();
      });
      _story(kind, 'a pause while it loads holds', (e) {
        e.pass(minute * 20);
        e.pickQuality(4000000);
        e.pass(ms(1500));
        e.pressPause();
        e.settle();
        e.pressPlay();
        e.settle();
      });
      _story(kind, 'paused with the television\'s remote stays paused through a change', (e) {
        e.pass(minute * 20);
        e.playing = false;
        e.remote(e.device.remotePause, 'pause');
        e.pass(seconds(30));
        e.pickAudio(otherAudio);
        e.settle();
      });
      _story(kind, 'resumed with the television\'s remote plays on after a break', (e) {
        e.pass(minute * 20);
        e.pressPause();
        e.pass(seconds(30));
        e.playing = true;
        e.remote(e.device.remotePlay, 'play');
        e.pass(minute);
        e.breakStreams();
        e.settle();
      });
      _story(kind, 'the wifi gone for ten seconds goes unnoticed', (e) {
        e.pass(minute * 20);
        e.wifiGone(seconds(10));
        e.settle();
        expect(e.ends, 0);
      });
      _story(kind, 'twenty minutes of sleep end in the right place', (e) {
        e.pass(minute * 20);
        e.sleep(minute * 20);
        e.settle();
        if (!e.connected) e.reconnect();
        e.settle();
        expect(e.shown, greaterThan(1200));
      });
    }
  });

  group('the television:', () {
    _story(dlna, 'a conversion that begins near the end still ends in the next film', (e) {
      e.pass(minute);
      e.seekTo(7140);
      e.pass(minute * 3);
      e.settle();
      expect(e.film, 1);
    });
    _story(dlna, 'a place picked while paused is gone to when its own remote resumes', (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(seconds(5));
      e.seekTo(4000);
      e.pass(seconds(30));
      e.playing = true;
      e.disturb(loads: 1);
      e.remote(e.device.remotePlay, 'play');
      e.settle();
      expect(e.shown, greaterThan(4000));
    });
    _story(dlna, 'changed while paused it keeps its place, and does not take back what another phone put on', (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(seconds(5));
      e.pickAudio(otherAudio);
      e.pass(seconds(30));
      expect(e.shown, closeTo(1200, 5));
      e.seekTo(4000);
      e.pass(seconds(5));
      e.mayEnd();
      e.remote(e.device.takeOver, 'another phone');
      e.pass(seconds(30));
      expect(e.ends, 1);
    });
    _story(dlna, 'in a run of skips the last one counts', (e) {
      e.pass(minute * 20);
      e.pickSubtitle(3);
      e.pass(ms(2500));
      for (final to in [30, 60, 50, 80, 110]) {
        e.seekTo(3000.0 + to);
        e.pass(ms(350));
      }
      e.settle();
      expect(e.shown, greaterThan(3110));
    }, originals: true);
    _story(dlna, 'a file it says is three seconds long, before it has read it, is as long as it is', (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(seconds(5));
      e.pickSubtitle(3);
      e.pass(minute);
      e.pressPlay();
      e.settle();
    }, originals: true);
  });

  group('the Jellyfin receiver:', () {
    _story(receiver, 'a change of subtitle never shows 0:00', (e) {
      e.pass(minute * 20);
      for (final index in [3, 4, -1]) {
        e.pickSubtitle(index);
        e.settle();
      }
    });
    _story(receiver, 'two picks and a seek in quick succession all count', (e) {
      e.pass(minute * 20);
      e.pickAudio(otherAudio);
      e.pass(ms(200));
      e.pickSubtitle(3);
      e.pass(ms(200));
      e.seekTo(3000);
      e.settle();
      expect(e.shown, greaterThan(3000));
    });
    _story(receiver, 'a pause while it loads holds, and so does one through a seek', (e) {
      e.pass(seconds(1));
      e.pressPause();
      e.settle();
      e.pressPlay();
      e.pass(minute * 20);
      e.pressPause();
      e.pass(seconds(30));
      e.seekTo(3000);
      e.settle();
    });
    _story(receiver, 'subtitles stay off when the quality changes', (e) {
      e.pass(seconds(1));
      e.pickQuality(4000000);
      e.settle();
      e.pickAudio(otherAudio);
      e.settle();
    });
    _story(receiver, 'a seek back as the film ends plays from there', (e) {
      e.pass(minute);
      e.seekTo(7140);
      e.pass(seconds(20));
      while (e.tv.clock < 7199) {
        e.pass(seconds(1));
      }
      e.device.lag = ms(2500);
      e.seekTo(4000);
      e.settle();
      expect(e.shown, greaterThan(4000));
    });
    _story(receiver, 'play after an error plays, from where it was', (e) {
      e.pass(minute * 20);
      e.serverAway(minute * 2);
      expect(e.errors, 1);
      e.settle();
      expect(e.shown, greaterThan(1200));
    });
    _story(receiver, 'a link that is down while it connects costs no more than that', (e) {
      e.linkSuspended(seconds(20));
      e.settle();
      expect(e.ends, 0);
    });
    _story(receiver, 'a film that ends while the wifi is gone is followed by the next', (e) {
      e.pass(minute);
      e.seekTo(7120);
      e.pass(seconds(20));
      e.wifiGone(minute * 2);
      e.settle();
      expect(e.film, 1);
    });
  });

  group('a stream that did not begin in time', () {
    Future<RemoteStream?> build(CastStreamStep step) async => RemoteStream(
      'u',
      transcoding: true,
      format: 'mkv/hevc',
      step: step == CastStreamStep.original ? CastStreamStep.keepVideo : step,
    );

    test('costs the picture until the next change, not for the evening', () async {
      final learned = <CastStreamStep>[];
      final ladder = RemoteStreamLadder(onLearned: (_, step) => learned.add(step));
      await ladder.open(build);
      expect(ladder.failed(certain: false), isTrue);
      expect((await ladder.open(build))!.step, CastStreamStep.safe);
      ladder.played();
      expect((await ladder.open(build))!.step, CastStreamStep.keepVideo);
      expect(learned, isEmpty);
    });

    test('nor when that kind of film has played there', () async {
      final ladder = RemoteStreamLadder();
      await ladder.open(build);
      ladder.played();
      expect(ladder.hasPlayed, isTrue);
      ladder.failed();
      expect((await ladder.open(build))!.step, CastStreamStep.safe);
      ladder.played();
      expect((await ladder.open(build))!.step, CastStreamStep.keepVideo);
    });

    test('but one that says it cannot is believed', () async {
      final learned = <CastStreamStep>[];
      final ladder = RemoteStreamLadder(onLearned: (_, step) => learned.add(step));
      await ladder.open(build);
      ladder.failed();
      await ladder.open(build);
      ladder.played();
      expect((await ladder.open(build))!.step, CastStreamStep.safe);
      expect(learned, [CastStreamStep.safe]);
    });
  });
}
