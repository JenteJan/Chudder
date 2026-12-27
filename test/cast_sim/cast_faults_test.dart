// What the random evenings found, one small story each. [CastEvening.settle]
// holds each to the same promises: the place, the play state, the tracks, no
// needless streams.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/profiles/cast_stream_plan.dart';
import 'package:chudder/wrappers/players/cast/awake_timer.dart';
import 'package:chudder/wrappers/players/cast/cast_message_transport.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_receiver_player.dart';
import 'package:chudder/wrappers/players/cast/remote_stream.dart';

import 'cast_evening.dart';
import 'sim_devices.dart';
import 'sim_receiver.dart';
import 'sim_server.dart';

void _story(
  EveningDevice kind,
  String what,
  void Function(CastEvening e) script, {
  bool originals = false,
  bool direct = false,
  TvWay way = TvWay.open,
  bool playlists = true,
  bool sharesSignIn = false,
}) {
  test('${kind.name}: $what', () {
    for (var seed = 0; seed < 4; seed++) {
      final problems = runEvening(
        kind,
        seed,
        script,
        originals: originals,
        lengths: [7200, 5400],
        queued: seed.isEven,
        direct: direct,
        way: way,
        playlists: playlists,
        sharesSignIn: sharesSignIn,
      );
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

  _story(dlna, 'paused twice, it plays on when its own remote says so', (e) {
    e.pass(minute * 5);
    e.pressPause();
    e.pass(minute);
    e.pressPause();
    e.pass(minute * 2);
    e.playing = true;
    e.remote(e.device.remotePlay, 'play');
    e.settle();
  });

  group('what the server made:', () {
    // Long enough on each for the server to be done with it.
    for (final kind in [chromecast, dlna]) {
      _story(kind, 'every change throws the one before away, and the end the last', playlists: false, (e) {
        e.pass(minute * 10);
        e.pickAudio(otherAudio);
        e.settle();
        e.pass(minute * 10);
        e.seekTo(4000);
        e.settle();
        expect(e.server.thrownAway, greaterThanOrEqualTo(2));
      });

      _story(kind, 'without the server just as it is replaced, it goes with the next change', playlists: false, (e) {
        e.pass(minute * 10);
        e.seekTo(3000);
        while (e.tv.filmAt == null || e.tv.filmAt! < 2900) {
          e.pass(seconds(1));
        }
        e.server.down = true;
        e.pass(seconds(12));
        e.server.down = false;
        e.settle();
        expect(e.server.unheard, 1);
        expect(e.server.leftBehind, hasLength(1));
        e.seekTo(5000);
        e.settle();
        expect(e.server.leftBehind, isEmpty);
      });

      _story(kind, 'stopped just as it is handed over, and something else put on', (e) {
        e.pass(minute * 10);
        for (var i = 0; i < 6; i++) {
          final before = e.loads;
          e.pickAudio(e.audio == defaultAudio ? otherAudio : defaultAudio);
          while (e.loads == before) {
            e.pass(ms(10));
          }
          e.pass(ms(10 * i));
          e.disturb(loads: 1);
          final at = Duration(seconds: e.shown.round());
          e.goingTo(e.shown);
          e.app((p) async {
            await p.stop();
            await p.loadVideo('', true, startPosition: at);
          });
          e.settle();
        }
      });

      _story(kind, 'someone else takes the television: it is thrown away', (e) {
        e.pass(minute * 10);
        e.mayEnd();
        e.device.takeOver();
        e.pass(seconds(30));
        expect(e.ends, 1);
      });
    }

    _story(chromecast, 'a television out of reach plays on, and what it plays stays', direct: true, (e) {
      e.pass(minute * 10);
      e.pickAudio(otherAudio);
      e.settle();
      e.linkSuspended(minute, comesBack: false);
      e.pass(seconds(5));
      final going = e.tv;
      e.phone.deliver(() => unawaited(e.player.dispose()));
      e.pass(minute * 5);
      expect(going.state, TvState.playing);
      expect(e.server.leftBehind, isEmpty);
      e.reconnect();
      e.settle();
      expect(e.server.leftBehind, isEmpty);
    });
  });

  group('a playlist of the whole film:', () {
    for (final (how, signIn) in [('through this app', false), ('from the server', true)]) {
      _story(chromecast, '$how: goes to every place without another stream', direct: signIn, sharesSignIn: signIn, (e) {
        e.pass(minute * 10);
        for (final to in [4000.0, 300.0, 6900.0]) {
          e.seekTo(to);
          e.settle();
        }
        expect(e.loads, 1);
      });
      _story(chromecast, '$how: the server away for a while', direct: signIn, sharesSignIn: signIn, (e) {
        e.pass(minute * 10);
        e.serverAway(minute * 3);
        e.settle();
      });
      _story(chromecast, '$how: a long pause, and the next film after it', direct: signIn, sharesSignIn: signIn, (e) {
        e.pass(minute * 10);
        e.pressPause();
        e.pass(minute * 40);
        e.pressPlay();
        e.settle();
        e.seekTo(7100);
        e.pass(minute * 3);
        e.settle();
        expect(e.film, 1);
      });
      _story(chromecast, '$how: that the television refuses is refused once an evening', direct: signIn, sharesSignIn: signIn, playlists: false, (e) {
        e.settle();
        expect(e.loads, 2);
        e.pickAudio(otherAudio);
        e.settle();
        expect(e.loads, 3);
      });
    }
    _story(chromecast, 'given to a television that then loses its way there', direct: true, sharesSignIn: true, (e) {
      e.pass(minute * 10);
      e.tvLosesWay(TvWay.refused);
      e.settle();
      e.seekTo(3000);
      e.settle();
    });
    _story(chromecast, 'given to one that hears nothing from the server', direct: true, sharesSignIn: true, way: TvWay.silent, (e) {
      e.pass(minute * 2);
      e.settle();
    });
  });

  group('straight from the server:', () {
    for (final originals in [true, false]) {
      void story(String what, void Function(CastEvening e) script, {TvWay way = TvWay.open}) => _story(
        chromecast,
        '${originals ? 'a file' : 'a conversion'}, $what',
        script,
        originals: originals,
        direct: true,
        way: way,
      );

      story('the film plays on while the phone sleeps, and the place is right when it wakes', (e) {
        e.pass(minute * 20);
        e.sleep(minute * 20);
        final loads = e.loads;
        e.settle();
        expect(e.loads, loads);
        expect(e.ends, 0);
        expect(e.server.directs, greaterThan(0));
        expect(e.shown, greaterThan(2400));
        e.pickAudio(otherAudio);
        e.settle();
        expect(e.tv.direct, isTrue);
      });
      story('it ends while the phone sleeps, and the next one comes when it wakes', (e) {
        e.pass(minute * 100);
        e.seekTo(6600);
        e.pass(minute);
        e.sleep(minute * 11);
        e.settle();
        expect(e.film, 1);
        expect(e.ends, 0);
      });
      story('it ends long before the phone wakes, and is not handed back in the middle', (e) {
        e.pass(minute * 100);
        e.sleep(minute * 60);
        e.pass(seconds(20));
        expect(e.film == 1 || e.shown > 7100, isTrue);
      });
      story('paused, then resumed with its remote while the phone sleeps, it ends there and is over', (e) {
        e.pass(minute * 100);
        e.pressPause();
        e.pass(seconds(5));
        e.phone.frozen = true;
        e.mayEnd(minute * 30);
        e.pass(minute * 2);
        e.device.linkDown = true;
        e.remote(e.device.remotePlay, 'play');
        e.pass(minute * 20);
        e.device.linkDown = false;
        e.phone.zone.parent!.run(e.phone.thaw);
        e.playing = true;
        e.disturb(loads: 1);
        e.pass(seconds(20));
        expect(e.ends, 0);
        expect(e.film, 1);
      });
      story('over while the link was down, it is over once that is back', (e) {
        e.pass(minute * 115);
        e.mayEnd(minute * 30);
        e.device
          ..linkDown = true
          ..link(CastLinkEvent.suspended);
        e.pass(minute * 7);
        e.device
          ..linkDown = false
          ..link(CastLinkEvent.resumed);
        // What it was, was told while nobody listened.
        (e.device as SimChromecast).forgetsMedia();
        e.disturb(loads: 1);
        e.pass(seconds(30));
        expect(e.ends, 0);
        expect(e.film, 1);
      });
      story('stopped while the link was down, nothing goes on by itself', (e) {
        e.pass(minute * 20);
        e.mayEnd(minute * 30);
        e.device
          ..linkDown = true
          ..link(CastLinkEvent.suspended);
        e.pass(minute);
        e.device.remoteStop();
        e.pass(minute);
        e.device
          ..linkDown = false
          ..link(CastLinkEvent.resumed);
        (e.device as SimChromecast).forgetsMedia();
        e.pass(minute);
        expect(e.ends, 1);
        expect(e.loads, 1);
      });
      story('stopped with its remote while the phone sleeps, it goes on in the app from there', (e) {
        e.pass(minute * 20);
        e.mayEnd(minute * 30);
        e.phone.frozen = true;
        e.pass(minute * 10);
        e.remote(e.device.remoteStop, 'stop');
        e.pass(minute);
        e.phone.zone.parent!.run(e.phone.thaw);
        e.pass(seconds(5));
        expect(e.ends, 1);
        expect(e.shown, closeTo(1795, 15));
      });
      story('the server restarts while the phone sleeps, and it goes on from there', (e) {
        e.pass(minute * 20);
        e.phone.frozen = true;
        e.pass(minute * 3);
        e.serverAway(seconds(40));
        e.pass(minute * 3);
        e.phone.frozen = false;
        e.sleep(seconds(1));
        if (e.connected) {
          e.settle();
          expect(e.shown, greaterThan(1370));
        }
      });
      story('a long pause with the phone asleep, and then the picture is back', (e) {
        e.pass(minute * 20);
        e.pressPause();
        e.pass(seconds(5));
        e.sleep(minute * 30);
        e.settle();
        e.pressPlay();
        e.settle();
        expect((e.device as SimChromecast).restarts, 1);
        expect(e.tv.direct, isTrue);
      });
      for (final way in [TvWay.refused, TvWay.silent]) {
        story('a television that is ${way.name} has it through this app', (e) {
          e.settle();
          expect(e.tv.direct, isFalse);
          expect(e.shown, greaterThan(100));
          final directs = e.server.directs;
          e.seekTo(3000);
          e.pickAudio(otherAudio);
          e.settle();
          expect(e.server.directs, directs);
          expect((e.device as SimChromecast).restarts, 0);
        }, way: way);
        story('one that is ${way.name} in mid-film goes on through this app', (e) {
          e.pass(minute * 20);
          e.tvLosesWay(way);
          e.settle();
          expect(e.tv.direct, isFalse);
          expect(e.shown, greaterThan(1200));
          expect((e.device as SimChromecast).restarts, 0);
        });
      }
    }
  });

  for (final kind in [chromecast, receiver]) {
    for (final asleep in [true, false]) {
      _story(kind, 'taken by someone else during a pause${asleep ? ', the phone asleep' : ''}, it is left alone', (e) {
        e.pass(minute * 20);
        e.pressPause();
        e.pass(seconds(5));
        e.phone.frozen = asleep;
        e.pass(minute * 10);
        e.mayEnd(minute * 30);
        e.device.linkDown = !asleep;
        e.device.takeOver();
        e.pass(minute * 10);
        e.device.linkDown = false;
        e.phone.zone.parent!.run(e.phone.thaw);
        e.pressPlay();
        e.pass(minute);
        final trampled = switch (e.device) {
          final SimChromecast chromecast => chromecast.trampled,
          final SimReceiver receiver => receiver.trampled,
          _ => 0,
        };
        expect(trampled, 0);
        expect(e.ends, 1);
      });
    }
  }

  _story(dlna, 'one that does not pause plays on, and the app knows it', (e) {
    e.pass(minute * 20);
    e.dlna.refusesPause = true;
    e.pressPause();
    e.pass(seconds(20));
    e.playing = true;
    e.settle();
    expect(e.dlna.pausesAsked, lessThan(5));
  });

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
      for (final direct in [if (kind == chromecast) true, false]) {
        _story(kind, 'breaks in its first seconds are not held against the film', direct: direct, (e) {
          for (var i = 0; i < 2; i++) {
            while (e.tv.plan == null || e.tv.state == TvState.idle) {
              e.pass(ms(100));
            }
            e.pass(ms(300));
            e.breakStreams();
            e.pass(seconds(2));
          }
          e.settle();
          e.pickSubtitle(3);
          e.settle();
          expect(e.tv.plan!['step'] ?? CastStreamStep.keepVideo.name, CastStreamStep.keepVideo.name);
        });
      }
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
      for (final wait in [300, 1500, 4000]) {
        _story(kind, 'a pause $wait ms after another sound was picked holds', (e) {
          e.pass(minute * 20);
          e.pickAudio(otherAudio);
          e.pass(ms(wait));
          e.pressPause();
          e.settle();
        });
      }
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

  group('Google\'s receiver:', () {
    int restarts(CastEvening e) => (e.device as SimChromecast).restarts;
    void stick(CastEvening e, double to) {
      e.receiverSticks();
      e.seekTo(to);
    }

    void untilRestart(CastEvening e) {
      for (var i = 0; i < 200 && restarts(e) == 0; i++) {
        e.pass(ms(200));
      }
    }

    _story(chromecast, 'stuck, it is started anew, and nothing else is held against the film', playlists: false, (e) {
      e.pass(minute * 20);
      stick(e, 3000);
      e.pass(seconds(35));
      expect(e.tv.state, TvState.playing);
      e.settle();
      expect(restarts(e), 1);
      expect(e.ends, 0);
      expect(e.errors, 0);
      expect(e.tv.plan!['step'], CastStreamStep.keepVideo.name);
      expect(e.shown, greaterThan(3000));
    });
    _story(chromecast, 'stuck with a playlist of the film, it is a playlist again after', (e) {
      e.pass(minute * 20);
      final refused = e.tv.playlistsLeft;
      e.receiverSticks();
      e.pickAudio(otherAudio);
      e.settle();
      expect(restarts(e), 1);
      expect(e.ends, 0);
      expect(e.errors, 0);
      expect(e.tv.playlistsLeft, refused);
      final loads = e.loads;
      e.seekTo(4000);
      e.settle();
      expect(e.loads, loads);
      expect(e.shown, inInclusiveRange(4000, 4200));
    });
    for (final playlists in [true, false]) {
      _story(chromecast, 'two picks in a pause keep the place, ${playlists ? 'a playlist' : 'one stream'}', playlists: playlists, (e) {
        e.pass(minute * 20);
        e.pressPause();
        e.pass(seconds(5));
        final at = e.shown;
        e.pickSubtitle(3);
        for (var i = 0; i < 300; i++) {
          e.pass(ms(100));
          expect(e.shown, closeTo(at, 12));
        }
        e.pickAudio(otherAudio);
        e.settle();
        expect(e.shown, closeTo(at, 12));
      });
    }
    _story(chromecast, 'changed while paused and gone after a night, it is not put on again', (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(minute * 10);
      e.pickAudio(otherAudio);
      e.pass(minute);
      final loads = e.loads;
      e.stoppedAsleep(minute * 60, minute * 400, gone: true);
      e.pass(minute);
      expect(e.loads, loads);
      expect(e.shown, closeTo(1200, 12));
    });
    for (final paused in [true, false]) {
      _story(chromecast, 'sent somewhere while it loads${paused ? ', paused' : ''}, it goes there', (e) {
        if (paused) e.pressPause();
        while (e.loads == 0) {
          e.pass(ms(100));
        }
        for (final (i, to) in [900, 2500, 4000].indexed) {
          e.pass(ms(200 + 150 * i));
          e.seekTo(to.toDouble());
        }
        e.settle();
        expect(e.shown, inInclusiveRange(4000, 4200));
      });
    }
    _story(chromecast, 'stuck with the file itself, that goes on too', (e) {
      e.pass(minute * 20);
      e.receiverSticks();
      e.pickSubtitle(3);
      e.settle();
      expect(restarts(e), 1);
      expect(e.tv.plan!['file'], isTrue);
    }, originals: true);
    _story(chromecast, 'what is picked while it starts anew is what plays', playlists: false, (e) {
      e.pass(minute * 20);
      stick(e, 3000);
      untilRestart(e);
      e.pickAudio(otherAudio);
      e.pass(ms(300));
      e.seekTo(4000);
      e.pass(ms(300));
      e.pressPause();
      e.settle();
      expect(restarts(e), 1);
      expect(e.shown, closeTo(4000, 11));
    });
    _story(chromecast, 'let go of while it starts anew, it stays let go of', (e) {
      e.pass(minute * 20);
      stick(e, 3000);
      untilRestart(e);
      final before = e.loads;
      e.connected = false;
      e.app((p) => p.dispose());
      e.pass(minute * 2);
      expect(e.loads, before);
      expect(e.ends, 0);
    });
    _story(chromecast, 'stuck again and again, it is not started anew each time', (e) {
      e.pass(minute * 20);
      for (var i = 0; i < 4; i++) {
        stick(e, 3000.0 + i * 600);
        e.pass(minute * 2);
      }
      expect(restarts(e), lessThan(3));
      e.settle();
    });
    _story(chromecast, 'a server that is slow to begin is no reason to start it anew', (e) {
      e.pass(minute * 20);
      e.pickAudio(otherAudio);
      e.pass(seconds(2));
      while (e.tv.plan == null) {
        e.pass(ms(100));
      }
      e.disturb(loads: 2);
      e.server.stallStreams();
      e.settle();
      expect(restarts(e), 0);
      expect(e.broughtBack, 0);
    });
    _story(chromecast, 'resumed after its screensaver came on, the picture is back too', (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(minute * 45);
      e.pressPlay();
      e.settle();
      expect(restarts(e), 1);
      expect(e.broughtBack, 1);
      expect(e.ends, 0);
      expect(e.shown, closeTo(1325, 25));
    });
    _story(chromecast, 'changed and moved after its screensaver came on, it shows that when resumed', (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(minute * 15);
      e.pickAudio(otherAudio);
      e.settle();
      e.pass(minute * 15);
      e.seekTo(3000);
      e.pass(minute * 15);
      e.pressPlay();
      e.settle();
      expect(e.shown, greaterThan(3000));
    });
    _story(chromecast, 'paused with its remote while the phone sleeps, and resumed as the link comes back', (e) {
      e.pass(minute * 20);
      e.phone.frozen = true;
      e.pass(seconds(20));
      e.playing = false;
      e.remote(e.device.remotePause, 'pause');
      e.pass(minute * 12);
      e.phone.zone.parent!.run(e.phone.thaw);
      e.pass(seconds(5));
      e.device
        ..linkDown = true
        ..link(CastLinkEvent.suspended);
      e.pass(seconds(2));
      e.pressPlay();
      e.pass(seconds(5));
      e.device
        ..linkDown = false
        ..link(CastLinkEvent.resumed);
      e.disturb();
      e.settle();
      expect(restarts(e), 1);
      expect(e.ends, 0);
    });
    _story(chromecast, 'a restart after a pause leaves the one for a receiver that is stuck', playlists: false, (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(minute * 12);
      e.pressPlay();
      e.settle();
      stick(e, 3000);
      e.settle();
      expect(restarts(e), 2);
      expect(e.tv.plan!['step'], CastStreamStep.keepVideo.name);
    });
    _story(chromecast, 'a short pause does not start it anew', (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(minute * 3);
      e.pressPlay();
      e.settle();
      expect(restarts(e), 0);
    });
    _story(chromecast, 'dry while it says it plays, it gets the film again from there', (e) {
      e.pass(minute * 20);
      e.stall(quiet: true);
      expect(e.loads, 2);
      e.settle();
      expect(e.tv.plan!['step'], CastStreamStep.keepVideo.name);
      expect(restarts(e), 0);
      expect(e.errors, 0);
    });
    _story(dlna, 'dry while it says it plays, it gets the film again from there', (e) {
      e.pass(minute * 20);
      e.stall(quiet: true);
      expect(e.loads, 2);
      e.settle();
      expect(e.errors, 0);
    });
    _story(chromecast, 'an hour of sleep is not a picture that stands still', (e) {
      e.pass(minute * 20);
      e.linkSuspended(seconds(5));
      e.settle();
      final before = e.loads;
      for (var i = 0; i < 10; i++) {
        e.sleep(seconds(12));
        e.pass(seconds(20));
      }
      expect(e.loads, before);
    });
  });

  test('a picture stands still only when nothing moves for a while', () {
    fakeAsync((async) {
      final watch = StandstillWatch(const Duration(seconds: 10));
      var at = 0.0;
      bool second({double moves = 0}) {
        async.elapse(const Duration(seconds: 1));
        return watch.stands(ms(((at += moves) * 1000).round()));
      }

      for (var i = 0; i < 60; i++) {
        expect(second(moves: 1), isFalse);
      }
      for (var i = 0; i < 9; i++) {
        expect(second(), isFalse);
      }
      expect(second(), isTrue);

      // The Cast SDK counts on by itself until it asks again.
      watch.reset();
      var stood = 0;
      for (var i = 0; i < 20; i++) {
        async.elapse(const Duration(seconds: 1));
        if (watch.stands(ms(204800 + (i % 5) * 1000))) stood++;
      }
      expect(stood, greaterThan(0));

      // This app stood still, not the picture.
      watch.reset();
      expect(second(), isFalse);
      async.elapse(const Duration(hours: 1));
      expect(second(), isFalse);
    });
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
    for (final (place, file) in [(1200.0, true), (3.0, true), (1200.0, false)]) {
      final what = '${file ? 'a file' : 'a conversion'} at ${place.round()}s';
      _story(dlna, 'hung as it begins and deaf to any seek, it gets the film again from its place: $what', (e) {
        e.settle();
        e.seekTo(place);
        e.settle();
        final before = e.shown;
        e.tv.hangs = 1;
        // The one it hangs on, and the one after it.
        e.disturb(loads: 1);
        e.pickSubtitle(3);
        e.pass(const Duration(seconds: 75));
        expect(e.tv.hangs, 0);
        expect(e.shown, inInclusiveRange(before + 5, before + 75));
        e.settle();
      }, originals: file);
    }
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
    _story(dlna, 'a place picked just as the file starts is where it stays', (e) {
      e.pass(minute * 20);
      e.pickSubtitle(3);
      while (e.tv.state != TvState.loading) {
        e.pass(ms(50));
      }
      e.pass(ms(200));
      e.seekTo(3000);
      e.settle();
      expect(e.shown, greaterThan(3000));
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
    _story(receiver, 'over while the phone sleeps and heard nothing, it is over and not stopped', (e) {
      e.pass(minute * 100);
      e.phone.frozen = true;
      e.mayEnd(minute * 25);
      e.device.linkDown = true;
      e.pass(minute * 19);
      e.device.linkDown = false;
      e.pass(minute * 3);
      e.phone.zone.parent!.run(e.phone.thaw);
      e.disturb(loads: 1);
      e.pass(seconds(30));
      expect(e.ends, 0);
      expect(e.film, 1);
    });
    void longPause(CastEvening e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(minute * 12);
    }

    _story(receiver, 'resumed after its screensaver came on, the picture is back too', (e) {
      longPause(e);
      final at = e.shown;
      e.pressPlay();
      e.settle();
      expect((e.device as SimReceiver).restarts, 1);
      expect(e.broughtBack, 1);
      expect(e.shown, closeTo(at + 150, 30));
    });
    _story(receiver, 'changed and moved after its screensaver came on, it shows that, still paused', (e) {
      longPause(e);
      e.pickAudio(otherAudio);
      e.pass(seconds(1));
      e.seekTo(3000);
      e.pickQuality(4000000);
      e.settle();
      expect((e.device as SimReceiver).restarts, 1);
      e.pressPlay();
      e.settle();
      expect((e.device as SimReceiver).restarts, 1);
      expect(e.shown, greaterThan(3000));
    });
    _story(receiver, 'paused with its remote while the phone sleeps, the picture is back when resumed', (e) {
      e.pass(minute * 20);
      e.sleep(
        minute * 14,
        soon: () {
          e.playing = false;
          e.remote(e.device.remotePause, 'pause');
        },
      );
      e.settle();
      e.pressPlay();
      e.settle();
      expect((e.device as SimReceiver).restarts, 1);
    });
    _story(receiver, 'resumed with the link down after a long pause, the picture comes with the link', (e) {
      longPause(e);
      e.mayEnd();
      e.device
        ..linkDown = true
        ..link(CastLinkEvent.suspended);
      e.pressPlay();
      e.pass(seconds(10));
      e.device
        ..linkDown = false
        ..link(CastLinkEvent.resumed);
      e.disturb(loads: 1);
      e.settle();
      expect((e.device as SimReceiver).restarts, 1);
    });
    _story(receiver, 'a short pause does not start it anew', (e) {
      e.pass(minute * 20);
      e.pressPause();
      e.pass(minute * 4);
      e.pressPlay();
      e.settle();
      expect((e.device as SimReceiver).restarts, 0);
    });
    List<Duration> given(CastEvening e) {
      final places = <Duration>[];
      (e.player as JellyfinReceiverPlayer).onCannotPlay = places.add;
      return places;
    }

    _story(receiver, 'a stream the television refuses is handed to someone who knows better, at once', (e) {
      e.refuses(5);
      e.pass(ms(100));
      final places = given(e);
      e.pass(seconds(20));
      expect(places, [Duration.zero]);
      e.pass(minute);
      expect(e.loads, 1);
      expect(places, hasLength(1));
    });
    _story(receiver, 'refused with nobody to hand it to, that is an error and no spinner', (e) {
      e.refuses(1);
      e.pass(minute);
      expect(e.errors, 1);
      expect(e.state.buffering, isFalse);
      // Settling presses play.
      e.settle();
      expect(e.errors, 1);
    });
    _story(receiver, 'refused after a change it gets one more try, and then goes to someone else', (e) {
      e.pass(minute * 20);
      final places = given(e);
      e.refuses(1);
      e.pickAudio(otherAudio);
      e.settle();
      expect(places, isEmpty);
      e.refuses(5);
      final before = e.loads;
      e.pickQuality(4000000);
      e.pass(minute * 2);
      expect(e.loads, before + 2);
      expect(places.single.inSeconds, greaterThan(1200));
    });
    _story(receiver, 'broken off in mid-film it goes on from there, once', (e) {
      e.pass(minute * 20);
      final places = given(e);
      e.disturb(loads: 1);
      (e.device as SimReceiver).breakOff();
      e.settle();
      expect(places, isEmpty);
      expect(e.shown, greaterThan(1190));
      e.pass(minute * 5);
      e.refuses(5);
      (e.device as SimReceiver).breakOff();
      e.pass(minute * 2);
      expect(places.single.inSeconds, greaterThan(1500));
    });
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
    for (final wait in [300, 1500, 4000]) {
      _story(receiver, 'a pause $wait ms after another sound was picked holds', (e) {
        e.pass(minute * 20);
        e.pickAudio(otherAudio);
        e.pass(ms(wait));
        e.pressPause();
        e.settle();
      });
    }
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
    SimReceiver tvOf(CastEvening e) => e.device as SimReceiver;
    for (final paused in [false, true]) {
      _story(receiver, 'every change goes without its idle screen${paused ? ', paused too' : ''}', (e) {
        e.pass(minute * 20);
        e.settle();
        if (paused) e.pressPause();
        e.pass(seconds(20));
        // With what each costs in streams: one drawn into the picture needs
        // one to come and one to go, and text goes in the running one.
        for (final (change, streams) in <(void Function(), int)>[
          (() => e.pickSubtitle(3), 0),
          (() => e.pickSubtitle(4), 0),
          (() => e.pickSubtitle(imageSubtitle), 1),
          (() => e.pickSubtitle(3), 1),
          (() => e.pickSubtitle(-1), 0),
          (() => e.pickSubtitle(imageSubtitle), 1),
          (() => e.pickSubtitle(-1), 1),
          (() => e.pickSubtitle(4), 0),
          (() => e.pickAudio(otherAudio), 1),
          (() => e.pickQuality(4000000), 1),
        ]) {
          final before = tvOf(e).changes;
          final at = e.shown;
          change();
          e.settle();
          expect(tvOf(e).changes - before, streams);
          if (!paused) continue;
          expect(e.shown, closeTo(at, 15));
          // Not so long that its screensaver comes.
          e.pressPlay();
          e.pass(seconds(20));
          e.pressPause();
          e.pass(seconds(20));
        }
        expect(tvOf(e).idleScreens, 0);
      });
    }
    for (final gap in [100, 900, 2500, 6000]) {
      _story(receiver, 'of picks $gap ms apart the last ones count, without its idle screen', (e) {
        e.pass(minute * 20);
        e.pickSubtitle(imageSubtitle);
        e.pass(ms(gap));
        e.pickAudio(otherAudio);
        e.pass(ms(gap));
        e.pickSubtitle(3);
        e.pass(ms(gap));
        e.pickQuality(8000000);
        e.pass(ms(gap));
        e.pickSubtitle(-1);
        e.settle();
        expect(tvOf(e).idleScreens, 0);
      });
      _story(receiver, 'a seek $gap ms after a pick is not lost', (e) {
        e.pass(minute * 20);
        e.pickAudio(otherAudio);
        e.pass(ms(gap));
        e.seekTo(4000);
        e.settle();
        expect(e.shown, greaterThan(4000));
        e.pickSubtitle(imageSubtitle);
        e.pass(ms(gap));
        e.seekTo(600);
        e.pass(ms(300));
        e.pressPause();
        e.settle();
        expect(e.shown, closeTo(600, 40));
      });
    }
    _story(receiver, 'a change it does nothing with goes the old way, once', (e) {
      e.pass(minute * 20);
      e.settle();
      tvOf(e).ignores = 1;
      e.disturb(loads: 1);
      final before = e.loads;
      e.pickAudio(otherAudio);
      e.settle();
      expect((e.loads - before, tvOf(e).idleScreens), (1, 1));
      e.pickSubtitle(imageSubtitle);
      e.settle();
      expect((e.loads - before, tvOf(e).idleScreens), (2, 1), reason: 'the next one goes by itself again');
    });
    _story(receiver, 'an old one, with its idle screen over the change, still shows the film', (e) {
      tvOf(e).old = true;
      e.pass(minute * 20);
      e.disturb(loads: 1);
      e.pickSubtitle(imageSubtitle);
      e.settle();
      e.pickSubtitle(3);
      e.settle();
      e.pickAudio(otherAudio);
      e.settle();
      expect(tvOf(e).changes, 1, reason: 'after the first it is not asked for that again');
    });
    _story(receiver, 'subtitles stay off in the next film it goes on to by itself', (e) {
      tvOf(e).picksText = true;
      for (var round = 0; round < 6 && e.film == 0; round++) {
        e.seekTo(7130);
        e.pass(minute * 3);
      }
      e.settle();
      expect((e.film, e.tv.subtitleShown), (1, -1));
    });
    _story(receiver, 'stopped at the television during a change that had begun, the cast ends', (e) {
      e.pass(minute * 20);
      e.pickAudio(otherAudio);
      e.pass(seconds(8));
      e.mayEnd();
      e.device.remoteStop();
      e.pass(minute);
      expect(e.connected, isFalse);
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
    for (final (kind, direct) in [(chromecast, false), (chromecast, true), (dlna, false), (receiver, false)]) {
      for (final after in const [1, 4, 8, 14]) {
        _story(
          kind,
          'the server away ${after}s after the first change${direct ? ', straight from the server' : ''}',
          direct: direct,
          (e) {
            e.pass(seconds(12));
            e.pickAudio(otherAudio);
            e.pass(seconds(after));
            e.serverAway(seconds(45));
            e.settle();
            expect((e.errors, e.ends), (0, 0));
          },
        );
      }
      _story(
        kind,
        'the server away within seconds of a change${direct ? ', straight from the server' : ''}',
        direct: direct,
        (e) {
          for (final after in const [0, 1, 2, 4, 7, 11, 15]) {
            for (final change in <void Function()>[
              () => e.pickAudio(e.audio == defaultAudio ? otherAudio : defaultAudio),
              () => e.seekTo(1500.0 + 100 * after),
            ]) {
              e.pass(minute * 2);
              change();
              e.pass(seconds(after));
              e.serverAway(seconds(20 + 5 * after));
              e.settle();
            }
          }
          expect((e.errors, e.ends), (0, 0));
        },
      );
    }
    for (final (kind, direct) in [(receiver, false), (chromecast, true), (chromecast, false), (dlna, false)]) {
      final where = direct ? ', straight from the server' : '';
      for (final gone in [false, true]) {
        final how = '$where, ${gone ? 'nothing told' : 'all told at once'}';
        _story(kind, 'stopped at the television while the phone sleeps, nothing is put on there$how', direct: direct, (
          e,
        ) {
          for (final (stop, slept) in const [(1, 80), (50, 80), (30, 95), (1, 600), (60, 600), (90, 1000)]) {
            if (!e.connected) e.reconnect();
            e.settle();
            e.seekTo(600);
            e.settle();
            e.stoppedAsleep(minute * stop, minute * slept, gone: gone);
            expect((e.film, e.connected), (0, false), reason: 'stopped after $stop of $slept minutes');
          }
        });
        _story(kind, 'over for hours when the phone wakes, nothing is put on there$how', direct: direct, (e) {
          e.settle();
          e.seekTo(6000);
          e.settle();
          e.mayEnd(minute * 700);
          if (gone || kind == dlna) e.target = e.shown;
          e.phone.frozen = true;
          e.pass(minute * 5);
          if (gone) {
            e.device
              ..linkDown = true
              ..link(CastLinkEvent.suspended);
          }
          e.pass(minute * 600);
          if (gone) {
            e.device
              ..linkDown = false
              ..link(CastLinkEvent.resumed);
            if (e.device case final SimChromecast chromecast) chromecast.forgetsMedia();
          }
          final loads = e.loads;
          e.phone.zone.parent!.run(e.phone.thaw);
          e.pass(seconds(2));
          // What was told before the link went only comes in now.
          if (gone && kind != dlna) e.target = e.shown;
          e.pass(minute * 2);
          // Its own list goes on by itself.
          if (e.kind != receiver) expect((e.film, e.loads), (0, loads));
        });
      }
    }
    for (final (kind, direct) in [(receiver, false), (chromecast, true), (chromecast, false), (dlna, false)]) {
      _story(
        kind,
        'resumed after hours of pause it goes on, however little is left${direct ? ', straight from the server' : ''}',
        direct: direct,
        (e) {
          e.settle();
          for (final at in const [3000.0, 7100.0]) {
            e.seekTo(at);
            e.settle();
            if (e.film > 0) return;
            e.pressPause();
            e.pass(seconds(30));
            e.phone.frozen = true;
            e.pass(minute * 200);
            e.phone.zone.parent!.run(e.phone.thaw);
            e.pass(seconds(5));
            e.pressPlay();
            e.disturb(loads: 2);
            e.settle();
            expect(e.ends, 0);
          }
        },
      );
    }
    _story(dlna, 'paused again as it begins on a stream that is gone, it does not go on loading', (e) {
      for (var i = 0; i < 6; i++) {
        e.pass(minute * 5);
        e.pressPause();
        e.pass(minute * 10);
        e.pickSubtitle(i.isEven ? 4 : -1);
        e.pass(ms(700 + 400 * i));
        e.serverAway(seconds(50));
        e.pass(minute * 5);
        e.pressPlay();
        e.pass(ms(300));
        e.pressPause();
        e.settle();
        e.pressPlay();
        e.settle();
      }
    });
    _story(dlna, 'a seek back as the film ends plays from there', (e) {
      for (var i = 0; i < 9; i++) {
        e.pass(minute);
        e.seekTo(6900);
        e.settle();
        while (e.tv.filmAt! < 7198) {
          e.pass(ms(100));
        }
        e.pass(ms(1000 + 100 * i));
        // Known to be over: the next film is what comes now.
        if (e.player.lastState.completed) return;
        e.seekTo(4000);
        e.settle();
        expect((e.film, e.ends), (0, 0));
        expect(e.shown, greaterThan(4000));
      }
    });
    _story(receiver, 'a change in the last seconds still ends in the next film', (e) {
      e.pass(minute);
      e.seekTo(7140);
      e.pass(seconds(20));
      while (e.tv.clock < 7190) {
        e.pass(seconds(1));
      }
      e.pickAudio(otherAudio);
      e.settle();
      expect(e.film, 1);
    });
    _story(receiver, 'an end that is never told is an end too', (e) {
      e.pass(minute);
      e.seekTo(7140);
      e.pass(seconds(20));
      while (e.tv.clock < 7195) {
        e.pass(seconds(1));
      }
      e.wifiGone(seconds(11));
      e.settle();
      expect(e.film, 1);
    });
    for (final sees in [true, false]) {
      final phone = sees ? '' : ', for a phone that does not get to the server';
      _story(receiver, 'the server away for a moment stops the clock and not the film$phone', (e) {
        e.seesServer = sees;
        e.pass(minute * 20);
        for (final away in const [5, 20, 60, 90]) {
          e.serverAway(seconds(away));
          final off = e.shown - (e.tv.filmAt ?? e.shown);
          expect(off.abs(), lessThan(12));
          e.settle();
          e.pass(minute * 2);
        }
        expect(e.errors, 0);
      });
      _story(receiver, 'away as the cast starts$phone', (e) {
        e.seesServer = sees;
        e.serverAway(seconds(40));
        e.settle();
        expect(e.errors, 0);
      });
      _story(receiver, 'away during a change, a seek and a resume$phone', (e) {
        e.seesServer = sees;
        for (final change in <void Function()>[
          () => e.pickAudio(otherAudio),
          () => e.pickQuality(4000000),
          () => e.seekTo(4000),
          () => e.pickSubtitle(3),
        ]) {
          e.pass(minute * 5);
          e.note('! server away');
          e.server.down = true;
          e.disturb(loads: 6);
          e.pass(seconds(2));
          change();
          e.pass(seconds(2));
          e.serverAway(seconds(25));
          e.settle();
        }
        if (e.errors > 0) e.fail('an error');
      });
      _story(receiver, 'away as the next film is to begin$phone', (e) {
        e.seesServer = sees;
        e.pass(minute);
        e.seekTo(7140);
        e.pass(seconds(20));
        while (e.tv.clock < 7197) {
          e.pass(seconds(1));
        }
        e.serverAway(seconds(35));
        e.settle();
        expect(e.film, 1);
        expect(e.errors, 0);
      });
    }
    for (final kind in [chromecast, receiver]) {
      _story(kind, 'away, a long pause, and away again at a load with the same number', (e) {
        for (var i = 0; i < 4; i++) {
          e.pass(minute * 5);
          e.pickAudio(e.audio == defaultAudio ? otherAudio : defaultAudio);
          e.settle();
        }
        final number = e.device.mediaSession;
        e.serverAway(seconds(70));
        e.settle();
        e.pass(minute);
        e.pressPause();
        e.pass(minute * 25);
        e.pressPlay();
        e.settle();
        e.pass(minute);
        expect(e.device.mediaSession, lessThan(number), reason: 'its receiver was started anew');
        while (e.device.mediaSession < number) {
          e.pickAudio(e.audio == defaultAudio ? otherAudio : defaultAudio);
          e.settle();
        }
        e.pass(minute * 2);
        e.serverAway(seconds(70));
        e.settle();
        e.pass(minute * 2);
        expect(e.errors, 0);
      });
    }
    _story(receiver, 'a server that takes long to answer is not asked twice', (e) {
      e.seesServer = true;
      e.pass(minute * 5);
      (e.device as SimReceiver).infoTime = seconds(17);
      final before = e.loads;
      e.pickAudio(otherAudio);
      e.pass(minute);
      expect(e.loads, before + 1);
      e.settle();
    });
    _story(receiver, 'play after an error plays, from where it was', (e) {
      e.pass(minute * 20);
      e.serverAway(minute * 6);
      expect(e.errors, 1);
      expect(e.shown, inInclusiveRange(1190, 1260));
      e.settle();
      expect(e.shown, greaterThan(1190));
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
      expect(ladder.failed(StreamFailure.slow), isTrue);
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
