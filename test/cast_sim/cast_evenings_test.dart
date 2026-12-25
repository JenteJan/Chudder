// Whole evenings of casting, at random but from fixed seeds: see
// [CastEvening]. CAST_SEEDS=2000 runs that many of each kind, CAST_SEED=17
// only that one, with its log.
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'cast_evening.dart';
import 'sim_server.dart';

/// Someone watches two films and does everything wrong.
void randomEvening(CastEvening e) {
  final r = Random(e.random.nextInt(1 << 30));
  final chromecast = e.kind != EveningDevice.dlna;
  // The receiver fetches the film by itself.
  final receiver = e.kind == EveningDevice.receiver;
  Duration seconds(int from, int to) => Duration(seconds: from + r.nextInt(to - from));

  void action() {
    switch (r.nextInt(12)) {
      case 0 || 1:
        e.pickSubtitle(const [-1, 3, 4, imageSubtitle][r.nextInt(4)]);
      case 2:
        e.pickSubtitle(-1);
      case 3 || 4:
        e.pickAudio(r.nextBool() ? defaultAudio : otherAudio);
      case 5:
        e.pickQuality(const [null, 4000000, 8000000][r.nextInt(3)]);
      case 6 || 7:
        e.seekTo(e.shown + r.nextInt(1800) - 700);
      case 8:
        for (var i = 0; i <= r.nextInt(6); i++) {
          e.seekTo(e.target + (r.nextBool() ? 30 : -10));
          e.pass(Duration(milliseconds: 100 + r.nextInt(900)));
        }
      case 9:
        e.pressPause();
        e.pass(seconds(1, 60));
        e.pressPlay();
      default:
        e.playing ? e.pressPause() : e.pressPlay();
    }
  }

  void fault() {
    switch (r.nextInt(21)) {
      case 20:
        final slept = r.nextBool() ? seconds(1800, 7200) : seconds(7200, 36000);
        e.stoppedAsleep(seconds(1, slept.inSeconds), slept, gone: r.nextBool());
      case 18 || 19:
        // Before what was picked has played for long.
        action();
        e.pass(Duration(milliseconds: r.nextInt(15000)));
        if (e.connected && !e.allDone) e.serverAway(seconds(3, 90));
      case 17 when e.tv.direct:
        e.tvLosesWay(r.nextBool() ? TvWay.refused : TvWay.silent);
      case 16 when receiver:
        e.refuses(1 + r.nextInt(3));
        e.pickAudio(e.audio == defaultAudio ? otherAudio : defaultAudio);
      case 14 when !receiver:
        e.stall(quiet: true);
      case 15 when e.kind == EveningDevice.chromecast:
        e.receiverSticks();
        e.seekTo(e.shown + r.nextInt(1800) - 700);
      case 12:
        e.wifiGone(seconds(1, 12));
      case 13:
        e.wifiGone(seconds(12, 120));
      case 0:
        e.sleep(seconds(3, 50));
      case 1:
        e.sleep(seconds(60, 3600));
      case 2 when !receiver:
        e.breakStreams();
      case 3 when !receiver:
        e.breakStreams();
        e.pass(seconds(2, 50));
        e.breakStreams();
      case 4:
        e.serverAway(seconds(3, 90));
      case 5 when !receiver:
        e.endEarly();
      case 6 when !receiver:
        e.stall();
      case 7 when chromecast:
        e.linkSuspended(seconds(1, 90));
      case 8 when chromecast:
        e.linkSuspended(seconds(1, 60), comesBack: false);
      case 9 when chromecast:
        e.device.lag = Duration(milliseconds: 200 + r.nextInt(2500));
        e.note('! messages late');
        // Unanswered for five seconds it is handed the item once more.
        if (receiver) e.disturb(loads: 1);
        action();
        e.pass(seconds(5, 60));
        e.device.lag = const Duration(milliseconds: 30);
        e.disturb();
      case 10:
        if (e.tv.state == TvState.playing) {
          e.playing = false;
          e.remote(e.device.remotePause, 'pause');
        } else if (e.tv.state == TvState.paused) {
          e.playing = true;
          e.remote(e.device.remotePlay, 'play');
        }
      case 11 when r.nextInt(3) == 0:
        e.mayEnd();
        r.nextBool() ? e.remote(e.device.remoteStop, 'stop') : e.remote(e.device.takeOver, 'another phone');
    }
  }

  // Before the television has played anything for long.
  if (r.nextInt(3) == 0) {
    e.pass(Duration(milliseconds: 4000 + r.nextInt(16000)));
    if (r.nextBool()) {
      action();
      e.pass(Duration(milliseconds: r.nextInt(15000)));
    }
    if (e.connected && !e.allDone) e.serverAway(seconds(3, 90));
    e.settle();
  }
  while (!e.allDone) {
    if (!e.connected) {
      e.reconnect();
    } else {
      switch (r.nextInt(10)) {
        case < 6:
          action();
          if (r.nextInt(3) == 0) {
            e.pass(Duration(milliseconds: r.nextInt(4000)));
            if (e.connected) action();
          }
        case < 9:
          fault();
        default:
          e.pressPause();
          e.pass(seconds(300, 3600));
          if (e.connected && !e.allDone) e.pressPlay();
      }
    }
    e.settle();
    if (!e.allDone && e.connected) e.pass(seconds(5, 1500));
  }
}

/// The evenings that broke, by what broke, with the first of each told.
typedef Broken = ({Map<String, List<int>> seeds, List<String> told});

Broken _run(EveningDevice kind, List<int> seeds, {int logLines = 22}) {
  CastEvening.logLines = logLines;
  final broken = <String, List<int>>{};
  final told = <String>[];
  for (final seed in seeds) {
    // Every other one with a television that is sent to the server itself, of
    // which one in four is turned away there and one hears nothing.
    final direct = kind == EveningDevice.chromecast && seed.isOdd;
    final problems = runEvening(
      kind,
      seed,
      randomEvening,
      direct: direct,
      sharesSignIn: seed % 4 == 1,
      playlists: seed ~/ 8 % 3 != 0,
      way: direct ? const [TvWay.open, TvWay.refused, TvWay.open, TvWay.silent][seed ~/ 2 % 4] : TvWay.open,
    );
    if (problems.isEmpty) continue;
    final what = problems.first.split('\n').first.replaceAll(RegExp(r'[\d:.-]+'), '#');
    if (!broken.containsKey(what)) told.add('seed $seed: ${problems.first}');
    broken.putIfAbsent(what, () => []).add(seed);
  }
  return (seeds: broken, told: told);
}

void main() {
  final env = Platform.environment;
  final only = int.tryParse(env['CAST_SEED'] ?? '');
  final count = int.tryParse(env['CAST_SEEDS'] ?? '') ?? 12;
  final from = int.tryParse(env['CAST_FROM'] ?? '') ?? 0;
  const at = 4;
  for (final kind in EveningDevice.values) {
    if ((env['CAST_KIND'] ?? kind.name) != kind.name) continue;
    test('${kind.name}: $count evenings hold', () async {
      final parts = only != null
          ? [
              _run(kind, [only], logLines: 150),
            ]
          : await Future.wait([
              for (var part = 0; part < at; part++)
                Isolate.run(() => _run(kind, [for (var seed = from + part; seed < from + count; seed += at) seed])),
            ]);
      final seeds = <String, List<int>>{};
      final told = <String, String>{};
      for (final part in parts) {
        for (final (i, what) in part.seeds.keys.indexed) {
          seeds.putIfAbsent(what, () => []).addAll(part.seeds[what]!);
          told.putIfAbsent(what, () => part.told[i]);
        }
      }
      if (seeds.isNotEmpty) {
        fail(
          '${told.values.join('\n\n')}\n\n${seeds.entries.map((b) => '${b.value.length}x ${b.key}: ${b.value.take(8).toList()}').join('\n')}',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 30)));
  }
}
